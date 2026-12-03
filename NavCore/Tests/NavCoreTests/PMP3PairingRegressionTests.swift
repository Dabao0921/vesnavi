import XCTest
@testable import NavCore

final class PMP3PairingRegressionTests: XCTestCase {
    private let id: [UInt8] = [1,2,3,4,5,6,7,8]
    private let key: [UInt8] = [0xAA,0xBB,1,2,3,4,5,6]
    private let on: [UInt8] = [0x45,0,0,0,1]
    private func session(_ stored: PMP3Pairing? = nil) -> PMP3Session {
        PMP3Session(pairing: stored, phoneName: "iPhone", makeKey: { self.key })
    }
    @discardableResult private func submitted(_ s: PMP3Session, _ b: [UInt8]) -> PMP3Session.Output {
        let out = s.handle(b)
        out.writes.forEach { s.markWriteSubmitted($0) }
        return out
    }
    private func paired() -> PMP3Session {
        let s = session(); _ = s.start(); submitted(s, [0,0,0,0x0F])
        _ = s.handle([0,0,0,0x4F]); initialize(s); _ = s.handle(on); return s
    }
    private func initialize(_ s: PMP3Session) {
        submitted(s, [0x44,0x34,0])
        submitted(s, [0x44,0x38,2,60])
        _ = s.handle([0x44,0x39,2,0])
    }
    // Replay the observed sequence, with synthetic identity/key and no rider identifiers.
    func testRecordedPairingThenDashboardOffPreservesCredentialForNextSession() throws {
        let first = PMP3Session(pairing: nil, phoneName: "iPhone", millis: 123456,
                                makeKey: { [0xAA,0xBB,1,2,3,4,5,6] })
        _ = first.start()
        let nameRequest: [UInt8] = [0,0,0,0x0E] + Array(repeating: 0, count: 12)
        let status: [UInt8] = [0,1] + Array(repeating: 0, count: 17)
        _ = first.handle(nameRequest); _ = first.handle(status); _ = first.handle(status)
        _ = first.handle(nameRequest); _ = first.handle(status)
        let pair = first.handle([0,0,0,0x0F] + Array(repeating: 0, count: 12))
        pair.writes.forEach { first.markWriteSubmitted($0) }
        _ = first.handle([0,0,0,0x4F] + Array(repeating: 0, count: 12))
        _ = first.handle([0x45,7,0x92,0,1] + Array(repeating: 0, count: 11))
        XCTAssertTrue(first.canSendNavigation)
        let saved = try JSONEncoder().encode(first.pairing)
        for _ in 0..<8 { _ = first.handle([0x45,7,0x8E,0,0] + Array(repeating: 0, count: 11)) }
        XCTAssertFalse(first.isReady)
        XCTAssertTrue(first.isAuthenticated, "Power-off is not failed authentication")
        XCTAssertEqual(try JSONEncoder().encode(first.pairing).count, saved.count)
        let restored = try JSONDecoder().decode(PMP3Pairing.self, from: saved)
        XCTAssertEqual(restored, first.pairing)
        let next = PMP3Session(pairing: restored, phoneName: "iPhone")
        XCTAssertEqual(next.start().writes, [restored.deviceID])
        XCTAssertFalse(next.isAuthenticated, "A new link must authenticate again")
        let proof = next.handle([0,0,0x11,0x22,0x33,0x44])
        XCTAssertEqual(proof.writes, [[0,1] + PMP3.authResponse(key: restored.key!, challenge: [0x11,0x22,0x33,0x44])])
    }

