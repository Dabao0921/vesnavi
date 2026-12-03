import CoreBluetooth
import Observation
import UIKit
import NavCore

/// CoreBluetooth link to the Vespa TFT + a debug log the rider can export.
/// - PMP3 scooters (service 0x1815): one link, phone = central.
/// - PMP2 scooters ("Cobo", e.g. GTS Supertech): two links, exactly like the official app —
///   a short **key link** (phone = central) that collects the auth answer and is then closed by us,
///   and a **data link** where the scooter connects to the phone's GATT server and receives indications.
/// Also the app's DashboardSink: navigation states become 0xC6 dash packets.
@MainActor
@Observable
final class VespaBLE: NSObject, DashboardSink {
    enum LinkState {
        case off, unauthorized, idle, scanning, connecting, discovering, handshaking, waitingForDashboard, waitingForScooter, ready,
             unknownService

        var title: String {
            switch self {
            case .off: return L("Bluetooth tắt", "Bluetooth off", "蓝牙已关闭")
            case .unauthorized: return L("Chưa cấp quyền Bluetooth", "Bluetooth permission needed", "需要蓝牙权限")
            case .idle: return L("Chưa kết nối", "Not connected", "未连接")
            case .scanning: return L("Đang quét…", "Scanning…", "正在扫描…")
            case .connecting: return L("Đang kết nối…", "Connecting…", "正在连接…")
            case .discovering: return L("Đang đọc dịch vụ…", "Reading services…", "正在读取服务…")
            case .handshaking: return L("Đang bắt tay…", "Handshaking…", "正在握手…")
            case .waitingForDashboard: return L("Đã xác thực · chờ màn hình", "Authenticated · waiting for dashboard", "认证通过，等待仪表就绪")
            case .waitingForScooter: return L("Chờ xe kết nối vào iPhone…", "Waiting for the scooter…", "正在等待车辆…")
            case .ready: return L("✅ Sẵn sàng", "✅ Ready", "已就绪")
            case .unknownService: return L("⚠️ Không nhận ra dịch vụ Bluetooth của xe", "⚠️ Unknown scooter Bluetooth service", "未知的车辆蓝牙服务")
            }
        }
    }

    enum LinkProtocol: String {
        case pmp3 = "PMP3 (0x1815)"
        case cobo = "PMP2 over BLE (Cobo)"
    }

    struct Discovered: Identifiable {
        let id: UUID
        var name: String
        var rssi: Int
        var services: [String]
        var isLikelyVespa: Bool
    }

    struct LogLine: Identifiable {
        let id = UUID()
        let time: Date
        let text: String
    }

    let name = "Vespa TFT (Bluetooth)"
    private(set) var state: LinkState = .idle
    private(set) var discovered: [Discovered] = []
    private(set) var log: [LogLine] = []
    private(set) var connectedName: String?
    private(set) var gattTable: [String] = []
    private(set) var firmwareInfo: String?
    private(set) var lastMessage: String?
    private(set) var pairing: PMP3Pairing?
    private(set) var linkProtocol: LinkProtocol?
    private(set) var pmp3BLEConnected = false
    private(set) var pmp3Phase: PMP3Session.Phase = .idle
    private(set) var pmp3Authenticated = false
    private(set) var pmp3DashboardStatusActive = false
    private(set) var pmp3FirmwareInfoReceived = false
    private(set) var pmp3Ready = false
    /// Local navigation TX only. A GATT acknowledgement does not confirm an arrow on the TFT.
    private(set) var pmp3NavigationActive = false
    private(set) var pmp3NavigationWrites = 0
    private(set) var pmp3LastWrite: String?
    private(set) var pmp3Failure: String?
    private(set) var deviceInformation: [String: String] = [:]
    /// Live engine data (PMP2/Cobo scooters only); nil until the first data frame.
    private(set) var telemetry: ScooterTelemetry?
    private(set) var telemetryAt: Date?
    /// Highest values since the data link came up.
    private(set) var peakRPM = 0
    private(set) var peakCoolantC: Int?
    var dashOptions = PMP3.DashOptions()
    private var autoReconnectValue: Bool
    var autoReconnect: Bool {
        get { autoReconnectValue }
        set {
            if !newValue, let id = peripheral?.identifier, rideReconnect.tracks(id) {
                if state == .connecting { disconnect() }
                rideReconnect = .idle
            }
            autoReconnectValue = newValue
            UserDefaults.standard.set(newValue, forKey: Keys.autoReconnect)
        }
    }

