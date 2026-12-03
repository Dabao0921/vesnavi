import Foundation

/// Persisted per scooter: client ID and candidate key (acceptance is session-scoped).
public struct PMP3Pairing: Codable, Equatable, Sendable {
    public var deviceID: [UInt8]
    /// nil until the scooter has asked for a new pairing (`00 00 00 0F`).
    public var key: [UInt8]?

    public init(deviceID: [UInt8], key: [UInt8]? = nil) {
        self.deviceID = deviceID
        self.key = key
    }
}

/// The December 3 ride trace reconnects briefly to the same peripheral while it
/// is powering down. Keep one pending return connection after that early loss.
public enum PMP3RideReconnect: Equatable {
    case idle, afterRide(UUID), waitingForReturn(UUID)

    public func tracks(_ id: UUID) -> Bool {
        self == .afterRide(id) || self == .waitingForReturn(id)
    }

    public mutating func shouldReconnect(_ id: UUID, session: PMP3Session?, peerLost: Bool) -> Bool {
        if session?.isAuthenticated == true {
            self = .afterRide(id)
            return true
        }
        if self == .afterRide(id), peerLost, let session,
           session.phase == .identifying || session.phase == .awaitingPairing,
           !session.hasSubmittedCredential, session.pairing.key?.count == 8 {
            self = .waitingForReturn(id)
            return true
        }
        self = .idle
        return false
    }
}

/// PMP3 handshake state machine, transport-free: feed it notifications from the
/// scooter, write back whatever it returns. Message order and replies mirror the
/// reference client (see docs/pmp3-protocol.md).
public final class PMP3Session {
    public enum Event: Equatable, Sendable {
        case pairingChanged(PMP3Pairing)
        /// Scooter asked for a fresh key — the TFT may ask the rider to confirm.
        case newPairingRequested
        case authStatus([UInt8])
        case authenticated
        /// Dashboard accepts commands (nav packets) when true.
        case ready(Bool)
        case firmware(variant: UInt8, firmware: String, hardware: String)
        case button(UInt8)
        case unhandled([UInt8])
        case failed(String)
    }

    public struct Output: Equatable, Sendable {
        public var writes: [[UInt8]] = []
        public var events: [Event] = []
    }

    public enum Phase: String, Sendable {
        case idle, identifying, awaitingPairing, authenticating, accepted, ready, failed
    }
    public private(set) var phase: Phase = .idle
    public private(set) var isAuthenticated = false
    /// The upstream iOS client uses 45 byte 4 as its dashboard status.
    /// Report it separately; this notification alone is not authentication evidence.
    public private(set) var dashboardStatusActive = false
    public private(set) var hasFirmwareInfo = false
    public var canSendNavigation: Bool { isAuthenticated && isReady && pairing.key?.count == 8 }

    public let phoneName: String
    public private(set) var pairing: PMP3Pairing
    public private(set) var isReady = false
    private let makeKey: () -> [UInt8]
    private var variant: UInt8 = 0
    private var firmware = ""
    private var pendingPairingEvent: Bool
    private var authenticationWrite: [UInt8]?
    fileprivate private(set) var hasSubmittedCredential = false
    private var authenticationWriteSubmitted = false

    public init(pairing: PMP3Pairing?,
                phoneName: String,
                millis: UInt64 = UInt64(Date().timeIntervalSince1970 * 1000),
                makeKey: @escaping () -> [UInt8] = { var g = SystemRandomNumberGenerator(); return PMP3.makeKey(using: &g) }) {
        self.pairing = pairing ?? PMP3Pairing(deviceID: PMP3.makeDeviceID(millis: millis))
        self.pendingPairingEvent = pairing == nil
        self.phoneName = phoneName
        self.makeKey = makeKey
    }

    /// First write after notifications are enabled: our 8-byte client ID, unframed.
    public func start() -> Output {
        isReady = false
        isAuthenticated = false
        dashboardStatusActive = false
        hasFirmwareInfo = false
        authenticationWrite = nil
        authenticationWriteSubmitted = false
        hasSubmittedCredential = false
        phase = .identifying
        variant = 0
        firmware = ""
        guard pairing.deviceID.count == 8, pairing.key == nil || pairing.key?.count == 8 else {
            return fail("Invalid persisted pairing length; no identity sent")
        }
        var out = Output(writes: [pairing.deviceID])
        if pendingPairingEvent {
            pendingPairingEvent = false
            out.events.append(.pairingChanged(pairing))
        }
        return out
    }