    func testIgnitionCycleRequiresFreshAcceptanceAndCanWaitForDashboard() throws {
        let old = paired()
        _ = old.handle([0x45, 0, 0, 0, 0])
        let saved = try JSONDecoder().decode(PMP3Pairing.self, from: JSONEncoder().encode(old.pairing))
        let next = session(saved)
        XCTAssertEqual(next.start().writes, [saved.deviceID])
        _ = next.handle(on)
        XCTAssertFalse(next.canSendNavigation)
        _ = next.handle([0x45, 0, 0, 0, 0])
        submitted(next, [0, 0, 1, 2, 3, 4])
        _ = next.handle([0, 0, 0, 0x4F])
        XCTAssertTrue(next.isAuthenticated)
        XCTAssertFalse(next.canSendNavigation)
        XCTAssertNil(next.authenticationTimedOut("expired"))
        _ = next.handle(on)
        XCTAssertTrue(next.canSendNavigation)
        let incomplete = session(saved)
        _ = incomplete.start()
        XCTAssertEqual(incomplete.authenticationTimedOut("expired")?.events, [.failed("expired")])
        _ = incomplete.handle(on)
        XCTAssertFalse(incomplete.canSendNavigation)
    }

    func testRecordedPeerLossDuringFirstReturnSchedulesOneMoreConnection() {
        let id = UUID()
        var reconnect = PMP3RideReconnect.idle
        let ride = paired()
        _ = ride.handle([0x45, 7, 0x8E, 0, 0])
        XCTAssertTrue(reconnect.shouldReconnect(id, session: ride, peerLost: true))

        // 20:17:50: same ID, name request, two zero statuses, then peer disconnect.
        let returning = session(ride.pairing)
        XCTAssertEqual(returning.start().writes, [ride.pairing.deviceID])
        let nameRequest: [UInt8] = [0, 0, 0, 0x0E] + Array(repeating: 0, count: 12)
        let zeroStatus: [UInt8] = [0, 1] + Array(repeating: 0, count: 17)
        _ = submitted(returning, nameRequest)
        for _ in 0..<2 { XCTAssertTrue(returning.handle(zeroStatus).writes.isEmpty) }
        XCTAssertFalse(returning.canSendNavigation)
        XCTAssertTrue(reconnect.shouldReconnect(id, session: returning, peerLost: true))
        XCTAssertEqual(reconnect, .waitingForReturn(id))
        XCTAssertFalse(reconnect.shouldReconnect(id, session: returning, peerLost: true))
        XCTAssertEqual(reconnect, .idle)
    }

    func testFirstReturnOnlyCoversSamePeerAndLossBeforeAnyCredential() {
        let id = UUID()
        let keyed = session(PMP3Pairing(deviceID: self.id, key: key))
        _ = keyed.start()
        var disabled = PMP3RideReconnect.idle
        XCTAssertFalse(disabled.shouldReconnect(id, session: keyed, peerLost: true))
        var otherScooter = PMP3RideReconnect.afterRide(id)
        XCTAssertFalse(otherScooter.shouldReconnect(UUID(), session: keyed, peerLost: true))
        var otherFailure = PMP3RideReconnect.afterRide(id)
        XCTAssertFalse(otherFailure.shouldReconnect(id, session: keyed, peerLost: false))
        let newPair = session()
        _ = newPair.start()
        var noKey = PMP3RideReconnect.afterRide(id)
        XCTAssertFalse(noKey.shouldReconnect(id, session: newPair, peerLost: true))
        _ = submitted(keyed, [0, 0, 1, 2, 3, 4])
        _ = submitted(keyed, [0, 0, 0, 0x0E])
        var afterProof = PMP3RideReconnect.afterRide(id)
        XCTAssertFalse(afterProof.shouldReconnect(id, session: keyed, peerLost: true))
        _ = keyed.authenticationTimedOut("expired")
        var expired = PMP3RideReconnect.afterRide(id)
        XCTAssertFalse(expired.shouldReconnect(id, session: keyed, peerLost: true))
    }