    /// What the TFT text line shows while no route is active. The text only appears with the TFT's
    /// navigation screen on (`06 04 00`), seen on the scooter 2026-10-29, so `.text` always turns it on.
    enum IdleDisplay: String, CaseIterable, Identifiable {
        case off
        case text = "textOnNavScreen"
        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: return L("Tắt (\"NO ADDRESS\" như app gốc)", "Off (\"NO ADDRESS\" like the official app)", "关闭（仪表显示 NO ADDRESS）")
            case .text: return L("Nhiệt độ nước mát + ắc quy", "Coolant + battery", "冷却液温度和电池电压")
            }
        }
    }

    private var idleDisplayValue: IdleDisplay
    var idleDisplay: IdleDisplay {
        get { idleDisplayValue }
        set {
            idleDisplayValue = newValue
            UserDefaults.standard.set(newValue.rawValue, forKey: Keys.idleDisplay)
        }
    }
    /// Pop-up warnings on the TFT (coolant, battery).
    private var warningsEnabledValue: Bool
    var warningsEnabled: Bool {
        get { warningsEnabledValue }
        set {
            warningsEnabledValue = newValue
            UserDefaults.standard.set(newValue, forKey: Keys.warnings)
        }
    }

    /// Set the TFT clock from the phone on every connection (PMP2 link only; see `Cobo.clockSetFrames`).
    private var clockSyncEnabledValue: Bool
    var clockSyncEnabled: Bool {
        get { clockSyncEnabledValue }
        set {
            clockSyncEnabledValue = newValue
            UserDefaults.standard.set(newValue, forKey: Keys.clockSync)
            if newValue, server?.stage == .ready, clockSync == nil { clockSync = CoboClockSync() }
        }
    }

    var isReady: Bool {
        linkProtocol == .pmp3 ? pmp3Ready && pmp3Authenticated && pairing?.key?.count == 8 : state == .ready
    }
    var isConnected: Bool { [.discovering, .handshaking, .waitingForDashboard, .waitingForScooter, .ready, .unknownService].contains(state) }

    // Central side (PMP3 link, or the Cobo key link).
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var writeChar: CBCharacteristic?
    @ObservationIgnored private var session: PMP3Session?
    @ObservationIgnored private var keyFetch: CoboKeyFetch?
    /// Challenge answered, the scooter's 6-byte answer not in yet.
    @ObservationIgnored private var keyReplyPending = false
    /// Key links the scooter dropped right after our reply, in a row.
    @ObservationIgnored private var keyRejections = 0
    @ObservationIgnored private var keyRetry: Task<Void, Never>?
    @ObservationIgnored private var queue: [[UInt8]] = []
    @ObservationIgnored private var writeInFlight = false
    @ObservationIgnored private var pendingDeviceInfo: CBService?
    @ObservationIgnored private var restoredPeripheral: CBPeripheral?
    @ObservationIgnored private var deviceInfoReads: [CBCharacteristic] = []
    private static let deviceInfoIDs = ["2A29", "2A24", "2A26", "2A27", "2A28"]
    @ObservationIgnored private var rideReconnect = PMP3RideReconnect.idle
    @ObservationIgnored private var pmp3Failed = false
    @ObservationIgnored private var handshakeDeadline: Task<Void, Never>?
    @ObservationIgnored private var writeDeadline: Task<Void, Never>?
    @ObservationIgnored private var writeStarted: TimeInterval?
    @ObservationIgnored private var inFlightLength = 0
    @ObservationIgnored private var inFlightBytes: [UInt8] = []
    @ObservationIgnored private var lastLogTick = ProcessInfo.processInfo.systemUptime
    @ObservationIgnored private var pmp3KeepAlive: Task<Void, Never>?
    @ObservationIgnored private var pmp3HandshakeLog: [LogLine] = []

    // Server side (Cobo data link).
    @ObservationIgnored private var peripheralManager: CBPeripheralManager?
    @ObservationIgnored private var coboIndicateChar: CBMutableCharacteristic?
    @ObservationIgnored private var coboServiceAdded = false
    @ObservationIgnored private var coboAnswer: [UInt8]?
    @ObservationIgnored private var server: CoboServerSession?
    @ObservationIgnored private var scooterCentral: CBCentral?
    @ObservationIgnored private var scooterSubscribed = false
    @ObservationIgnored private var awaitingScooter = false
    @ObservationIgnored private var indications: [[UInt8]] = []
    @ObservationIgnored private var serverWatchdog: Task<Void, Never>?
    /// Writes received from the scooter on the data link — the init watchdog's sign of progress.
    @ObservationIgnored private var serverWrites = 0
    /// A stalled init was already answered with `resetStalledDataLink` (once until the next full init).
    @ObservationIgnored private var stallResetTried = false
    /// Waiting for the scooter to drop the stalled link after `resetStalledDataLink`.
    @ObservationIgnored private var stallResetting = false
    @ObservationIgnored private var stallResetWatchdog: Task<Void, Never>?
    @ObservationIgnored private var coboStream: Task<Void, Never>?
    @ObservationIgnored private var lastLoggedDash: [UInt8]?
    /// Clock setting of this data link (nil = none asked for).
    @ObservationIgnored private var clockSync: CoboClockSync?
    @ObservationIgnored private var lastCanLog = Date.distantPast

    @ObservationIgnored private var lastDash: [UInt8]?
    @ObservationIgnored private var stopDashPending = false
    @ObservationIgnored private var userDisconnected = false
    @ObservationIgnored private var autoConnectOnDiscovery = false
    /// Every decoded frame (the published `telemetry` is throttled for the UI).
    @ObservationIgnored private(set) var latestTelemetry: ScooterTelemetry?
    @ObservationIgnored private var lastTelemetryPublish = Date.distantPast
    /// Set by the app from the scene phase; slows UI publishing in the background.
    @ObservationIgnored var isForeground = true
    /// README recordings: fake scooter, CoreBluetooth never touched (see `startDemo`).
    @ObservationIgnored private var isDemo = false
    /// Every decoded data frame (trip recording).
    @ObservationIgnored var onTelemetry: ((ScooterTelemetry) -> Void)?
    /// The Cobo data link went away (ignition off, out of range, Bluetooth off).
    @ObservationIgnored var onDataLinkEnded: (() -> Void)?
    @ObservationIgnored private var popup: [UInt8]?
    @ObservationIgnored private var popupTicksLeft = 0
    @ObservationIgnored private var lastWarning: [Warning: Date] = [:]
    @ObservationIgnored private var lowChargeSince: Date?
    /// Keys and auth answers seen this session, removed from logs posted publicly.
    @ObservationIgnored private var logSecrets: Set<[UInt8]> = []

    private enum Warning { case coolantHot, notCharging, batteryLow }

    private enum Keys {
        static let lastPeripheral = "vespaLastPeripheral"
        static let autoReconnect = "vespaAutoReconnect"
        static let idleDisplay = "vespaIdleDisplay"
        static let warnings = "vespaWarnings"
        static let clockSync = "vespaClockSync"
    }

    override init() {
        autoReconnectValue = UserDefaults.standard.object(forKey: Keys.autoReconnect) as? Bool ?? true
        idleDisplayValue = UserDefaults.standard.string(forKey: Keys.idleDisplay)
            .map { $0 == "off" ? IdleDisplay.off : .text } ?? .off
        warningsEnabledValue = UserDefaults.standard.object(forKey: Keys.warnings) as? Bool ?? true
        // Off unless the rider asks: it writes to the scooter's CAN bus and only some TFTs understand it.
        clockSyncEnabledValue = UserDefaults.standard.bool(forKey: Keys.clockSync)
        super.init()
        // Only touch CoreBluetooth (and trigger the permission prompt) once the rider has paired before.
        if UserDefaults.standard.string(forKey: Keys.lastPeripheral) != nil { ensureCentral() }
    }

    // MARK: - Public actions

    func ensureCentral() {
        if central == nil, !isDemo {
            // Restore identifiers let iOS relaunch the app in the background for Bluetooth events
            // after it was terminated to free memory (not after a force-quit).
            central = CBCentralManager(delegate: self, queue: nil,
                                       options: [CBCentralManagerOptionRestoreIdentifierKey: "vespa.central"])
            peripheralManager = CBPeripheralManager(delegate: self, queue: nil,
                                                    options: [CBPeripheralManagerOptionRestoreIdentifierKey: "vespa.server"])
            append(L("Khởi tạo Bluetooth — iOS \(UIDevice.current.systemVersion), máy \(UIDevice.current.model)", "Bluetooth init — iOS \(UIDevice.current.systemVersion), device \(UIDevice.current.model)", "蓝牙初始化：iOS \(UIDevice.current.systemVersion)，设备 \(UIDevice.current.model)"))
        }
    }

    func startScan() {
        ensureCentral()
        guard let central, central.state == .poweredOn else { return }
        discovered.removeAll()
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        state = .scanning
        append(L("Bắt đầu quét", "Scan started", "已开始扫描"))
    }

    /// One-tap connect: the remembered scooter, otherwise the first Vespa found by a scan.
    func quickConnect() {
        ensureCentral()
        userDisconnected = false
        guard !isConnected, state != .connecting else { return }
        if let id = lastPeripheralID, central?.state == .poweredOn,
           central?.retrievePeripherals(withIdentifiers: [id]).first != nil {
            connect(id)
            return
        }
        autoConnectOnDiscovery = true
        startScan()  // runs again from centralManagerDidUpdateState if Bluetooth is still starting
    }

    func stopScan() {
        central?.stopScan()
        if state == .scanning { state = .idle }
    }

    func connect(_ id: UUID) {
        guard let central, let p = central.retrievePeripherals(withIdentifiers: [id]).first else { return }
        central.stopScan()
        if awaitingScooter || server != nil {
            // A second key link while the data link runs makes the scooter drop both (seen on the scooter).
            append(L("Đang có link dữ liệu với xe — bỏ qua lệnh kết nối (bấm Ngắt trước nếu muốn làm lại)", "Data link already active — connect ignored (tap Disconnect first to start over)", "数据通道已连接，如需重连请先断开。"))
            return
        }
        if p.identifier == peripheral?.identifier, p.state != .disconnected {
            append(L("Đang kết nối / đã kết nối \(p.name ?? "") — bỏ qua lệnh kết nối trùng", "Already connecting/connected \(p.name ?? "") — duplicate connect ignored", "正在连接或已连接 \(p.name ?? "")，已忽略重复请求"))
            return
        }
        userDisconnected = false
        rideReconnect = .idle
        pmp3Failed = false
        endServerLink(reconnect: false)
        peripheral = p
        p.delegate = self
        state = .connecting
        append(L("Kết nối tới \(p.name ?? id.uuidString)", "Connecting to \(p.name ?? id.uuidString)", "正在连接 \(p.name ?? id.uuidString)"))
        central.connect(p)
    }

    func disconnect() {
        rideReconnect = .idle
        userDisconnected = true
        autoConnectOnDiscovery = false
        keyRetry?.cancel()
        keyRetry = nil
        keyRejections = 0
        stallResetTried = false
        endStallReset()
        resetCentralLink()
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        endServerLink(reconnect: false)
        state = .idle
    }

    /// Next connection starts a brand-new pairing (the TFT may ask to confirm).
    func forgetPairing() {
        // Forgetting a live PMP3 identity must also revoke the current session.
        if linkProtocol == .pmp3 { disconnect() }
        if let id = peripheral?.identifier ?? lastPeripheralID {
            do { try PMP3PairingStore.forget(id) }
            catch {
                pmp3Failure = L("Không xoá được ghép đôi", "Could not remove pairing", "无法清除本机配对记录") + " (\((error as NSError).code))"
                return
            }
        }
        UserDefaults.standard.removeObject(forKey: Keys.lastPeripheral)
        pairing = nil
        append(L("Đã xoá thông tin ghép đôi", "Pairing info cleared", "已清除配对信息"))
    }

    /// `payload` is the bare 0xC6 dash packet; PMP3 adds its 55 01 05 header, Cobo indicates it as-is.
    func sendDash(_ payload: [UInt8]) {
        if linkProtocol == .pmp3 && (session?.canSendNavigation != true || !isReady) { return }
        lastDash = payload
        if linkProtocol == .cobo && server == nil {
            return  // Cobo dash only goes over the data link; the stream picks lastDash up once ready.
        }
        if server != nil {
            // A newer dash packet replaces any still queued (like both reference clients).
            indications.removeAll { Self.isDash($0) }
            indicate(payload)
        } else {
            queue.removeAll { $0.starts(with: PMP3.dashHeader + [PMP3.dashTag]) }
            enqueue(PMP3.dashHeader + payload)
        }
    }

    /// Lab test arrow, encoded the way the connected scooter expects.
    func sendTestDash(icon: UInt8, distance: Int, road: String) {
        if server != nil || linkProtocol == .cobo {
            sendDash(Cobo.dashPayload(icon: icon, distanceToTurn: distance, distanceToDestination: distance + 1500,
                                      minutesToDestination: 5, text: road))
        } else {
            sendDash(PMP3.dashPacket(icon: icon, distanceToTurn: distance, distanceToDestination: distance + 1500,
                                     minutesToDestination: 5, roadName: road, options: dashOptions, includeHeader: false))
        }
    }

    func sendRaw(_ bytes: [UInt8]) {
        if linkProtocol == .pmp3 {
            append("PMP3 raw TX blocked; use known navigation actions after authentication")
            return
        }
        if server != nil { indicate(bytes) } else { enqueue(bytes) }
    }

    func clearLog() { log.removeAll(); pmp3HandshakeLog.removeAll() }

    /// App-side events worth having in a bug report (navigation, speed-limit lookups).
    func note(_ text: String) { append(text) }

    /// `redacted`: for a public GitHub issue — no Bluetooth addresses, pairing keys, auth answers or
    /// names of other people's devices.
    func exportLog(redacted: Bool = false) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines = ["VesNavi — Bluetooth log (PMP3 iOS baseline v4)",
                     "App version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))",
                     "iOS \(UIDevice.current.systemVersion) · \(UIDevice.current.model)",
                     "Scooter: \(connectedName ?? "-") · state: \(state) · protocol: \(linkProtocol?.rawValue ?? "-") · fw: \(firmwareInfo ?? "-")",
                     "Cobo: answer=\(coboAnswer.map { Hex.encode($0, separator: "") } ?? "-") · data link: \(server.map { "\($0.stage)" } ?? "-")",
                     "Pairing: id=\(pairing.map { Hex.encode($0.deviceID, separator: "") } ?? "-") key=\(pairing?.key.map { Hex.encode($0, separator: "") } ?? "-")",
                     "PMP3: BLE=\(pmp3BLEConnected) phase=\(pmp3Phase.rawValue) authenticationConfirmed=\(pmp3Authenticated) firmwareInfoReceived=\(pmp3FirmwareInfoReceived) dashboardStatus45=\(pmp3DashboardStatusActive) ready=\(pmp3Ready) navigationTX=\(pmp3NavigationActive) navWriteCallbacks=\(pmp3NavigationWrites); TFT display acknowledgement=unavailable",
                     "PMP3 failure: \(pmp3Failure ?? "-")",
                     "Device Information: \(deviceInformation.keys.sorted().map { "\($0)=\(deviceInformation[$0] ?? "-")" }.joined(separator: "; "))",
                     "", "GATT:"] + gattTable + ["", "LOG:"]
        // Repeated C6 updates may trim the rolling log. Keep handshake evidence separately.
        let retained = Set(pmp3HandshakeLog.map(\.id))
        let exportLines = (pmp3HandshakeLog + log.filter { !retained.contains($0.id) }).sorted { $0.time < $1.time }
        lines += exportLines.map { "\(f.string(from: $0.time))  \($0.text)" }
        let text = lines.joined(separator: "\n")
        guard redacted else { return text }
        let strangers = discovered.filter { !$0.isLikelyVespa && !["(không tên)", "(no name)"].contains($0.name) }.map(\.name)
        return BugReport.redact(text, secrets: logSecrets.flatMap { BugReport.hexVariants($0) } + strangers)
    }

    // MARK: - DashboardSink

    func send(_ state: NavigationState) {
        let text = state.hasArrived ? L("Đến nơi", "Arrived", "已到达")
            : "\(DistanceFormatter.text(state.distanceToManeuver, language: appLanguage)) · \(state.instruction)"
        lastMessage = isReady ? text : L("\(text) (xe chưa kết nối)", "\(text) (scooter not connected)", "\(text)（车辆未连接）")
        guard isReady else { return }
        sendDash(server != nil ? Cobo.dashPayload(for: state, language: appLanguage)
                               : PMP3.dashPacket(for: state, options: dashOptions, includeHeader: false))
    }

    func clear() {
        lastMessage = nil
        pmp3NavigationActive = false
        if linkProtocol == .pmp3 {
            queue.removeAll { $0.starts(with: PMP3.dashHeader + [PMP3.dashTag]) }
            append("PMP3 navigation TX stopped locally; no unverified stop command sent")
        }
        // Cobo: tell the TFT the route ended (06 03 00) once, then fall back to the idle dash.
        if lastDash != nil, server != nil { stopDashPending = true }
        lastDash = nil
    }

    // MARK: - Internals (central side)

    private var lastPeripheralID: UUID? {
        UserDefaults.standard.string(forKey: Keys.lastPeripheral).flatMap(UUID.init(uuidString:))
    }

    private func append(_ text: String) {
        let now = ProcessInfo.processInfo.systemUptime
        let delta = (now - lastLogTick) * 1000
        lastLogTick = now
        log.append(LogLine(time: Date(), text: String(format: "[mono=%.3f delta=%.1fms] ", now, delta) + text))
        if linkProtocol == .pmp3, session?.isReady != true, let line = log.last {
            pmp3HandshakeLog.append(line)
            if pmp3HandshakeLog.count > 600 { pmp3HandshakeLog.removeFirst(pmp3HandshakeLog.count - 600) }
        }
        // Trim in batches: removeFirst shifts the whole array, so don't do it on every line.
        if log.count > 2500 { log.removeFirst(log.count - 2000) }
    }

    private func enqueue(_ bytes: [UInt8]) {
        guard writeChar != nil else {
            append(L("⚠️ Chưa có kênh ghi — bỏ qua \(Hex.encode(bytes))", "⚠️ No write channel yet — dropped \(Hex.encode(bytes))", "写入通道尚未就绪，已丢弃 \(Hex.encode(bytes))"))
            return
        }
        queue.append(bytes)
        pump()
    }

    private func pump() {
        guard !writeInFlight, let p = peripheral, let c = writeChar, !queue.isEmpty else { return }
        let bytes = queue.removeFirst()
        if linkProtocol == .pmp3 {
            guard !pmp3Failed else { queue.removeAll(); return }
            if bytes.starts(with: PMP3.dashHeader + [PMP3.dashTag]), session?.canSendNavigation != true {
                append("PMP3 queued navigation dropped: authentication/readiness revoked")
                pump()
                return
            }
        }
        if linkProtocol == .pmp3 && bytes.count > p.maximumWriteValueLength(for: .withResponse) {
            failPMP3(L("Quá giới hạn GATT: \(bytes.count)", "Write exceeds negotiated GATT limit: \(bytes.count)", "写入数据超过 GATT 上限：\(bytes.count) 字节"))
            return
        }
        writeInFlight = true
        writeStarted = ProcessInfo.processInfo.systemUptime
        inFlightLength = bytes.count
        inFlightBytes = bytes
        append("TX char=\(c.uuid) len=\(bytes.count) type=withResponse phase=\(session?.phase.rawValue ?? "-") \(Hex.encode(bytes))")
        if linkProtocol == .pmp3 {
            writeDeadline?.cancel()
            writeDeadline = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 10_000_000_000) } catch { return }
                self?.failPMP3("GATT write callback timeout (10s)")
            }
        }
        session?.markWriteSubmitted(bytes)
        p.writeValue(Data(bytes), for: c, type: .withResponse)
    }

    private func apply(_ out: PMP3Session.Output) {
        syncPMP3State()
        append("PMP3 phase=\(session?.phase.rawValue ?? "-") writes=\(out.writes.map(\.count)) events=\(out.events.count)")
        for event in out.events { handle(event) }
        guard !pmp3Failed else { return }
        for w in out.writes {
            if w.starts(with: [0, 1]) { logSecrets.insert(Array(w.dropFirst(2))) }
            if w.starts(with: [0, 0x0E]) { logSecrets.insert(Array(w.dropFirst(2))) }
            enqueue(w)
        }
    }

    private func failPMP3(_ reason: String) {
        guard linkProtocol == .pmp3, !pmp3Failed else { return }
        rideReconnect = .idle
        _ = session?.abort(reason)
        pmp3Failed = true
        autoConnectOnDiscovery = false
        append("PMP3 failed: \(reason); disconnecting, automatic retry suspended until manual Connect")
        resetCentralLink()
        pmp3Phase = .failed
        pmp3Failure = reason
        if appLanguage == .zhHans {
            let terms = Bundle.main.url(forResource: "zh-Hans", withExtension: "lproj").flatMap(Bundle.init(url:))
            pmp3Failure = terms?.localizedString(forKey: reason, value: reason, table: "PMP3") ?? reason
        }
        state = .idle
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
    }

    private func handle(_ event: PMP3Session.Event) {
        switch event {
        case .pairingChanged(let p):
            pairing = p
            logSecrets.insert(p.deviceID)
            if let key = p.key { logSecrets.insert(key) }
            guard let id = peripheral?.identifier else { failPMP3("Missing peripheral identity"); return }
            do { try PMP3PairingStore.save(p, for: id) }
            catch {
                failPMP3(L("Không lưu được ghép đôi", "Cannot save pairing", "无法保存配对记录") + " (\((error as NSError).code))")
                return
            }
            append(L("Lưu pairing", "Pairing saved", "配对信息已保存"))
        case .newPairingRequested:
            append(L("🔑 Xe yêu cầu ghép đôi mới — nếu màn hình xe hỏi, hãy bấm xác nhận", "🔑 Scooter asks for a new pairing — confirm on the TFT if asked", "车辆请求首次配对，如仪表提示，请确认。"))
        case .authStatus(let bytes):
            append("PMP3 status len=\(bytes.count) payloadAllZero=\(bytes.dropFirst(2).allSatisfy { $0 == 0 }) phase=\(pmp3Phase.rawValue); before a submitted key exchange: UNCONFIRMED, no auth granted")
        case .failed(let reason):
            failPMP3(reason)
        case .authenticated:
            rideReconnect = .idle
            state = .waitingForDashboard
            handshakeDeadline?.cancel()
            handshakeDeadline = nil
            if let info = pendingDeviceInfo {
                pendingDeviceInfo = nil
                peripheral?.discoverCharacteristics(Self.deviceInfoIDs.map { CBUUID(string: $0) }, for: info)
            }
            append(L("✅ Xe chấp nhận thiết bị", "✅ Scooter accepted the phone", "车辆已接受此手机"))
        case .ready(let ready):
            state = ready ? .ready : (pmp3Authenticated ? .waitingForDashboard : .handshaking)
            append(ready ? L("✅ Được phép gửi dẫn đường PMP3", "✅ PMP3 navigation TX permitted", "PMP3 已允许发送导航") : L("Chưa xác nhận điều kiện gửi PMP3", "PMP3 TX conditions not confirmed", "PMP3 导航发送条件尚未满足"))
            if ready {
                if pmp3KeepAlive == nil { startPMP3KeepAlive() }
            } else {
                pmp3KeepAlive?.cancel()
                pmp3KeepAlive = nil
                pmp3NavigationActive = false
                lastDash = nil
                queue.removeAll { $0.starts(with: PMP3.dashHeader + [PMP3.dashTag]) }
            }
        case .firmware(let variant, let fw, let hw):
            firmwareInfo = "variant \(variant) · fw \(fw) · hw \(hw)"
            append("Firmware: \(firmwareInfo ?? "")")
        case .button(let b):
            append(L("Nút trên xe: \(b)", "Scooter button: \(b)", "车辆按键：\(b)"))
        case .unhandled(let b):
            append(L("(chưa xử lý) \(Hex.encode(b))", "(unhandled) \(Hex.encode(b))", "未处理：\(Hex.encode(b))"))
        }
    }

    private func startPMP3KeepAlive() {
        guard let expected = session, expected.canSendNavigation else { return }
        pmp3KeepAlive?.cancel()
        pmp3KeepAlive = Task { [weak self] in
            // Upstream iOS: one heartbeat ~3s after ready, then 1Hz C6 refresh.
            do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
            guard let self else { return }
            guard self.session === expected, expected.canSendNavigation else { return }
            self.enqueue(PMP3Session.heartbeat)
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard self.session === expected, expected.canSendNavigation else { return }
                if self.isReady, let dash = self.lastDash, self.queue.isEmpty { self.sendDash(dash) }
            }
        }
    }

    private func syncPMP3State() {
        pmp3Phase = session?.phase ?? .idle
        pmp3Authenticated = session?.isAuthenticated == true
        pmp3DashboardStatusActive = session?.dashboardStatusActive == true
        pmp3FirmwareInfoReceived = session?.hasFirmwareInfo == true
        pmp3Ready = session?.canSendNavigation == true
        if !pmp3Ready { pmp3NavigationActive = false }
    }

    private func readNextDeviceInfo() {
        guard let p = peripheral, !pmp3Failed, let c = deviceInfoReads.first else { return }
        append("DIS READ char=\(c.uuid)")
        p.readValue(for: c)
    }

    /// Clears the central link only; a running Cobo data link is unaffected.
    private func resetCentralLink() {
        pendingDeviceInfo = nil
        deviceInfoReads.removeAll()
        handshakeDeadline?.cancel()
        handshakeDeadline = nil
        writeDeadline?.cancel()
        writeDeadline = nil
        writeStarted = nil
        inFlightLength = 0
        inFlightBytes = []
        pmp3KeepAlive?.cancel()
        pmp3KeepAlive = nil
        session = nil
        syncPMP3State()
        if linkProtocol == .pmp3 { lastDash = nil }
        keyFetch = nil
        writeChar = nil
        queue.removeAll()
        writeInFlight = false
    }

    private func reconnectIfRemembered(force: Bool = false) {
        guard autoReconnect || force, !userDisconnected, !pmp3Failed, !awaitingScooter, server == nil,
              let central, let id = lastPeripheralID,
              let p = central.retrievePeripherals(withIdentifiers: [id]).first,
              p.state != .connected, p.state != .connecting else { return }
        peripheral = p
        p.delegate = self
        state = .connecting
        append(L("Tự kết nối lại \(p.name ?? id.uuidString) (chờ xe bật)", "Auto-reconnect \(p.name ?? id.uuidString) (waiting for the scooter)", "正在自动重连 \(p.name ?? id.uuidString)，等待车辆通电"))
        central.connect(p)  // iOS keeps this pending until the scooter is in range
    }

    /// The scooter dropped the key link right after our challenge reply. Seen on the scooter for the
    /// first ~40 s after switching it on (reply accepted unchanged afterwards); reconnecting every
    /// 0.6 s only hammers it, so wait 2, 4, 8, then 10 s. In the background a sleeping Task doesn't
    /// run, so there the pending CoreBluetooth connect is kept (see `endServerLink`).
    private func retryKeyLinkAfterRejection() {
        keyRejections += 1
        let delay = min(10, 2 << min(keyRejections - 1, 3))
        guard UIApplication.shared.applicationState == .active else {
            append(L("Xe ngắt ngay sau khi trả lời thử thách (lần \(keyRejections)) — thử lại", "Scooter dropped the link right after the challenge reply (\(keyRejections)×) — retrying", "车辆在收到认证应答后断开（第 \(keyRejections) 次），正在重试"))
            reconnectIfRemembered()
            return
        }
        append(L("Xe ngắt ngay sau khi trả lời thử thách (lần \(keyRejections)) — xe có thể vừa bật hoặc đang bận với iPhone; thử lại sau \(delay) s",
                 "Scooter dropped the link right after the challenge reply (\(keyRejections)×) — it may have just been switched on or be busy with the iPhone; retrying in \(delay) s", "车辆在收到认证应答后断开（第 \(keyRejections) 次），可能刚刚通电或正忙，将在 \(delay) 秒后重试"))
        keyRetry?.cancel()
        keyRetry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
            guard let self, !Task.isCancelled else { return }
            self.keyRetry = nil
            self.reconnectIfRemembered()
        }
    }

    /// The 6-byte auth answer may start with 0xC6 too; dash packets are always longer.
    private static func isDash(_ b: [UInt8]) -> Bool { b.count > 6 && b.first == PMP3.dashTag }

    private static func isLikelyVespa(name: String, services: [String]) -> Bool {
        let n = name.uppercased()
        return services.contains(PMP3.serviceUUID) || services.contains(Cobo.serviceUUID)
            || ["VESPA", "PIAGGIO", "BT-ROUTER", "MIA", "PMP"].contains { n.contains($0) }
    }

    // MARK: - Internals (Cobo key link → data link)

    private func handle(_ event: CoboKeyFetch.Event) {
        switch event {
        case .challenge(let b, let reply):
            append(L("🔑 Link lấy khoá: xe gửi thử thách \(Hex.encode(b))", "🔑 Key link: challenge \(Hex.encode(b))", "密钥通道收到质询：\(Hex.encode(b))"))
            guard let p = peripheral, let c = writeChar else {
                append(L("⚠️ Chưa có kênh ghi 9B00 — không trả lời được thử thách", "⚠️ No 9B00 write channel — can't answer the challenge", "缺少 9B00 写入通道，无法应答"))
                return
            }
            // The official app answers with a write command (no response) ~5 ms after the challenge.
            // Needs ATT MTU ≥ 26 (the scooter asks for 131); otherwise fall back to a (long) write request.
            let noResp = c.properties.contains(.writeWithoutResponse)
                && p.maximumWriteValueLength(for: .withoutResponse) >= reply.count
            let type: CBCharacteristicWriteType = noResp ? .withoutResponse : .withResponse
            if !noResp { append(L("⚠️ Gói ghi không phản hồi quá nhỏ (\(p.maximumWriteValueLength(for: .withoutResponse)) byte) — dùng ghi có phản hồi", "⚠️ Write-without-response too small (\(p.maximumWriteValueLength(for: .withoutResponse)) bytes) — using write with response", "无响应写入上限仅 \(p.maximumWriteValueLength(for: .withoutResponse)) 字节，改用带响应写入")) }
            append(L("TX \(Hex.encode(reply)) — trả lời thử thách, chờ xe gửi câu trả lời 6 byte", "TX \(Hex.encode(reply)) — challenge reply, waiting for the 6-byte answer", "已发送应答 \(Hex.encode(reply))，等待 6 字节回复"))
            p.writeValue(Data(reply), for: c, type: type)
            keyReplyPending = true
        case .answer(let a):
            keyReplyPending = false
            keyRejections = 0
            coboAnswer = a
            logSecrets.insert(a)
            append(L("🔑 Link lấy khoá: nhận câu trả lời \(Hex.encode(a))", "🔑 Key link: answer \(Hex.encode(a))", "密钥通道收到回复：\(Hex.encode(a))"))
            beginServerPhase()
        case .ignored(let b):
            append(L("(link lấy khoá, bỏ qua) \(Hex.encode(b))", "(key link, ignored) \(Hex.encode(b))", "密钥通道已忽略：\(Hex.encode(b))"))
        }
    }

    /// Mirrors the official app: advertise the Cobo service, then close the key link ourselves;
    /// the scooter reconnects to the iPhone's GATT server within a fraction of a second.
    private func beginServerPhase() {
        guard let pm = peripheralManager, pm.state == .poweredOn, coboServiceAdded else {
            append(L("⚠️ iPhone chưa sẵn sàng làm máy chủ Bluetooth — đóng link và thử lại", "⚠️ iPhone GATT server not ready — closing the link, will retry", "iPhone GATT 服务尚未就绪，关闭连接后重试"))
            addCoboServiceIfNeeded()
            if let p = peripheral { central?.cancelPeripheralConnection(p) }  // didDisconnect retries
            return
        }
        awaitingScooter = true
        state = .waitingForScooter
        if !pm.isAdvertising {
            pm.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [CBUUID(string: Cobo.serviceUUID)]])
        }
        append(L("Phát quảng bá dịch vụ Cobo và đóng link lấy khoá (giống app chính hãng)", "Advertising the Cobo service and closing the key link (like the official app)", "正在广播 Cobo 服务并关闭密钥通道"))
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        serverWatchdog?.cancel()
        serverWatchdog = Task { [weak self] in
            // The official app also re-runs the key link ~10 s after a scooter that never connected back.
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self, !Task.isCancelled, self.awaitingScooter else { return }
            self.append(L("⚠️ Xe không kết nối vào iPhone sau 10 s — thử lại từ đầu", "⚠️ Scooter didn't connect back within 10 s — starting over", "车辆 10 秒内没有回连，正在重试"))
            self.endServerLink(reconnect: true)
        }
    }

    private func addCoboServiceIfNeeded() {
        guard let pm = peripheralManager, !coboServiceAdded else { return }
        let write = CBMutableCharacteristic(type: CBUUID(string: Cobo.writeCharacteristicUUID),
                                            properties: [.write, .writeWithoutResponse], value: nil, permissions: [.writeable])
        let indicate = CBMutableCharacteristic(type: CBUUID(string: Cobo.notifyCharacteristicUUID),
                                               properties: [.notify, .indicate], value: nil, permissions: [.readable])
        let service = CBMutableService(type: CBUUID(string: Cobo.serviceUUID), primary: true)
        service.characteristics = [write, indicate]
        pm.add(service)
        coboIndicateChar = indicate
        coboServiceAdded = true
    }

    private func indicate(_ bytes: [UInt8]) {
        indications.append(bytes)
        pumpIndications()
    }

    /// Indications are flow-controlled: when `updateValue` returns false, wait for
    /// `peripheralManagerIsReady(toUpdateSubscribers:)` and continue from there.
    private func pumpIndications() {
        guard scooterSubscribed, let pm = peripheralManager, let ch = coboIndicateChar, let c = scooterCentral else { return }
        while let next = indications.first {
            guard pm.updateValue(Data(next), for: ch, onSubscribedCentrals: [c]) else { return }
            indications.removeFirst()
            if !Self.isDash(next) {
                append("TX⇢ \(Hex.encode(next))")
            } else if next != lastLoggedDash {
                lastLoggedDash = next
                append("TX⇢ dash \(Hex.encode(next))")
            }
        }
    }

    private func handle(_ event: CoboServerSession.Event) {
        switch event {
        case .answerSent:
            append(L("🔑 Xe hỏi câu trả lời → đã gửi, bắt đầu khởi tạo PMP2", "🔑 Scooter asked for the answer → sent, starting PMP2 init", "车辆请求认证应答，已发送并开始初始化 PMP2"))
        case .missingAnswer:
            append(L("⚠️ Xe hỏi câu trả lời nhưng link lấy khoá chưa cung cấp — sẽ thử lại", "⚠️ Scooter asked for the answer but the key link has none — will retry", "车辆请求应答，但密钥通道尚未收到，将重试"))
            endServerLink(reconnect: true)
        case .command(let cmd, let payload):
            append(L("Xe → lệnh DQ", "Scooter → DQ command", "收到车辆 DQ 指令") + " 0x\(String(format: "%02X", cmd)) [\(Hex.encode(payload))]")
        case .canData(let b):
            updateTelemetry(b)
            if Date().timeIntervalSince(lastCanLog) > 5 {
                lastCanLog = Date()
                append(L("Xe → dữ liệu CAN \(Hex.encode(b)) (chỉ ghi mỗi 5 s)", "Scooter → CAN data \(Hex.encode(b)) (logged every 5 s)", "收到车辆 CAN 数据 \(Hex.encode(b))（每 5 秒记录一次）"))
            }
        case .ready:
            state = .ready
            if server?.initSkipped != true { stallResetTried = false }
            append(L("✅ Màn hình sẵn sàng nhận dẫn đường (PMP2)", "✅ TFT ready for navigation (PMP2)", "PMP2 仪表已可显示导航"))
            clockSync = clockSyncEnabled ? CoboClockSync() : nil
            startCoboStream()
        case .unhandled(let b):
            append(L("(chưa xử lý) \(Hex.encode(b))", "(unhandled) \(Hex.encode(b))", "未处理：\(Hex.encode(b))"))
        }
    }

    /// Official cadence: dash every ~0.5 s; the two 0x27 reads start ~2 s after init.
    private func startCoboStream() {
        coboStream?.cancel()
        coboStream = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            var tick = 0
            while !Task.isCancelled {
                guard let self, let server = self.server, server.stage == .ready else { return }
                if tick % 20 == 0 {
                    // 0x27 read: once after ~2 s, retried every ~10 s until the scooter answers (0x30).
                    for frame in server.readRequestFrames() { self.indicate(frame) }
                }
                self.indications.removeAll { Self.isDash($0) }
                if let popup = self.popup, self.popupTicksLeft > 0 {
                    // Like the official app: the pop-up replaces the dash packet for a few packets.
                    self.popupTicksLeft -= 1
                    if self.popupTicksLeft == 0 { self.popup = nil }
                    self.indications.removeAll { $0.first == 0xC2 }
                    self.indicate(popup)
                } else if self.stopDashPending {
                    self.stopDashPending = false
                    self.indicate(Cobo.stopDash)
                } else {
                    self.indicate(self.lastDash ?? self.idleDashPacket())
                }
                self.stepClockSync()
                tick += 1
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    /// Lab / settings: set the TFT clock now, whatever the automatic setting says.
    func syncClockNow() {
        guard server?.stage == .ready else {
            append(L("⚠️ Chỉnh giờ chỉ gửi được khi xe ✅ Sẵn sàng (PMP2)", "⚠️ The clock can only be set while the scooter is ✅ Ready (PMP2)", "需等待 PMP2 就绪才能同步仪表时间"))
            return
        }
        clockSync = CoboClockSync()
        append(L("🕒 Sẽ chỉnh giờ xe ở đầu phút tới", "🕒 Setting the scooter clock at the start of the next minute", "将在下一分钟开始时同步仪表时间"))
    }

    /// One step of the clock setting per stream tick, next to the dash packet (never instead of it).
    private func stepClockSync() {
        guard var sync = clockSync, !sync.isDone else { return }
        let now = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
        let frames = sync.tick(hour: now.hour ?? 0, minute: now.minute ?? 0, second: now.second ?? 0)
        clockSync = sync
        guard !frames.isEmpty else { return }
        if sync.sent == 1 {
            append(L("🕒 Chỉnh giờ xe: đồng hồ xe \(Self.clockText(latestTelemetry)) → điện thoại \(Self.clockText(now.hour, now.minute))",
                     "🕒 Setting the scooter clock: scooter \(Self.clockText(latestTelemetry)) → phone \(Self.clockText(now.hour, now.minute))", "正在同步仪表时间：仪表 \(Self.clockText(latestTelemetry))，手机 \(Self.clockText(now.hour, now.minute))"))
        }
        for frame in frames { indicate(frame) }
        guard sync.isDone else { return }
        // The TFT reports its clock in the engine data: say whether it took the new time.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard let self, !Task.isCancelled, self.server?.stage == .ready else { return }
            let phone = Calendar.current.dateComponents([.hour, .minute], from: Date())
            guard let t = self.latestTelemetry, let h = t.clockHour, let m = t.clockMinute else {
                self.append(L("🕒 Đã gửi giờ; chưa có dữ liệu đồng hồ từ xe để kiểm tra", "🕒 Time sent; no clock data from the scooter to check it", "已发送时间，尚未收到仪表时钟数据"))
                return
            }
            let ok = h == phone.hour && m == phone.minute
            self.append(ok
                ? L("🕒 ✅ Đồng hồ xe đã khớp điện thoại: \(Self.clockText(h, m))", "🕒 ✅ Scooter clock matches the phone: \(Self.clockText(h, m))", "仪表与手机时间一致：\(Self.clockText(h, m))")
                : L("🕒 ⚠️ Đồng hồ xe vẫn là \(Self.clockText(h, m)) (điện thoại \(Self.clockText(phone.hour, phone.minute))) — màn hình này có thể không nhận lệnh chỉnh giờ",
                    "🕒 ⚠️ Scooter clock still shows \(Self.clockText(h, m)) (phone \(Self.clockText(phone.hour, phone.minute))) — this TFT may not take the clock setting", "仪表仍显示 \(Self.clockText(h, m))，手机为 \(Self.clockText(phone.hour, phone.minute))，此仪表可能不支持校时"))
        }
    }

    private static func clockText(_ hour: Int?, _ minute: Int?) -> String {
        guard let hour, let minute else { return "--:--" }
        return String(format: "%02d:%02d", hour, minute)
    }

    private static func clockText(_ t: ScooterTelemetry?) -> String { clockText(t?.clockHour, t?.clockMinute) }

    /// Pop-up on the TFT (two lines, ASCII, ≤ 20 chars each). Cobo data link only.
    func showPopup(_ line1: String, _ line2: String) {
        guard server?.stage == .ready else {
            append(L("⚠️ Popup chỉ gửi được khi xe ✅ Sẵn sàng", "⚠️ Pop-ups need the scooter to be ✅ Ready", "仪表就绪后才能发送弹窗"))
            return
        }
        popup = Cobo.popupPayload(line1, line2)
        popupTicksLeft = Cobo.popupRepeats
        append("Popup: \(line1) / \(line2)")
    }

    private func idleDashPacket() -> [UInt8] {
        guard idleDisplay != .off, let t = latestTelemetry, let text = Cobo.infoText(t, language: appLanguage) else { return Cobo.idleDash }
        return Cobo.infoDash(text, navigationScreen: true)
    }

    private func checkWarnings(_ t: ScooterTelemetry) {
        guard warningsEnabled else { return }
        if let c = t.coolantC, t.engineRunning, c >= 105 {
            warn(.coolantHot, L("Nhiet do cao", "Engine hot", "发动机温度过高"), L("Nuoc mat \(c)C", "Coolant \(c)C", "冷却液 \(c)°C"))
        }
        // Running engine should charge at ~13.5–14.5 V; below 12.5 V for 30 s means it isn't.
        if let v = t.batteryVolts, t.engineRunning, v < 12.5 {
            if lowChargeSince == nil { lowChargeSince = Date() }
            if let since = lowChargeSince, Date().timeIntervalSince(since) > 30 {
                warn(.notCharging, L("Ac quy khong sac", "Not charging", "未充电"), String(format: "%.1fV", v))
            }
        } else {
            lowChargeSince = nil
        }
        if let v = t.batteryVolts, !t.engineRunning, v < 11.8 {
            warn(.batteryLow, L("Ac quy yeu", "Battery low", "电池电压过低"), String(format: "%.1fV", v))
        }
    }

    /// At most one pop-up per warning every 5 minutes.
    private func warn(_ w: Warning, _ line1: String, _ line2: String) {
        if let last = lastWarning[w], Date().timeIntervalSince(last) < 300 { return }
        lastWarning[w] = Date()
        showPopup(line1, line2)
    }

    private func updateTelemetry(_ frame: [UInt8]) {
        guard let t = CoboTelemetry.parse(frame, into: latestTelemetry ?? ScooterTelemetry()) else { return }
        publish(t)
    }

    private func publish(_ t: ScooterTelemetry) {
        latestTelemetry = t
        // The scooter sends ~4 frames a second. Trips and warnings use every frame, but the UI only
        // needs a couple of refreshes a second (and almost none in the background): every publish
        // re-renders the views that read it, which is what heats a phone up.
        let now = Date()
        let interval: TimeInterval = isForeground ? 0.5 : 5
        if telemetry == nil || now.timeIntervalSince(lastTelemetryPublish) >= interval {
            lastTelemetryPublish = now
            telemetryAt = now
            if t != telemetry { telemetry = t }
        }
        onTelemetry?(t)
        if let rpm = t.rpm, rpm > peakRPM { peakRPM = rpm }
        if let c = t.coolantC, t.engineRunning, c > (peakCoolantC ?? Int.min) { peakCoolantC = c }
        checkWarnings(t)
    }

    private func endServerLink(reconnect: Bool) {
        serverWatchdog?.cancel()
        serverWatchdog = nil
        coboStream?.cancel()
        coboStream = nil
        peripheralManager?.stopAdvertising()
        let wasCobo = awaitingScooter || server != nil
        if telemetry != nil { onDataLinkEnded?() }
        awaitingScooter = false
        server = nil
        scooterCentral = nil
        scooterSubscribed = false
        indications.removeAll()
        coboAnswer = nil
        clockSync = nil
        lastLoggedDash = nil
        telemetry = nil
        latestTelemetry = nil
        telemetryAt = nil
        popup = nil
        popupTicksLeft = 0
        lowChargeSince = nil
        if wasCobo, [.waitingForScooter, .handshaking, .ready].contains(state) { state = .idle }
        guard reconnect else { return }
        // Immediately, not after a delay: in the background a sleeping Task doesn't run until the app
        // is woken again (seen on the scooter: no reconnect after an ignition cycle), while a pending
        // CoreBluetooth connect is kept by iOS and wakes the app when the scooter comes back.
        // Part of the handshake itself, so retry even when auto-reconnect is off.
        reconnectIfRemembered(force: true)
    }
}

