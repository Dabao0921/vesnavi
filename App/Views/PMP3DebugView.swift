import NavCore
import SwiftUI

/// Read-only protocol diagnostics plus existing, authenticated navigation arrows.
struct PMP3DebugView: View {
    @Environment(AppModel.self) private var model
    private var ble: VespaBLE { model.vespa }

    var body: some View {
        Form {
            Section {
                status(L("Kết nối BLE", "BLE connected"), ble.pmp3BLEConnected)
                status(L("Đã xác nhận xác thực", "Authentication confirmed"), ble.pmp3Authenticated)
                status(L("Đã nhận thông tin firmware", "Firmware information received"), ble.pmp3FirmwareInfoReceived)
                status(L("Trạng thái 45 đang bật", "Dashboard status 45 active"), ble.pmp3DashboardStatusActive)
                status(L("Được phép gửi dẫn đường", "Navigation sending permitted"), ble.pmp3Ready)
                status(L("Đang gửi dẫn đường", "Navigation TX active"), ble.pmp3NavigationActive)
                LabeledContent(L("Giai đoạn", "Handshake phase"), value: ble.pmp3Phase.rawValue)
                LabeledContent(L("Khoá", "Pairing key"), value: ble.pairing?.key == nil
                               ? L("Chưa có", "Missing") : L("Đã lưu; xem xác thực ở trên", "Stored; check authentication above"))
            } header: {
                Text("PMP3 / 1815")
            } footer: {
                Text(L("Trạng thái 45 và thông tin firmware được ghi riêng. Ghi GATT thành công không xác nhận mũi tên đã hiển thị trên xe.",
                       "Dashboard status 45 and firmware information are recorded separately. A successful GATT write does not confirm an arrow on the display."))
            }

            if let failure = ble.pmp3Failure {
                Section(L("Kết nối chưa hoàn tất", "Connection incomplete")) {
                    Text(failure).textSelection(.enabled)
                    Text(L("Đã dừng tự kết nối lại. Dùng Bluetooth Lab để kết nối lại khi sẵn sàng.",
                           "Automatic retries are suspended. Use Bluetooth Lab to reconnect when ready."))
                        .foregroundStyle(.secondary)
                }
            }

            Section(L("Thông tin thiết bị", "Device information")) {
                info("Manufacturer", "2A29")
                info("Model", "2A24")
                info("Hardware", "2A27")
                info("Firmware", "2A26")
                info("Software", "2A28")
            }

            Section {
                Button(L("Gửi rẽ trái · 200 m", "Send left turn · 200 m")) {
                    ble.sendTestDash(icon: PMP3.Icon.left, distance: 200, road: "VesNavi")
                }
                Button(L("Gửi rẽ phải · 200 m", "Send right turn · 200 m")) {
                    ble.sendTestDash(icon: PMP3.Icon.right, distance: 200, road: "VesNavi")
                }
                Button(L("Dừng gửi", "Stop sending")) { ble.clear() }
            } header: {
                Text(L("Mũi tên dẫn đường", "Navigation arrows"))
            } footer: {
                Text(L("Chỉ bật sau khi xác nhận xác thực và trạng thái 45. Không gửi lệnh thử chưa biết.",
                       "Available after confirmed authentication and an active dashboard status 45. Sends only existing navigation messages."))
            }
            .disabled(!ble.isReady || ble.linkProtocol != .pmp3)

            Section(L("Kết quả ghi", "Write results")) {
                LabeledContent(L("Ghi C6 thành công", "C6 write callbacks accepted"), value: String(ble.pmp3NavigationWrites))
                Text(ble.pmp3LastWrite ?? L("Chưa có callback", "No callback yet"))
                    .textSelection(.enabled)
                Text(L("Xác nhận hiển thị từ xe: chưa có dữ liệu", "Display acknowledgement: unavailable"))
                    .foregroundStyle(.secondary)
            }

            Section {
                ShareLink(item: LogExport(ble: ble), preview: SharePreview("vespa-bluetooth-log.txt")) {
                    Label(L("Xuất log đầy đủ", "Export complete log"), systemImage: "square.and.arrow.up")
                }
                ForEach(ble.log.suffix(80).reversed()) { line in
                    Text("\(line.time.formatted(date: .omitted, time: .standard))  \(line.text)")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            } header: {
                Text(L("Nhật ký PMP3", "PMP3 log"))
            }
        }
        .navigationTitle("PMP3")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func status(_ label: String, _ value: Bool) -> some View {
        LabeledContent(label, value: value ? L("Có", "Yes") : L("Không", "No"))
    }

    private func info(_ label: String, _ uuid: String) -> some View {
        LabeledContent(label, value: ble.deviceInformation[uuid] ?? L("Chưa đọc được", "Not read"))
    }
}
