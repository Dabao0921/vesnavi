import NavCore
import SwiftUI
import UniformTypeIdentifiers

/// On-scooter test bench: connect, watch the handshake, push test arrows, export the log.
struct BluetoothLabView: View {
    @Environment(AppModel.self) private var model
    @State private var icon = 11
    @State private var distance = 200
    @State private var roadName = "Lê Lợi"
    @State private var rawHex = ""
    @State private var rawWithHeader = false
    @State private var popupLine1 = "Xin chao"
    @State private var popupLine2 = "VesNavi"
    @State private var showReport = false

    private var ble: VespaBLE { model.vespa }

    var body: some View {
        @Bindable var ble = model.vespa
        Form {
            Section {
                NavigationLink("PMP3 / 180 Tech") { PMP3DebugView() }
            }
            Section(L("Trạng thái", "Status", "状态")) {
                LabeledContent(L("Kết nối", "Connection", "连接"), value: ble.state.title)
                if let name = ble.connectedName { LabeledContent(L("Xe", "Scooter", "车辆"), value: name) }
                if let proto = ble.linkProtocol { LabeledContent(L("Giao thức", "Protocol", "协议"), value: proto.rawValue) }
                if let fw = ble.firmwareInfo { LabeledContent(L("Firmware", "Firmware", "固件版本"), value: fw) }
                LabeledContent(L("Ghép đôi", "Pairing", "配对"), value: ble.pairing?.key == nil ? L("Chưa", "None", "无") : L("Đã có khoá", "Key stored", "已保存密钥"))
                Toggle(L("Tự kết nối lại khi bật xe", "Auto-reconnect when the scooter starts", "车辆通电时自动重连"), isOn: $ble.autoReconnect)
                if ble.isConnected {
                    Button(L("Ngắt kết nối", "Disconnect", "断开连接"), role: .destructive) { ble.disconnect() }
                }
                Button(L("Quên ghép đôi (ghép lại từ đầu)", "Forget pairing (pair again from scratch)", "忘记配对（下次需重新配对）"), role: .destructive) { ble.forgetPairing() }
            }

            Section {
                if ble.state == .scanning {
                    Button(L("Dừng quét", "Stop scan", "停止扫描")) { ble.stopScan() }
                } else {
                    Button(L("🔍 Quét thiết bị Bluetooth", "🔍 Scan Bluetooth devices", "扫描蓝牙设备")) { ble.startScan() }
                }
                ForEach(ble.discovered) { d in
                    Button { ble.connect(d.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text((d.isLikelyVespa ? "🛵 " : "") + d.name).foregroundStyle(.primary)
                            Text("RSSI \(d.rssi)" + (d.services.isEmpty ? "" : " · " + d.services.joined(separator: ", ")))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(L("Tìm xe", "Find the scooter", "查找车辆"))
            } footer: {
                Text(L("Xe PMP2 (GTS Supertech): giống app chính hãng, ghép đôi một lần theo hướng dẫn Vespa: trên màn hình xe chọn Settings → Configuration → Pairing configuration, rồi Cài đặt iPhone → Bluetooth → \"BT ROUTER\" (mã 0000 nếu được hỏi), sau đó mới kết nối ở đây. Bật chìa khoá để màn hình TFT sáng, đứng gần xe. Thiết bị nghi là Vespa (có dịch vụ 1815 hoặc tên VESPA/BT-ROUTER) có biểu tượng 🛵. Nếu không chắc, chạm từng cái và xem log.", "PMP2 scooters (GTS Supertech): like the official app, pair once following Vespa's guide: on the scooter display choose Settings → Configuration → Pairing configuration, then iPhone Settings → Bluetooth → \"BT ROUTER\" (code 0000 if asked), and only then connect here. Turn the key so the TFT is on and stay close to the scooter. Likely Vespa devices (service 1815 or named VESPA/BT-ROUTER) are marked 🛵. If unsure, tap each one and check the log.", "PMP2 车型（如 GTS Supertech）首次配对时，请在仪表的设置 → 配置 → 配对配置中开启配对，再到 iPhone 设置 → 蓝牙选择 BT ROUTER。如需配对码，输入 0000。仪表通电后，请靠近车辆并在此连接。"))
            }

            Section {
                LabeledContent(L("Trạng thái", "Status", "状态"), value: ble.state.title)
            } header: {
                Text("PMP2 / Cobo (GTS Supertech)")
            } footer: {
                Text(L("Giống app chính hãng: iPhone kết nối xe để lấy khoá, tự ngắt, rồi xe kết nối ngược vào iPhone (\"Chờ xe kết nối vào iPhone…\"). Khi ✅ Sẵn sàng, màn hình xe hiện \"NO ADDRESS\" cho tới khi bạn bắt đầu dẫn đường. Để app mở cạnh xe rồi xuất log để kiểm tra.", "Like the official app: the iPhone connects to the scooter to fetch a key, disconnects, then the scooter connects back to the iPhone (\"Waiting for the scooter…\"). Once ✅ Ready, the scooter display shows \"NO ADDRESS\" until you start navigating. Keep the app open near the scooter, then export the log to check.", "PMP2 握手时，iPhone 先连接车辆获取密钥，随后断开并等待车辆回连。就绪后，仪表会显示 NO ADDRESS，直到导航开始。"))
            }

            Section {
                HStack {
                    preset("⬅️ 200m", icon: PMP3.Icon.left, distance: 200)
                    preset("➡️ 50m", icon: PMP3.Icon.right, distance: 50)
                    preset("⬆️ 1,2km", icon: PMP3.Icon.straight, distance: 1200)
                }
                HStack {
                    preset(L("↩️ Quay đầu", "↩️ U-turn", "掉头"), icon: PMP3.Icon.uTurnCounterClockwise, distance: 120)
                    preset(L("🔄 Vòng xuyến", "🔄 Roundabout", "环岛"), icon: PMP3.Icon.roundaboutCCWStraight, distance: 300)
                    preset(L("🏁 Đến nơi", "🏁 Arrive", "到达"), icon: PMP3.Icon.arrive, distance: 10)
                }
                Stepper(L("Mã icon: \(icon)", "Icon code: \(icon)", "图标编号：\(icon)"), value: $icon, in: 0...255)
                Stepper(L("Khoảng cách: \(distance) m", "Distance: \(distance) m", "距离：\(distance) 米"), value: $distance, in: 0...20_000, step: 50)
                TextField(L("Tên đường", "Street name", "道路名称"), text: $roadName)
                Picker(L("Kiểu chữ (tag 4)", "Text style (tag 4)", "文字样式（标签 4）"), selection: $ble.dashOptions.textMode) {
                    Text(L("Thường", "Plain", "普通")).tag(PMP3.TextMode.plain)
                    Text("FF 00").tag(PMP3.TextMode.modeFF)
                    Text("01 00").tag(PMP3.TextMode.mode01)
                    Text("02 00").tag(PMP3.TextMode.mode02)
                }
                Toggle(L("Chữ IN HOA", "UPPERCASE", "大写"), isOn: $ble.dashOptions.uppercase)
                Button(L("Gửi icon \(icon)", "Send icon \(icon)", "发送图标 \(icon)")) { sendTest(icon: UInt8(icon), distance: distance) }
            } header: {
                Text(L("Gửi thử lên màn hình", "Test on the display", "仪表显示测试"))
            } footer: {
                Text(L("Cần trạng thái ✅ Sẵn sàng. Hoặc vào màn hình chính → chọn điểm đến → Mô phỏng: hướng rẽ sẽ được gửi lên xe liên tục.", "Needs ✅ Ready. Or on the main screen pick a destination → Simulation: turns are sent to the scooter continuously.", "仪表就绪后可测试。在主界面选择目的地并启动模拟导航，可连续发送转向提示。"))
            }
            .disabled(!ble.isReady)

            Section {
                TextField(L("Dòng 1", "Line 1", "第一行"), text: $popupLine1)
                TextField(L("Dòng 2", "Line 2", "第二行"), text: $popupLine2)
                Button(L("Gửi popup", "Send pop-up", "发送弹窗")) { ble.showPopup(popupLine1, popupLine2) }
            } header: {
                Text(L("Popup (thử nghiệm)", "Pop-up (experimental)", "仪表弹窗（实验功能）"))
            } footer: {
                Text(L("Gói C2 của app gốc, hiện ~4 giây. Cần trạng thái ✅ Sẵn sàng.", "The official app's C2 packet, shown for ~4 s. Needs ✅ Ready.", "发送 C2 报文，弹窗约显示 4 秒。需先等待仪表就绪。"))
            }

            Section {
                Button(L("🕒 Chỉnh giờ xe theo điện thoại", "🕒 Set the scooter clock from the phone", "同步手机时间到仪表")) { ble.syncClockNow() }
            } header: {
                Text(L("Đồng hồ xe (thử nghiệm)", "Scooter clock (experimental)", "仪表时钟（实验功能）"))
            } footer: {
                Text(L("Gửi ở đầu phút kế tiếp; log ghi giờ xe trước và sau. Cần trạng thái ✅ Sẵn sàng, chỉ với xe \"BT ROUTER\".", "Sent at the start of the next minute; the log shows the scooter's time before and after. Needs ✅ Ready, \"BT ROUTER\" scooters only.", "在下一分钟开始时发送。日志会显示同步前后的时间。仅适用于已就绪的 BT ROUTER 车型。"))
            }
            .disabled(!ble.isReady)

            Section(L("Gửi byte thô (debug)", "Send raw bytes (debug)", "发送原始字节（调试）")) {
                TextField(L("VD: 48 42", "e.g. 48 42", "例如 48 42"), text: $rawHex)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                Toggle(L("Thêm header PMP3 55 01 05", "Add PMP3 header 55 01 05", "添加 PMP3 报文头 55 01 05"), isOn: $rawWithHeader)
                Button(L("Gửi", "Send", "发送")) {
                    guard let bytes = Hex.decode(rawHex), !bytes.isEmpty else { return }
                    ble.sendRaw((rawWithHeader ? PMP3.dashHeader : []) + bytes)
                }
                .disabled(Hex.decode(rawHex)?.isEmpty ?? true)
            }
            .disabled(!ble.isReady || ble.linkProtocol == .pmp3)

            if !ble.gattTable.isEmpty {
                Section(L("Dịch vụ GATT", "GATT services", "GATT 服务")) {
                    ForEach(ble.gattTable, id: \.self) { Text($0).font(.caption.monospaced()) }
                }
            }

            Section {
                // Built only when shared — building it on every redraw is slow with a long log.
                Button { showReport = true } label: {
                    Label(L("Báo lỗi lên GitHub (kèm log)", "Report a bug on GitHub (with log)", "附日志在 GitHub 上反馈"), systemImage: "ladybug")
                }
                .sheet(isPresented: $showReport) { BugReportView(includeLog: true) }
                ShareLink(item: LogExport(ble: ble), preview: SharePreview("vespa-bluetooth-log.txt")) {
                    Label(L("Xuất log (gửi cho dev)", "Export log (send to dev)", "导出日志"), systemImage: "square.and.arrow.up")
                }
                Button(L("Xoá log", "Clear log", "清除日志")) { ble.clearLog() }
                ForEach(ble.log.suffix(200).reversed()) { line in
                    Text("\(line.time.formatted(date: .omitted, time: .standard))  \(line.text)")
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }
            } header: {
                Text(L("Log (\(ble.log.count) dòng, mới nhất ở trên)", "Log (\(ble.log.count) lines, newest first)", "日志（共 \(ble.log.count) 条，最新在前）"))
            }
        }
        .navigationTitle(L("Bluetooth Lab", "Bluetooth Lab", "蓝牙调试"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { ble.ensureCentral() }
    }

    private func preset(_ title: String, icon: UInt8, distance: Int) -> some View {
        Button(title) { sendTest(icon: icon, distance: distance) }
            .buttonStyle(.bordered)
            .font(.caption)
            .frame(maxWidth: .infinity)
    }

    private func sendTest(icon: UInt8, distance: Int) {
        self.icon = Int(icon)
        ble.sendTestDash(icon: icon, distance: distance, road: roadName)
    }
}

/// Log text produced lazily when the share sheet asks for it.
struct LogExport: Transferable {
    let ble: VespaBLE

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { export in
            await Data(export.ble.exportLog().utf8)
        }
        .suggestedFileName("vespa-bluetooth-log.txt")
    }
}