// MARK: - CBCentralManagerDelegate

extension VespaBLE: CBCentralManagerDelegate {
    /// iOS relaunched the app in the background with a pending/open connection.
    nonisolated func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]) ?? []
        MainActor.assumeIsolated {
            guard let id = lastPeripheralID, let p = restored.first(where: { $0.identifier == id }) else { return }
            restoredPeripheral = p
            peripheral = p
            p.delegate = self
            append(L("Khôi phục Bluetooth sau khi iOS mở lại app (\(p.name ?? "xe"))", "Bluetooth restored after iOS relaunched the app (\(p.name ?? "scooter"))", "iOS 重新启动 App 后已恢复蓝牙（\(p.name ?? "scooter")）"))
        }
    }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let s = central.state
        MainActor.assumeIsolated {
            switch s {
            case .poweredOn:
                if state == .off || state == .unauthorized { state = .idle }
                append(L("Bluetooth bật", "Bluetooth on", "蓝牙已开启"))
                if let p = restoredPeripheral {
                    restoredPeripheral = nil
                    if p.state == .connected {
                        beginConnectedLink(p)
                        return
                    }
                    if p.state == .connecting {
                        state = .connecting
                        return
                    }
                }
                if autoConnectOnDiscovery {
                    autoConnectOnDiscovery = false
                    quickConnect()
                } else {
                    reconnectIfRemembered()
                }
            case .unauthorized:
                state = .unauthorized
            default:
                state = .off
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let id = peripheral.identifier
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let services = ((advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []).map(\.uuidString)
        let rssi = RSSI.intValue
        MainActor.assumeIsolated {
            let item = Discovered(id: id, name: name.isEmpty ? L("(không tên)", "(no name)", "（未命名）") : name, rssi: rssi, services: services,
                                  isLikelyVespa: Self.isLikelyVespa(name: name, services: services))
            if let i = discovered.firstIndex(where: { $0.id == id }) {
                discovered[i] = item
            } else {
                discovered.append(item)
                append(L("Thấy: \(item.name) RSSI \(rssi) dịch vụ [\(services.joined(separator: ","))]", "Found: \(item.name) RSSI \(rssi) services [\(services.joined(separator: ","))]", "发现 \(item.name)，信号强度 \(rssi)，服务 [\(services.joined(separator: ","))]"))
            }
            // Auto-connect only on a sure match (known service or the scooter's own name).
            if autoConnectOnDiscovery,
               services.contains(Cobo.serviceUUID) || services.contains(PMP3.serviceUUID)
                || ["BT-ROUTER", "VESPA"].contains(where: { name.uppercased().contains($0) }) {
                autoConnectOnDiscovery = false
                connect(id)
            }
            discovered.sort { ($0.isLikelyVespa ? 1 : 0, $0.rssi) > ($1.isLikelyVespa ? 1 : 0, $1.rssi) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            beginConnectedLink(peripheral)
        }
    }

    private func beginConnectedLink(_ peripheral: CBPeripheral) {
        guard peripheral === self.peripheral, !userDisconnected, !isConnected else { return }
        keyRetry?.cancel()
        keyRetry = nil
        pmp3Failed = false
        gattTable.removeAll()
        deviceInformation.removeAll()
        pmp3Failure = nil
        pmp3NavigationWrites = 0
        pmp3LastWrite = nil
        firmwareInfo = nil
        connectedName = peripheral.name
        state = .discovering
        resetCentralLink()
        linkProtocol = nil
        pmp3BLEConnected = false
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Keys.lastPeripheral)
        append(L("Đã kết nối \(peripheral.name ?? "") — đọc toàn bộ dịch vụ", "Connected \(peripheral.name ?? "") — reading all services", "已连接 \(peripheral.name ?? "")，正在读取服务"))
        peripheral.discoverServices(nil)
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let msg = error?.localizedDescription ?? "?"
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            pmp3BLEConnected = false
            append(L("Kết nối thất bại: \(msg)", "Connection failed: \(msg)", "连接失败：\(msg)"))
            state = .idle
            if rideReconnect.tracks(peripheral.identifier) {
                rideReconnect = .idle
                pmp3Failed = true
                pmp3Phase = .failed
                pmp3Failure = msg
                return
            }
            reconnectIfRemembered()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        let msg = error?.localizedDescription ?? L("bình thường", "normal", "正常")
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral else { return }
            pmp3BLEConnected = false
            if !userDisconnected, !pmp3Failed,
               linkProtocol == .pmp3 || rideReconnect.tracks(peripheral.identifier) {
                let cause = error as NSError?
                let peerLost = cause?.domain == CBErrorDomain && cause?.code == CBError.peripheralDisconnected.rawValue
                if autoReconnect, rideReconnect.shouldReconnect(peripheral.identifier, session: session, peerLost: peerLost) {
                    append(session?.isAuthenticated == true
                           ? "PMP3 authenticated link ended; scheduling reconnect"
                           : "PMP3 peer disconnected before proof on return link; scheduling one pending reconnect")
                } else if session?.isAuthenticated != true {
                    rideReconnect = .idle
                    pmp3Failed = true
                    pmp3Failure = L("Ngắt trước xác thực: \(msg)", "Disconnected before authentication: \(msg)", "认证完成前连接已断开：\(msg)")
                    append("PMP3 disconnected before authentication; automatic retry suspended")
                }
            }
            resetCentralLink()
            if pmp3Failed { pmp3Phase = .failed }
            connectedName = nil
            if awaitingScooter || server != nil {
                // Expected: we closed the Cobo key link ourselves; the data link takes over.
                append(L("Đã đóng link lấy khoá (\(msg)) — chờ xe kết nối vào iPhone", "Key link closed (\(msg)) — waiting for the scooter to connect back", "密钥通道已关闭（\(msg)），等待车辆回连"))
                return
            }
            append(L("Mất kết nối (\(msg))", "Disconnected (\(msg))", "已断开（\(msg)）"))
            state = .idle
            let rejected = keyReplyPending
            keyReplyPending = false
            guard rejected else {
                // After `resetStalledDataLink` the restart is part of the handshake, even with auto-reconnect off.
                reconnectIfRemembered(force: stallResetting)
                return
            }
            retryKeyLinkAfterRejection()
        }
    }
}