    func testRecordedPreExchangeStatusForTwoIdentities() {
        // Actual frame lengths, synthetic IDs. No proof/key was submitted.
        for millis in [UInt64(1), UInt64(2)] {
            let s = PMP3Session(pairing: nil, phoneName: "iPhone", millis: millis)
            XCTAssertEqual(s.start().writes.first?.count, 8)
            XCTAssertEqual(submitted(s, [0,0,0,0x0E] + Array(repeating: 0, count: 12)).writes,
                           [[0,0x0E,0x69,0x50,0x68,0x6F,0x6E,0x65]])
            let status: [UInt8] = [0,1] + Array(repeating: 0, count: 17)
            let out = s.handle(status)
            XCTAssertEqual(out.events, [.authStatus(status)])
            XCTAssertTrue(out.writes.isEmpty); XCTAssertEqual(s.phase, .awaitingPairing)
            XCTAssertNil(s.pairing.key)
            _ = s.handle(on); XCTAssertFalse(s.isAuthenticated); XCTAssertFalse(s.canSendNavigation)
            _ = s.abort("Handshake deadline")
            XCTAssertTrue(s.handle([0,0,0,0x0F]).writes.isEmpty)
        }
    }

    func testRecordedZeroStatusBeforePairingWriteCallbackDoesNotEndHandshake() throws {
        let s = session()
        _ = s.start()
        _ = submitted(s, [0, 0, 0, 0x0E])
        let credential = try XCTUnwrap(submitted(s, [0, 0, 0, 0x0F]).writes.first)
        let status: [UInt8] = [0, 1] + Array(repeating: 0, count: 17)
        let out = s.handle(status, unacknowledgedWrite: credential)
        XCTAssertEqual(out.events, [.authStatus(status)])
        XCTAssertTrue(out.writes.isEmpty)
        XCTAssertEqual(s.phase, .authenticating)
        _ = s.handle(on)
        XCTAssertFalse(s.canSendNavigation)
        // Synthetic continuation: the recorded client had already disconnected.
        _ = s.handle([0, 0, 0, 0x4F])
        XCTAssertTrue(s.canSendNavigation)
    }

    func testZeroStatusStillFailsAfterWriteCallbackAndPendingExchangeCanExpire() throws {
        let status: [UInt8] = [0, 1] + Array(repeating: 0, count: 17)
        let s = session()
        _ = s.start()
        let credential = try XCTUnwrap(submitted(s, [0, 0, 0, 0x0F]).writes.first)
        _ = s.handle(status, unacknowledgedWrite: credential)
        XCTAssertNotNil(s.authenticationTimedOut("expired"))
        _ = s.handle([0, 0, 0, 0x4F])
        XCTAssertFalse(s.isAuthenticated)

        _ = s.start()
        _ = submitted(s, [0, 0, 0, 0x0F])
        _ = s.handle(status)
        XCTAssertEqual(s.phase, .failed)
    }

