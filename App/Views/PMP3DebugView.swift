import NavCore
import SwiftUI

/// Read-only protocol diagnostics plus existing, authenticated navigation arrows.
struct PMP3DebugView: View {
    @Environment(AppModel.self) private var model
    private var ble: VespaBLE { model.vespa }

    var body: some View {
        Form {
            Section {
                status(L("Kết nối BLE", "BLE connected", "BLE 已连接"), ble.pmp3BLEConnected)
                status(L("Đã xác nhận xác thực", "Authentication confirmed", "认证已确认"), ble.pmp3Authenticated)
                status(L("Đã nhận thông tin firmware", "Firmware information received", "已收到固件信息"), ble.pmp3FirmwareInfoReceived)
                status(L("Trạng thái 45 đang bật", "Dashboard status 45 active", "仪表状态 45 已激活"), ble.pmp3DashboardStatusActive)
                status(L("Được phép gửi dẫn đường", "Navigation sending permitted", "允许发送导航"), ble.pmp3Ready)
                status(L("Đang gửi dẫn đường", "Navigation TX active", "正在发送导航"), ble.pmp3NavigationActive)
                LabeledContent(L("Giai đoạn", "Handshake phase", "握手阶段"), value: phaseTitle)
                LabeledContent(L("Khoá", "Pairing key", "配对密钥"), value: ble.pairing?.key == nil
                               ? L("Chưa có", "Missing", "缺失") : L("Đã lưu; xem xác thực ở trên", "Stored; check authentication above", "已保存；认证状态见上方"))
            } header: {
                Text("PMP3 / 1815")
            } footer: {
                Text(L("Trạng thái 45 và thông tin firmware được ghi riêng. Ghi GATT thành công không xác nhận mũi tên đã hiển thị trên xe.",
                       "Dashboard status 45 and firmware information are recorded separately. A successful GATT write does not confirm an arrow on the display.", "仪表状态 45 和固件信息单独记录。GATT 写入成功仅表示数据已写入，是否显示箭头请以仪表为准。"))
            }

            if let failure = ble.pmp3Failure {
                Section(L("Kết nối chưa hoàn tất", "Connection incomplete", "连接尚未完成")) {
                    Text(failure).textSelection(.enabled)
                    Text(L("Đã dừng tự kết nối lại. Dùng Bluetooth Lab để kết nối lại khi sẵn sàng.",
                           "Automatic retries are suspended. Use Bluetooth Lab to reconnect when ready.", "自动重试已暂停，可在蓝牙调试页面手动重连。"))
                        .foregroundStyle(.secondary)
                }
            }

            Section(L("Thông tin thiết bị", "Device information", "设备信息")) {
                info(L("Manufacturer", "Manufacturer", "制造商"), "2A29")
                info(L("Model", "Model", "型号"), "2A24")
                info(L("Hardware", "Hardware", "硬件版本"), "2A27")
                info(L("Firmware", "Firmware", "固件版本"), "2A26")
                info(L("Software", "Software", "软件版本"), "2A28")
            }

            Section {
                Button(L("Gửi rẽ trái · 200 m", "Send left turn · 200 m", "发送左转 · 200 米")) {
                    ble.sendTestDash(icon: PMP3.Icon.left, distance: 200, road: "VesNavi")
                }
                Button(L("Gửi rẽ phải · 200 m", "Send right turn · 200 m", "发送右转 · 200 米")) {
                    ble.sendTestDash(icon: PMP3.Icon.right, distance: 200, road: "VesNavi")
                }
                Button(L("Dừng gửi", "Stop sending", "停止发送")) { ble.clear() }
            } header: {
                Text(L("Mũi tên dẫn đường", "Navigation arrows", "导航箭头"))
            } footer: {
                Text(L("Chỉ bật sau khi xác nhận xác thực và trạng thái 45. Không gửi lệnh thử chưa biết.",
                       "Available after confirmed authentication and an active dashboard status 45. Sends only existing navigation messages.", "认证通过且仪表状态 45 已激活后可用。此处发送标准导航提示。"))
            }
            .disabled(!ble.isReady || ble.linkProtocol != .pmp3)

            Section(L("Kết quả ghi", "Write results", "写入结果")) {
                LabeledContent(L("Ghi C6 thành công", "C6 write callbacks accepted", "C6 写入成功回调次数"), value: String(ble.pmp3NavigationWrites))
                Text(ble.pmp3LastWrite ?? L("Chưa có callback", "No callback yet", "尚无写入回调"))
                    .textSelection(.enabled)
                Text(L("Xác nhận hiển thị từ xe: chưa có dữ liệu", "Display acknowledgement: unavailable", "暂无仪表显示回执"))
                    .foregroundStyle(.secondary)
            }

            Section {
                ShareLink(item: LogExport(ble: ble), preview: SharePreview("vespa-bluetooth-log.txt")) {
                    Label(L("Xuất log đầy đủ", "Export complete log", "导出完整日志"), systemImage: "square.and.arrow.up")
                }
                ForEach(ble.log.suffix(80).reversed()) { line in
                    Text("\(line.time.formatted(date: .omitted, time: .standard))  \(line.text)")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            } header: {
                Text(L("Nhật ký PMP3", "PMP3 log", "PMP3 日志"))
            }
        }
        .navigationTitle("PMP3")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var phaseTitle: String {
        let phase = ble.pmp3Phase
        guard appLanguage == .zhHans else { return phase.rawValue }
        switch phase {
        case .idle: return "空闲"
        case .identifying: return "正在识别手机"
        case .awaitingPairing: return "等待仪表配对请求"
        case .authenticating: return "正在认证"
        case .accepted: return "认证通过，等待仪表"
        case .ready: return "就绪"
        case .failed: return "失败"
        }
    }

    private func status(_ label: String, _ value: Bool) -> some View {
        LabeledContent(label, value: value ? L("Có", "Yes", "是") : L("Không", "No", "否"))
    }

    private func info(_ label: String, _ uuid: String) -> some View {
        LabeledContent(label, value: ble.deviceInformation[uuid] ?? L("Chưa đọc được", "Not read", "尚未读到"))
    }
}