// MARK: - CBPeripheralDelegate (central side)

extension VespaBLE: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral, !pmp3Failed else { return }
            if let error { append(L("Lỗi đọc dịch vụ: \(error.localizedDescription)", "Service discovery error: \(error.localizedDescription)", "服务发现失败：\(error.localizedDescription)")) }
            append(L("Dịch vụ: \(services.map(\.uuid.uuidString).joined(separator: ", "))", "Services: \(services.map(\.uuid.uuidString).joined(separator: ", "))", "服务：\(services.map(\.uuid.uuidString).joined(separator: ", "))"))
            if services.contains(where: { $0.uuid == CBUUID(string: PMP3.serviceUUID) }) {
                linkProtocol = .pmp3
                pmp3BLEConnected = true
            } else if services.contains(where: { $0.uuid == CBUUID(string: Cobo.serviceUUID) }) {
                linkProtocol = .cobo
                rideReconnect = .idle
                if !coboServiceAdded { append(L("⚠️ Dịch vụ máy chủ Cobo trên iPhone chưa sẵn sàng", "⚠️ Cobo GATT service on the iPhone not ready", "iPhone 上的 Cobo GATT 服务尚未就绪")) }
            } else {
                linkProtocol = nil
                state = .unknownService
                append(L("⚠️ Không có dịch vụ PMP3 (0x1815) hay Cobo — chưa hỗ trợ xe này", "⚠️ No PMP3 (0x1815) or Cobo service — this scooter isn't supported yet", "未找到 PMP3（1815）或 Cobo 服务，暂不支持此车"))
            }
            if let linkProtocol { append(L("Giao thức: \(linkProtocol.rawValue)", "Protocol: \(linkProtocol.rawValue)", "协议：\(linkProtocol.rawValue)")) }
            guard peripheral == self.peripheral, !pmp3Failed else { return }
            if linkProtocol == .pmp3, let primary = services.first(where: { $0.uuid == CBUUID(string: PMP3.serviceUUID) }) {
                pendingDeviceInfo = services.first { $0.uuid == CBUUID(string: "180A") }
                peripheral.discoverCharacteristics(nil, for: primary)
            } else {
                for s in services { peripheral.discoverCharacteristics(nil, for: s) }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let chars = service.characteristics ?? []
        let serviceID = service.uuid
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral, !pmp3Failed else { return }
            if serviceID == CBUUID(string: "180A"), linkProtocol == .pmp3 {
                if let error { append("DIS discovery error: \(error.localizedDescription)") }
                deviceInfoReads = chars.filter { Self.deviceInfoIDs.contains($0.uuid.uuidString) && $0.properties.contains(.read) }
                readNextDeviceInfo()
                return
            }
            for c in chars {
                let line = "\(serviceID.uuidString) / \(c.uuid.uuidString) [\(Self.describe(c.properties))]"
                gattTable.append(line)
                append("GATT \(line)")
            }
            let ids: (service: String, write: String, notify: String)
            switch linkProtocol {
            case .pmp3: ids = (PMP3.serviceUUID, PMP3.writeCharacteristicUUID, PMP3.notifyCharacteristicUUID)
            case .cobo: ids = (Cobo.serviceUUID, Cobo.writeCharacteristicUUID, Cobo.notifyCharacteristicUUID)
            case nil: return
            }
            guard serviceID == CBUUID(string: ids.service) else { return }
            writeChar = chars.first { $0.uuid == CBUUID(string: ids.write) }
            if linkProtocol == .pmp3 {
                guard writeChar?.properties.contains(.write) == true else {
                    failPMP3("2A56 missing write-with-response property")
                    return
                }
                handshakeDeadline?.cancel()
                handshakeDeadline = Task { [weak self] in
                    do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                    self?.failPMP3("Notify subscription callback timeout (30s)")
                }
            }
            // Create the key-link parser before subscribing so the first notification can't be missed.
            if linkProtocol == .cobo { keyFetch = CoboKeyFetch() }
            if let notify = chars.first(where: { $0.uuid == CBUUID(string: ids.notify) }) {
                state = .handshaking
                if linkProtocol == .pmp3, notify.isNotifying {
                    self.peripheral(peripheral, didUpdateNotificationStateFor: notify, error: nil)
                } else {
                    peripheral.setNotifyValue(true, for: notify)
                }
            } else {
                append(L("⚠️ Không thấy kênh notify \(ids.notify)", "⚠️ Notify characteristic \(ids.notify) not found", "找不到通知特征 \(ids.notify)"))
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let notifying = characteristic.isNotifying
        let id = peripheral.identifier
        let msg = error?.localizedDescription
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral, !pmp3Failed else { return }
            append("NOTIFY char=\(characteristic.uuid) enabled=\(notifying) error=\(msg ?? "none")")
            if let msg { failPMP3(L("Lỗi bật notify: \(msg)", "Notify subscription: \(msg)", "订阅通知失败：\(msg)")); append(L("Lỗi bật notify: \(msg)", "Notify error: \(msg)", "订阅通知失败：\(msg)")); return }
            guard notifying else {
                failPMP3("PMP3 notification subscription disabled")
                return
            }
            if linkProtocol == .cobo, characteristic.uuid == CBUUID(string: Cobo.notifyCharacteristicUUID) {
                append(L("Link lấy khoá: đã bật notify — chờ xe gửi thử thách", "Key link: notify on — waiting for the challenge", "密钥通道已订阅通知，正在等待质询"))
                return
            }
            guard characteristic.uuid == CBUUID(string: PMP3.notifyCharacteristicUUID) else { return }
            guard session == nil else { return }
            let stored: PMP3Pairing?
            do { stored = try PMP3PairingStore.load(id) }
            catch {
                failPMP3(L("Không đọc được ghép đôi", "Cannot read saved pairing", "无法读取已保存的配对记录") + " (\((error as NSError).code))")
                return
            }
            append("PMP3 pairing load: recordPresent=\(stored != nil) keyPresent=\(stored?.key?.count == 8)")
            if stored == nil, !UIApplication.shared.isProtectedDataAvailable {
                failPMP3(L("Mở khoá iPhone để đọc ghép đôi", "Unlock the iPhone to read pairing", "请解锁 iPhone 后重连，以读取本机配对记录。"))
                return
            }
            pairing = stored
            if let stored { logSecrets.insert(stored.deviceID) }
            if let key = stored?.key { logSecrets.insert(key) }
            let s = PMP3Session(pairing: stored, phoneName: UIDevice.current.name)
            session = s
            append(L("Notify 2A5A bật — MTU ghi tối đa \(peripheral.maximumWriteValueLength(for: .withResponse)) byte — bắt đầu bắt tay", "Notify 2A5A on — max write \(peripheral.maximumWriteValueLength(for: .withResponse)) bytes — starting handshake", "已订阅 2A5A，单次最多可写 \(peripheral.maximumWriteValueLength(for: .withResponse)) 字节，开始握手"))
            handshakeDeadline?.cancel()
            handshakeDeadline = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return }
                guard let self, self.session === s else { return }
                let reason = s.pairing.key == nil
                    ? L("Chưa nhận yêu cầu ghép đôi từ xe", "No pairing request received from the scooter", "仪表尚未发起首次配对，本机没有此车的配对密钥。请按首次配对流程进入仪表配对模式。")
                    : L("Hết thời gian xác thực", "Authentication timed out", "已保存此车配对记录，本次认证超时。")
                if let failure = s.authenticationTimedOut(reason) { self.apply(failure) }
            }
            append("PMP3 identity=name ASCII <=20 bytes, no NUL/padding (format unverified); firmware unknown until exchange")
            apply(s.start())
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let bytes = [UInt8](characteristic.value ?? Data())
        let uuid = characteristic.uuid
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral, !pmp3Failed else { return }
            if characteristic.service?.uuid == CBUUID(string: "180A") {
                guard deviceInfoReads.first?.uuid == characteristic.uuid else { return }
                let value = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .controlCharacters)
                deviceInformation[uuid.uuidString] = error == nil && !value.isEmpty ? value : "unavailable"
                append("DIS char=\(uuid) len=\(bytes.count) text=\(value) hex=\(Hex.encode(bytes)) error=\(error?.localizedDescription ?? "none")")
                deviceInfoReads.removeFirst()
                readNextDeviceInfo()
                return
            }
            if let error { failPMP3(L("Lỗi đọc: \(error.localizedDescription)", "Notify read: \(error.localizedDescription)", "读取通知失败：\(error.localizedDescription)")); return }
            append("RX char=\(uuid) len=\(bytes.count) phase=\(session?.phase.rawValue ?? "-") \(Hex.encode(bytes))")
            if uuid == CBUUID(string: Cobo.notifyCharacteristicUUID), let keyFetch {
                handle(keyFetch.handle(bytes))
            } else if uuid == CBUUID(string: PMP3.notifyCharacteristicUUID), let session {
                apply(session.handle(bytes, unacknowledgedWrite: writeInFlight ? inFlightBytes : nil))
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let msg = error?.localizedDescription
        MainActor.assumeIsolated {
            guard peripheral == self.peripheral, !pmp3Failed else { return }
            let elapsed = writeStarted.map { (ProcessInfo.processInfo.systemUptime - $0) * 1000 } ?? -1
            append("WRITE_CALLBACK char=\(characteristic.uuid) len=\(inFlightLength) elapsedMs=\(elapsed) error=\(msg ?? "none")")
            guard characteristic.uuid == writeChar?.uuid else { return }
            if linkProtocol == .pmp3 {
                pmp3LastWrite = L("\(inFlightLength) byte · \(msg ?? "GATT OK")", "\(inFlightLength) bytes · \(msg ?? "GATT accepted")", "\(inFlightLength) 字节 · \(msg ?? "GATT 写入成功")")
                if msg == nil, inFlightBytes.starts(with: PMP3.dashHeader + [PMP3.dashTag]) {
                    pmp3NavigationWrites += 1
                    pmp3NavigationActive = isReady && lastDash != nil
                }
            }
            writeDeadline?.cancel()
            writeStarted = nil
            if let msg, linkProtocol == .pmp3 { failPMP3(L("Lỗi ghi GATT: \(msg)", "GATT write: \(msg)", "GATT 写入失败：\(msg)")); return }
            writeInFlight = false
            pump()
        }
    }

    private nonisolated static func describe(_ p: CBCharacteristicProperties) -> String {
        var parts: [String] = []
        if p.contains(.read) { parts.append("read") }
        if p.contains(.write) { parts.append("write") }
        if p.contains(.writeWithoutResponse) { parts.append("writeNoResp") }
        if p.contains(.notify) { parts.append("notify") }
        if p.contains(.indicate) { parts.append("indicate") }
        return parts.joined(separator: ",")
    }
}