    func testReportedReadyWithoutKeyCannotSendNavigation() {
        // Latest export: key=nil, Ready, repeated C6, no handshake.
        // Status input below is synthetic coverage; it does not prove the vehicle ignored C6.
        let s = session(); _ = s.start(); _ = s.handle(on)
        XCTAssertTrue(s.dashboardStatusActive); XCTAssertNil(s.pairing.key)
        XCTAssertFalse(s.isReady); XCTAssertFalse(s.canSendNavigation)
    }
    func testStoredCandidateKeyAndIgnitionAreNotAuthentication() {
        let s = session(PMP3Pairing(deviceID: id, key: key)); _ = s.start(); _ = s.handle(on)
        XCTAssertFalse(s.isAuthenticated); XCTAssertFalse(s.canSendNavigation)
    }
    func testNewPairingRequiresSubmittedKeyAndMatchingAcceptance() {
        let s = session(); _ = s.start()
        XCTAssertEqual(submitted(s, [0,0,0,0x0F]).writes, [[0,1] + key])
        _ = s.handle(on); XCTAssertFalse(s.canSendNavigation)
        _ = s.handle([0,0,0,0x4F]); XCTAssertTrue(s.isAuthenticated)
        XCTAssertTrue(s.canSendNavigation, "Confirmed exchange plus reported 45 status is sufficient")
        initialize(s)
        _ = s.handle(on); XCTAssertTrue(s.canSendNavigation)
    }
    func testQueuedButUnsubmittedKeyCannotAuthenticate() {
        let s = session(); _ = s.start(); _ = s.handle([0,0,0,0x0F])
        _ = s.handle([0,0,0,0x4F]); XCTAssertFalse(s.isAuthenticated)
    }
    func testSavedKeyReconnectUsesNonzeroProofResult() {
        let s = session(PMP3Pairing(deviceID: id, key: key)); _ = s.start()
        XCTAssertEqual(submitted(s, [0,0,0x11,0x22,0x33,0x44]).writes,
                       [[0,1] + PMP3.authResponse(key: key, challenge: [0x11,0x22,0x33,0x44])])
        _ = s.handle([0,1,1] + Array(repeating: 0, count: 16))
        XCTAssertTrue(s.isAuthenticated); XCTAssertFalse(s.canSendNavigation)
        initialize(s)
        _ = s.handle(on); XCTAssertTrue(s.canSendNavigation)
    }
    func testUnsubmittedOrWrongProofCannotAuthorizeResult() {
        for wrong in [false, true] {
            let s = session(PMP3Pairing(deviceID: id, key: key)); _ = s.start()
            _ = s.handle([0,0,0x11,0x22,0x33,0x44])
            if wrong { s.markWriteSubmitted([0,1] + key) }
            _ = s.handle([0,1,1]); XCTAssertFalse(s.isAuthenticated)
            XCTAssertFalse(s.canSendNavigation)
        }
    }
    func testBothReferenceSuccessFormsRequireAnActualExchange() {
        for response in [[UInt8](arrayLiteral: 0,1,1), [0,0,0,0x4F]] {
            let fresh = session(); _ = fresh.start(); submitted(fresh, [0,0,0,0x0F])
            _ = fresh.handle(response); XCTAssertTrue(fresh.isAuthenticated)
            let known = session(PMP3Pairing(deviceID: id, key: key)); _ = known.start()
            submitted(known, [0,0,0x11,0x22,0x33,0x44])
            _ = known.handle(response); XCTAssertTrue(known.isAuthenticated)
        }
    }
    func testUnsolicitedSuccessCannotAuthorizeAndMissingKeyCannotProve() {
        for b in [[UInt8](arrayLiteral: 0,1,1), [0,0,0,0x4F], [0,0,0x11,0x22,0x33,0x44]] {
            let s = session(); _ = s.start(); XCTAssertTrue(s.handle(b).writes.isEmpty)
            XCTAssertFalse(s.isAuthenticated); XCTAssertFalse(s.canSendNavigation)
        }
    }

    func testPowerOffRevokesNavigationButRetainsAuthentication() {
        let s = paired(); XCTAssertTrue(s.canSendNavigation)
        _ = s.handle([0x45,0,0,0,0])
        XCTAssertTrue(s.isAuthenticated); XCTAssertFalse(s.dashboardStatusActive)
        XCTAssertFalse(s.canSendNavigation)
    }
    func testRejectionAfterReadyRevokesAndIgnoresLateReady() {
        let s = paired(); _ = s.handle([0,1,0]); _ = s.handle(on)
        _ = s.handle([0,0,0,0x4F]); XCTAssertFalse(s.isAuthenticated)
        XCTAssertFalse(s.canSendNavigation)
    }
    func testAbortAndRestartRequireNewProof() {
        let s = paired(); _ = s.abort("GATT write failed"); _ = s.handle(on)
        XCTAssertFalse(s.canSendNavigation); _ = s.start(); _ = s.handle(on)
        XCTAssertFalse(s.isAuthenticated); XCTAssertFalse(s.canSendNavigation)
    }
    func testInvalidStoredAndTruncatedPacketsFailClosed() {
        for stored in [PMP3Pairing(deviceID: [1]), PMP3Pairing(deviceID: id, key: [1])] {
            let s = session(stored); XCTAssertTrue(s.start().writes.isEmpty)
            XCTAssertEqual(s.phase, .failed)
        }
        for b in [[UInt8](arrayLiteral: 0,1), [0x45], [0x45,0,0,0]] {
            let s = session(); _ = s.start(); _ = s.handle(b)
            XCTAssertEqual(s.phase, .failed)
        }
    }
    func testUpstreamIOSPrefixMatchingPreservesUnknownTrailers() {
        let s = session(); _ = s.start()
        XCTAssertEqual(s.handle([0,0,0,0x0E,0x99]).writes.first, [0,0x0E] + Array("iPhone".utf8))
        let pair = s.handle([0,0,0,0x0F,0x99])
        XCTAssertEqual(pair.writes, [[0,1] + key])
        _ = s.handle([0,0,0,0x4F,0x99]); XCTAssertFalse(s.isAuthenticated)
        pair.writes.forEach { s.markWriteSubmitted($0) }
        _ = s.handle([0,0,0,0x4F,0x99]); XCTAssertTrue(s.isAuthenticated)
    }