    public func handle(_ b: [UInt8], unacknowledgedWrite: [UInt8]? = nil) -> Output {
        guard phase != .idle, phase != .failed else { return Output() }
        var out = Output()
        func has(_ prefix: [UInt8]) -> Bool { b.starts(with: prefix) }
        func control(_ tag: UInt8) -> Bool {
            // Upstream iOS matches prefixes; trailing fields remain uninterpreted.
            b.starts(with: [0,0,0,tag])
        }

        if control(0x0E) {
            guard !isAuthenticated else { return fail("Identity request after acceptance") }
            phase = .awaitingPairing
            authenticationWrite = nil
            authenticationWriteSubmitted = false
            // Scooter asks who we are → phone name (ASCII, ≤ 20 bytes).
            out.writes.append([0x00, 0x0E] + PMP3.encodeText(phoneName, maxLength: 20))
        } else if control(0x0F) {
            guard !isAuthenticated else { return fail("Pairing request after acceptance") }
            phase = .authenticating
            // New pairing: hand over a fresh secret.
            if pairing.key == nil {
                let key = makeKey()
                guard key.count == 8, key[0] != 0, key[1] != 0x0F else { return fail("Invalid generated pairing key") }
                pairing.key = key
                out.events.append(.pairingChanged(pairing))
            }
            out.events.append(.newPairingRequested)
            out.writes.append([0x00, 0x01] + (pairing.key ?? []))
            authenticationWrite = out.writes.last
            authenticationWriteSubmitted = false
        } else if b.count >= 6, b[0] == 0, b[1] == 0, b[2] != 0, b[3] != 0x0F {
            // Known device: prove we hold the key.
            guard let key = pairing.key, key.count == 8 else {
                return fail("Challenge without stored key; no new-pairing request received")
            }
            guard !isAuthenticated else { return fail("Challenge after acceptance") }
            phase = .authenticating
            out.writes.append([0x00, 0x01] + PMP3.authResponse(key: key, challenge: Array(b[2..<6])))
            authenticationWrite = out.writes.last
            authenticationWriteSubmitted = false
        } else if has([0x00, 0x01]) {
            guard b.count > 2 else { return fail("Truncated auth result") }
            // Upstream iOS logs this result without forcing disconnect. Before
            // our own key exchange, retain it as unconfirmed status, not acceptance.
            out.events.append(.authStatus(b))
            if b.dropFirst(2).allSatisfy({ $0 == 0 }), authenticationWriteSubmitted {
                // In the December 3 trace this 19-byte status arrived before the
                // credential's GATT callback. Its association with that write is unknown.
                if phase == .authenticating, b.count == 19,
                   let unacknowledgedWrite, unacknowledgedWrite == authenticationWrite {
                    return out
                }
                var rejected = fail("Authentication rejected (all-zero 0001 result)")
                rejected.events.insert(.authStatus(b), at: 0)
                return rejected
            }
            if !isAuthenticated, phase == .authenticating,
               authenticationWriteSubmitted, pairing.key?.count == 8,
               b.dropFirst(2).contains(where: { $0 != 0 }) {
                accept(into: &out)
            }
        } else if control(0x4F) {
            if !isAuthenticated {
                guard phase == .authenticating,
                      authenticationWriteSubmitted, pairing.key?.count == 8 else {
                    return Output(events: [.unhandled(b)])
                }
                accept(into: &out)
            }
        } else if has([0x45]) {
            guard b.count >= 5 else { return fail("Truncated dashboard status") }
            dashboardStatusActive = b[4] == 1
            updateReadiness(into: &out, report: true)
        } else if has([0x00, 0x03]) {
            out.writes.append([0x00, 0x03, 0x41] + [UInt8](repeating: 0, count: 13))
        } else if has([0x40, 0x41]) {
            out.writes.append([0x44, 0x34] + [UInt8](repeating: 0, count: 14))
        } else if has([0x44, 0x34]) {
            guard b.count >= 3 else { return fail("Truncated variant response") }
            variant = b[2]
            out.writes.append([0x44, 0x38])
        } else if has([0x44, 0x38]) {
            guard b.count >= 4 else { return fail("Truncated firmware response") }
            firmware = Self.version(b)
            out.writes.append([0x44, 0x39])
        } else if has([0x44, 0x39]) {
            guard b.count >= 4 else { return fail("Truncated hardware response") }
            hasFirmwareInfo = !firmware.isEmpty
            out.events.append(.firmware(variant: variant, firmware: firmware, hardware: Self.version(b)))
            updateReadiness(into: &out)
        } else if b.count >= 3, b[0] == 0x4B, b[1] == 0x4C || b[1] == 0x53 {
            out.events.append(.button(b[2]))
        } else {
            out.events.append(.unhandled(b))
        }
        return out
    }

    /// Authentication and dashboard activation have separate lifetimes.
    public func authenticationTimedOut(_ reason: String) -> Output? {
        guard !isAuthenticated, phase != .idle, phase != .failed else { return nil }
        return fail(reason)
    }

    /// Transport timeout/error ends an attempt without altering the saved candidate key.
    public func abort(_ reason: String) -> Output { fail(reason) }

    /// Called by the transport only when this exact packet is submitted to GATT.
    /// Merely generating or queueing a proof must not authorize a response.
    public func markWriteSubmitted(_ bytes: [UInt8]) {
        guard phase == .authenticating, bytes == authenticationWrite else { return }
        hasSubmittedCredential = true
        authenticationWriteSubmitted = true
    }

    private func accept(into out: inout Output) {
        isAuthenticated = true
        phase = .accepted
        out.events.append(.authenticated)
        updateReadiness(into: &out)
    }

    private func updateReadiness(into out: inout Output, report: Bool = false) {
        // Preserve the upstream 45 status path. Firmware exchange is diagnostic,
        // not an additional required gate in the upstream iOS implementation.
        let ready = isAuthenticated && dashboardStatusActive
        if ready != isReady || report { out.events.append(.ready(ready)) }
        isReady = ready
        if isAuthenticated { phase = ready ? .ready : .accepted }
    }

    private func fail(_ reason: String) -> Output {
        phase = .failed
        isAuthenticated = false
        isReady = false
        hasFirmwareInfo = false
        authenticationWrite = nil
        authenticationWriteSubmitted = false
        return Output(events: [.failed(reason)])
    }

    /// Upstream iOS sends this once ~3s after dashboard readiness.
    public static let heartbeat: [UInt8] = [0x48, 0x42]

    private static func version(_ b: [UInt8]) -> String {
        b.count >= 4 ? "\(b[2]).\(b[3])" : "?"
    }
}