// MARK: - CBPeripheralManagerDelegate (Cobo data link, iPhone = GATT server)

extension VespaBLE: CBPeripheralManagerDelegate {
    /// iOS relaunched the app in the background: our GATT service is still published.
    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, willRestoreState dict: [String: Any]) {
        let services = (dict[CBPeripheralManagerRestoredStateServicesKey] as? [CBMutableService]) ?? []
        let cobo = services.first { $0.uuid == CBUUID(string: Cobo.serviceUUID) }
        let notifyID = CBUUID(string: Cobo.notifyCharacteristicUUID)
        let indicate = cobo?.characteristics?.first(where: { $0.uuid == notifyID }) as? CBMutableCharacteristic
        MainActor.assumeIsolated {
            guard let indicate else { return }
            coboIndicateChar = indicate
            coboServiceAdded = true
            append(L("Khôi phục dịch vụ Cobo sau khi iOS mở lại app", "Cobo service restored after iOS relaunched the app", "iOS 重新启动 App 后已恢复 Cobo 服务"))
        }
    }

    nonisolated func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        let s = peripheral.state
        MainActor.assumeIsolated {
            if s == .poweredOn {
                addCoboServiceIfNeeded()
            } else {
                coboServiceAdded = false
                endServerLink(reconnect: false)
            }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        let msg = error?.localizedDescription
        MainActor.assumeIsolated {
            if let msg {
                coboServiceAdded = false
                append(L("⚠️ Không đăng ký được dịch vụ Cobo trên iPhone: \(msg)", "⚠️ Couldn't register the Cobo service on the iPhone: \(msg)", "无法在 iPhone 上注册 Cobo 服务：\(msg)"))
            } else {
                append(L("Đã đăng ký dịch vụ Cobo trên iPhone (chế độ máy chủ)", "Cobo service registered on the iPhone (server mode)", "已在 iPhone 注册 Cobo 服务（外设模式）"))
            }
        }
    }

    nonisolated func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        let msg = error?.localizedDescription
        MainActor.assumeIsolated {
            append(msg.map { L("⚠️ Lỗi phát quảng bá: \($0)", "⚠️ Advertising error: \($0)", "蓝牙广播错误：\($0)") } ?? L("Đang phát quảng bá dịch vụ Cobo", "Advertising the Cobo service", "正在广播 Cobo 服务"))
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                                       didSubscribeTo characteristic: CBCharacteristic) {
        let maxLen = central.maximumUpdateValueLength
        let isCobo = characteristic.uuid == CBUUID(string: Cobo.notifyCharacteristicUUID)
        MainActor.assumeIsolated {
            guard isCobo else { return }
            endStallReset()
            serverWatchdog?.cancel()
            serverWatchdog = nil
            awaitingScooter = false
            peripheral.stopAdvertising()
            scooterCentral = central
            scooterSubscribed = true
            peakRPM = 0
            peakCoolantC = nil
            if server == nil { server = CoboServerSession(answer: coboAnswer) }
            if state != .ready { state = .handshaking }
            append(L("Xe đã kết nối vào iPhone (link dữ liệu) — gói tối đa \(maxLen) byte", "Scooter connected to the iPhone (data link) — max packet \(maxLen) bytes", "车辆已回连 iPhone，数据包上限为 \(maxLen) 字节"))
            if maxLen < 128 { append(L("⚠️ Gói tối đa < 128 byte — gói 0x28 (128 byte) sẽ không gửi được", "⚠️ Max packet < 128 bytes — the 0x28 packet (128 bytes) won't fit", "数据包上限小于 128 字节，无法发送 128 字节的 0x28 报文")) }
            pumpIndications()
            serverWatchdog = Task { [weak self] in await self?.watchInit() }
        }
    }

    /// Every 2 s without a write from the scooter during init: indicate the unanswered step again
    /// (`CoboServerSession.retryStalledInit`), then carry on with dash packets only
    /// (`proceedWithoutInit`) — or report, if the scooter never asked for the answer.
    private func watchInit() async {
        var seen = serverWrites
        var quietSeconds = 0
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let server, server.stage != .ready else { return }
            if serverWrites != seen {
                seen = serverWrites
                quietSeconds = 0
                continue
            }
            quietSeconds += 2
            let again = server.retryStalledInit()
            // Before the scooter's first request there is nothing to resend: report after 8 s as before.
            if again.isEmpty, server.stage == .waitingForRequest, quietSeconds < 8 { continue }
            guard !again.isEmpty else {
                if server.stage == .initializing, !stallResetTried, let id = lastPeripheralID {
                    stallResetTried = true
                    resetStalledDataLink(id)
                } else if server.proceedWithoutInit() {
                    // The scooter keeps the link and shows dash packets even so (issue #6): navigate anyway.
                    append(L("⚠️ Xe không hoàn tất khởi tạo nhưng vẫn giữ link — vẫn gửi dẫn đường (không có thông số động cơ)",
                             "⚠️ Scooter didn't finish the init but kept the link — sending navigation anyway (no engine data)", "车辆未完成初始化，仍保持连接。将继续发送导航，暂无发动机数据。"))
                    handle(.ready)
                } else {
                    append(L("⚠️ Xe dừng giữa chừng khi khởi tạo (\(server.stage)) — tắt/bật chìa khoá xe rồi thử lại", "⚠️ Scooter stopped during init (\(server.stage)) — cycle the ignition and try again", "车辆初始化停在 \(server.stage)，请重新给仪表通电后再试"))
                }
                return
            }
            append(L("↻ Xe chưa trả lời sau 2 s — gửi lại bước khởi tạo (lần \(server.initRetries)/\(CoboServerSession.maxInitRetries))",
                     "↻ No answer from the scooter after 2 s — resending the init step (\(server.initRetries)/\(CoboServerSession.maxInitRetries))", "车辆 2 秒内未应答，重发初始化步骤（\(server.initRetries)/\(CoboServerSession.maxInitRetries)）"))
            for frame in again { indicate(frame) }
        }
    }

    /// Seen on the scooter (issue #6, 2026-11-01): a data link stalled after our 0x01 recovers when the
    /// phone opens a key link next to it — the scooter sends no challenge, drops both links ~5 s later,
    /// and the next full cycle completes the init, engine data included. iOS can't drop the scooter's
    /// data link from the server side, so this is how the app starts over. A second stall goes on with
    /// dash packets only (`proceedWithoutInit`).
    private func resetStalledDataLink(_ id: UUID) {
        append(L("↻ Xe kẹt khởi tạo — mở link lấy khoá để xe tự ngắt link cũ, rồi làm lại từ đầu",
                 "↻ Init stalled — opening a key link so the scooter drops the stalled link, then starting over", "初始化停滞，正在重新建立密钥通道以恢复连接"))
        endServerLink(reconnect: false)
        connect(id)
        stallResetting = true
        stallResetWatchdog?.cancel()
        stallResetWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard let self, !Task.isCancelled, self.stallResetting, !self.awaitingScooter, self.server == nil else { return }
            // The scooter kept the key link open without a challenge: close it, the reconnect starts over.
            self.append(L("⚠️ Xe chưa ngắt sau 15 s — đóng link lấy khoá và thử lại", "⚠️ Scooter still connected after 15 s — closing the key link and retrying", "车辆 15 秒后仍保持连接，正在关闭密钥通道后重试"))
            if let p = self.peripheral { self.central?.cancelPeripheralConnection(p) }
        }
    }

    private func endStallReset() {
        stallResetting = false
        stallResetWatchdog?.cancel()
        stallResetWatchdog = nil
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral,
                                       didUnsubscribeFrom characteristic: CBCharacteristic) {
        let isCobo = characteristic.uuid == CBUUID(string: Cobo.notifyCharacteristicUUID)
        MainActor.assumeIsolated {
            guard isCobo else { return }
            append(L("Xe đã ngắt link dữ liệu — làm lại từ link lấy khoá", "Scooter dropped the data link — starting again from the key link", "车辆已断开数据通道，正在重新连接密钥通道"))
            endServerLink(reconnect: true)
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        let writeID = CBUUID(string: Cobo.writeCharacteristicUUID)
        let items = requests.map { (uuid: $0.characteristic.uuid, bytes: [UInt8]($0.value ?? Data()), central: $0.central) }
        let first = requests.first
        MainActor.assumeIsolated {
            for item in items where item.uuid == writeID {
                serverWrites += 1
                if scooterCentral == nil { scooterCentral = item.central }
                if server == nil { server = CoboServerSession(answer: coboAnswer) }
                guard let server else { continue }
                let out = server.handleWrite(item.bytes)
                if !out.events.contains(where: { if case .canData = $0 { return true } else { return false } }) {
                    append("RX⇠ \(Hex.encode(item.bytes))")
                }
                for e in out.events { handle(e) }
                for i in out.indications { indicate(i) }
            }
            // Every write request must be answered once, or the scooter's ATT transaction times out.
            if let first { peripheral.respond(to: first, withResult: .success) }
        }
    }

    nonisolated func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        MainActor.assumeIsolated {
            request.value = Data()
            peripheral.respond(to: request, withResult: .success)
        }
    }

    nonisolated func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        MainActor.assumeIsolated { pumpIndications() }
    }
}

