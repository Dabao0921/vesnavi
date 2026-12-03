import NavCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.simulationSpeedKmh) private var simulationSpeed = 30.0
    @AppStorage(SettingsKey.keepScreenOn) private var keepScreenOn = false
    @AppStorage(SettingsKey.rememberParking) private var rememberParking = true

    var body: some View {
        @Bindable var ble = model.vespa
        @Bindable var navigation = model
        @Bindable var speedLimits = model.speedLimits
        NavigationStack {
            Form {
                Section {
                    Picker(selection: languageBinding) {
                        ForEach(AppLanguage.allCases) { Text($0.label).tag($0) }
                    } label: {
                        Label(L("Ngôn ngữ / Language", "Language / 语言", "语言"), systemImage: "globe")
                    }
                    .accessibilityIdentifier("languagePicker")
                }

                Section {
                    Toggle(isOn: $ble.autoReconnect) {
                        Label(L("Tự kết nối khi bật xe", "Auto-connect when the scooter starts", "车辆通电时自动连接"), systemImage: "antenna.radiowaves.left.and.right")
                    }
                    LabeledContent {
                        Text(ble.state.title)
                    } label: {
                        Label(L("Trạng thái", "Status", "状态"), systemImage: "scooter")
                    }
                } header: {
                    Text(L("Xe", "Scooter", "车辆"))
                } footer: {
                    Text(L("Chạm vào biểu tượng xe ở màn hình chính để xem thông số và kết nối.", "Tap the scooter badge on the main screen for engine data and connecting.", "在主界面点击车辆图标，可连接车辆或查看车辆数据。"))
                }

                Section {
                    Picker(selection: $ble.idleDisplay) {
                        ForEach(VespaBLE.IdleDisplay.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label(L("Khi không dẫn đường", "When not navigating", "未导航时"), systemImage: "text.alignleft")
                    }
                    Toggle(isOn: $ble.warningsEnabled) {
                        Label(L("Cảnh báo popup", "Pop-up warnings", "弹窗提醒"), systemImage: "exclamationmark.bubble")
                    }
                } header: {
                    Text(L("Màn hình xe (thử nghiệm)", "Scooter display (experimental)", "仪表显示（实验功能）"))
                } footer: {
                    Text(L("Dòng chữ hiện nhiệt độ nước làm mát và điện áp ắc quy, ví dụ \"NUOC 85C  AQ 13.8V\". Màn hình xe chuyển sang giao diện dẫn đường để hiện dòng chữ. Popup báo khi nước làm mát ≥ 105°C, ắc quy không sạc hoặc yếu (tối đa 1 lần / 5 phút).", "The text line shows coolant temperature and battery voltage, e.g. \"COOL 85C  BAT 13.8V\". The scooter display switches to its navigation layout to show the line. Pop-ups warn when coolant ≥ 105°C or the battery is not charging or low (at most once every 5 minutes).", "仪表可切到导航布局显示冷却液温度与电池电压。冷却液温度达到 105°C，或电池未充电、电压偏低时，最多每 5 分钟弹窗提醒一次。"))
                }

                Section {
                    Toggle(isOn: $ble.clockSyncEnabled) {
                        Label(L("Tự chỉnh giờ xe theo điện thoại", "Set the scooter clock from the phone", "同步手机时间到仪表"), systemImage: "clock.arrow.2.circlepath")
                    }
                } footer: {
                    Text(L("Mỗi lần kết nối, app đặt đồng hồ trên màn hình xe theo giờ điện thoại, vào đầu phút kế tiếp. Chỉ dành cho màn hình TFT của Vespa GTS / Primavera kết nối kiểu \"BT ROUTER\"; chưa kiểm chứng trên xe — đừng bật với dòng xe khác.", "On every connection the app sets the clock on the scooter display from the phone's time, at the start of the next minute. Only for the TFT of the Vespa GTS / Primavera that connects as \"BT ROUTER\"; not verified on a scooter yet — leave it off on other models.", "每次连接后，在下一分钟开始时同步手机时间。仅用于以 BT ROUTER 连接的 GTS 或 Primavera 仪表。尚未实车验证，其他车型请关闭。"))
                }

                Section {
                    Toggle(L("Dùng dẫn đường AMap", "Use Amap navigation", "使用高德导航"), isOn: $navigation.usesAMap)
                    if model.usesAMap {
                        Toggle(L("Giọng nói AMap", "Amap voice guidance", "高德语音播报"), isOn: Binding(get: { model.amap.voiceEnabled }, set: { model.amap.voiceEnabled = $0 }))
                        LabeledContent("Bundle ID") { Text(model.amap.bundleIdentifier).font(.footnote).textSelection(.enabled) }
                    }
                    LabeledContent(L("Dịch vụ", "Service", "服务"), value: model.usesAMap ? "Amap / 高德" : "Apple Maps")
                    LabeledContent(L("Loại đường", "Route profile", "路线类型"),
                                   value: L("Ô tô · tránh cao tốc và phí", "Driving · avoid highways and tolls", "驾车 · 避开高速和收费道路"))
                    if !model.usesAMap {
                    Toggle(L("Căn tuyến tại Trung Quốc đại lục", "Mainland China map alignment", "中国大陆地图对齐"),
                           isOn: $navigation.mainlandMapAlignment)
                    Text(L("Chỉ áp dụng cho điểm đến ở Trung Quốc đại lục. Tắt nếu bản đồ của bạn đã căn đúng tuyến.",
                           "Applies to mainland China destinations only. Turn off if your map already aligns routes correctly.", "仅对中国大陆目的地生效。路线已贴合道路时可关闭。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    if let fix = model.location.lastLocation {
                        LabeledContent(L("Độ chính xác GPS", "GPS accuracy", "GPS 定位精度"),
                                       value: String(format: "±%.0f m", fix.horizontalAccuracy))
                    }
                    LabeledContent(L("Quyền vị trí chính xác", "Precise location permission", "精确位置权限"),
                                   value: model.location.hasPrecisePermission ? L("Bật", "On", "已开启") : L("Tắt", "Off", "关闭"))
                } header: {
                    Text(L("Tìm đường", "Routing", "路线规划"))
                } footer: {
                    if model.usesAMap {
                        Text(L("Bản đồ, tìm kiếm và dẫn đường trực tiếp dùng SDK AMap. Tuyến ô tô tránh cao tốc và phí; không kiểm tra đầy đủ lệnh cấm xe máy.", "Maps, search and live guidance use the Amap SDK. Driving routes avoid highways and tolls; motorcycle restrictions are not fully checked.", "地图、搜索和实时导航使用高德 SDK。驾车路线会避开高速和收费道路，但可能经过摩托车限行路段。"))
                    } else {
                    Text(L("Tìm kiếm, bản đồ và tuyến đường đều dùng Apple Maps, không cần API key. Yêu cầu tránh cao tốc và phí là tuỳ chọn của tuyến ô tô, không kiểm tra lệnh cấm xe máy. Nếu Apple không tìm được đường, app báo lỗi để bạn chọn lại.", "Search, map and directions use Apple Maps; no API key is needed. Avoiding highways and tolls is a driving-route preference, not motorcycle routing; motorcycle restrictions are not checked. If Apple cannot find a route, the app reports the error so you can choose again.", "搜索、地图和路线由苹果地图提供，无需 API Key。避开高速和收费道路属于驾车偏好，路线可能经过摩托车限行路段。无法规划时可重新选择目的地。"))
                    }
                }

                Section {
                    Toggle(isOn: $keepScreenOn) {
                        Label(L("Giữ màn hình điện thoại sáng", "Keep the phone screen on", "保持屏幕常亮"), systemImage: "sun.max")
                    }
                    if !model.usesAMap {
                    Picker(selection: $speedLimits.source) {
                        Text(L("Tắt", "Off", "关闭")).tag(SpeedLimitSource.off)
                        Text("OpenStreetMap").tag(SpeedLimitSource.osm)
                        Text(L("OpenStreetMap + luật VN", "OpenStreetMap + VN rules", "OpenStreetMap 与越南限速规则")).tag(SpeedLimitSource.osmWithVietnamDefaults)
                        Text(L("GraphHopper (cần key)", "GraphHopper (key needed)", "GraphHopper（需要 Key）")).tag(SpeedLimitSource.graphHopper)
                    } label: {
                        Label(L("Giới hạn tốc độ", "Speed limit", "限速"), systemImage: "exclamationmark.octagon")
                    }
                    }
                } header: {
                    Text(L("Dẫn đường", "Navigation", "导航"))
                } footer: {
                    if model.usesAMap {
                        Text(L("AMap tiếp tục dẫn đường khi khoá màn hình. Chưa gửi giới hạn tốc độ từ AMap lên xe.", "Amap continues guidance with the screen locked. Amap speed limits are not sent to the scooter in this version.", "锁屏时高德会继续导航。此版本尚不向仪表发送高德限速。"))
                    } else {
                    Text(L("Màn hình điện thoại có thể tắt khi dẫn đường để tiết kiệm pin. Giới hạn tốc độ hiện trên màn hình xe và trong app; nguồn miễn phí: OpenStreetMap (không cần key). \"+ luật VN\": đường chưa có dữ liệu thì ước theo Thông tư 38/2024 (trong khu dân cư: 60 km/h đường đôi/một chiều ≥ 2 làn, 50 km/h còn lại), ghi \"ước tính\".", "The phone screen may turn off while navigating to save battery. The speed limit shows on the scooter and in the app; free source: OpenStreetMap (no key). \"+ VN rules\": roads without data use Vietnam's Circular 38/2024 (built-up areas: 60 km/h on divided or one-way roads with ≥ 2 lanes, 50 km/h otherwise), marked \"estimate\".", "导航时可息屏省电。限速可在仪表和手机上显示。OpenStreetMap 无需 Key。启用越南规则后，缺少数据的道路按越南 38/2024 号规定估算，并标记为“估算”。"))
                    }
                }

                Section {
                    Toggle(isOn: $rememberParking) {
                        Label(L("Nhớ chỗ đỗ xe", "Remember parking spot", "记住停车位置"), systemImage: "parkingsign")
                    }
                    .onChange(of: rememberParking) { _, on in
                        if on { model.location.requestAlways() }
                    }
                    if rememberParking && !model.location.hasAlways {
                        Button(L("Cho phép vị trí \"Luôn luôn\"", "Allow \"Always\" location", "允许始终访问位置")) { model.location.requestAlways() }
                    }
                } footer: {
                    Text(L("Lưu vị trí lúc tắt xe. Để lấy được vị trí khi điện thoại trong túi, cần quyền vị trí \"Luôn luôn\"; nếu không, chỉ lưu được khi app đang mở (hoặc đang dẫn đường).", "Saves the location when the scooter is switched off. With the phone in a pocket this needs \"Always\" location access; otherwise it only works while the app is open (or navigating).", "车辆熄火时保存位置。手机放在口袋中时需允许“始终”访问位置，否则仅在 App 打开或导航时记录。"))
                }

                Section {
                    Stepper(value: $simulationSpeed, in: 10...80, step: 5) {
                        Label(L("Tốc độ: \(Int(simulationSpeed)) km/h", "Speed: \(Int(simulationSpeed)) km/h", "速度：\(Int(simulationSpeed)) 公里/小时"), systemImage: "play.circle")
                    }
                } header: {
                    Text(L("Chạy thử", "Test run", "模拟导航"))
                }

                AboutSection(version: AppInfo.version)
            }
            .navigationTitle(L("Cài đặt", "Settings", "设置"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Xong", "Done", "完成")) { dismiss() }
                        .accessibilityIdentifier("settingsDone")
                }
            }
        }
        .tint(Theme.accent)
    }

    private var languageBinding: Binding<AppLanguage> {
        Binding(get: { Localizer.shared.choice }, set: { Localizer.shared.set($0) })
    }
}