    func testPhoneNameAndIdentityWireRulesRemainUnchanged() {
        XCTAssertEqual(PMP3.makeDeviceID(millis: 0x19A_2B3C_4D5E), [0,0,0x19,0xA2,0xB3,0xC4,0xD5,0x0E])
        let s = PMP3Session(pairing: nil, phoneName: "é中🙂" + String(repeating: "x", count: 30))
        _ = s.start(); let name = s.handle([0,0,0,0x0E]).writes[0]
        XCTAssertEqual(name.count, 22); XCTAssertEqual(name[2], 0x65)
    }
    func testUpstreamIOSDoesNotRequireFirmwareBeforeNavigation() {
        let s = session(); _ = s.start(); submitted(s, [0,0,0,0x0F])
        _ = s.handle([0,0,0,0x4F]); _ = s.handle(on)
        XCTAssertFalse(s.hasFirmwareInfo); XCTAssertTrue(s.canSendNavigation)
        initialize(s); XCTAssertTrue(s.canSendNavigation)
    }

    func testHardwareInformationAloneCannotAuthorize() {
        let s = session(); _ = s.start(); _ = s.handle([0x44,0x39,2,0])
        XCTAssertFalse(s.hasFirmwareInfo); XCTAssertFalse(s.canSendNavigation)
    }
    func testRealPairingRequestCanFollowPreExchangeStatus() {
        // Synthetic continuation, not an observed successful mainland pairing.
        let s = session(); _ = s.start(); _ = s.handle([0,0,0,0x0E])
        _ = s.handle([0,1] + Array(repeating: 0, count: 17))
        XCTAssertEqual(submitted(s, [0,0,0,0x0F]).writes, [[0,1] + key])
        _ = s.handle([0,0,0,0x4F]); _ = s.handle(on)
        XCTAssertTrue(s.canSendNavigation)
    }
    func testIOSBaselineNavigationPacketVectors() {
        // Public upstream iOS packet format and default test road name.
        let right = PMP3.dashPacket(icon: 6, distanceToTurn: 50, distanceToDestination: 1550,
                                   minutesToDestination: 5, roadName: "Lê Lợi")
        XCTAssertEqual(Hex.encode(right), "55 01 05 C6 01 06 00 00 00 FF FF FF 00 03 00 05 00 06 0E 00 00 32 00 04 4C 65 20 4C 6F 69 00")
        let left = PMP3.dashPacket(icon: 11, distanceToTurn: 200, distanceToDestination: 1700,
                                  minutesToDestination: 5, roadName: "Lê Lợi")
        XCTAssertEqual(Hex.encode(left), "55 01 05 C6 01 0B 00 00 00 FF FF FF 00 03 00 05 00 06 A4 00 00 C8 00 04 4C 65 20 4C 6F 69 00")
    }

}