#if DEBUG
extension VespaBLE {
    /// README recordings (`-demoMode YES`, simulator has no Bluetooth): pretend the scooter is
    /// connected and stream plausible engine data; `speedKmh` follows the route simulation.
    func startDemo(speedKmh: @escaping @MainActor () -> Double) {
        isDemo = true
        state = .ready
        linkProtocol = .cobo  // dash packets then wait for a data link that never comes: nothing is sent
        connectedName = "BT-ROUTER"
        Task { [weak self] in
            var seconds = 0.0
            var odometer = 12_480.0
            while !Task.isCancelled {
                guard let self else { return }
                let speed = speedKmh()
                odometer += speed / 3600 / 2
                var t = ScooterTelemetry()
                t.rpm = speed > 0 ? Int(3_600 + speed * 60 + 400 * sin(seconds)) : Int(1_700 + 40 * sin(seconds * 3))
                t.coolantC = min(88, 74 + Int(seconds / 4))
                t.intakeAirC = 36
                t.ambientC = 31
                t.batteryVolts = 14.3 + 0.1 * sin(seconds / 2)
                t.odometerKm = Int(odometer)
                t.rearWheelKmh = speed
                t.frontWheelKmh = speed
                t.dashboardSpeedKmh = Int((speed * 1.08).rounded())
                t.fuelBars = 5
                t.throttle = speed > 0 ? Int(22 + 8 * sin(seconds)) : 0
                t.fuelLitersPerHour = speed > 0 ? 1.1 + speed / 60 : 0.25
                t.milLamp = 0
                self.publish(t)
                seconds += 0.5
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }
}
#endif
