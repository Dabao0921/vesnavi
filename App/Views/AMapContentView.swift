import SwiftUI
import NavCore

struct AMapContentView: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: ContentView.Sheet?
    @State private var apiKey = ""

    var body: some View {
        Group {
            if model.amap.isReady {
                AMapNativeView(service: model.amap)
                    .safeAreaInset(edge: .top) { TopBar(sheet: $sheet).padding(.horizontal) }
                    .safeAreaInset(edge: .bottom) { controls.padding(.horizontal).padding(.bottom, 8) }
            } else {
                consent
            }
        }
        .tint(Theme.accent)
        .environment(\.locale, appLocale)
        .onAppear { if model.amap.hasConsent { model.amap.enable() } }
        .sheet(item: $sheet) { item in
            switch item {
            case .search: AMapSearchView()
            case .scooter: ScooterView()
            case .settings: SettingsView()
            }
        }
        .alert(L("Có lỗi", "Error", "错误"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button(L("OK", "OK", "确定"), role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    private var consent: some View {
        NavigationStack {
            Form {
                Section {
                    Text(L("Bật bản đồ và dẫn đường AMap", "Enable Amap maps and navigation", "启用高德地图与导航")).font(.headline)
                    Text(L("AMap cung cấp bản đồ, tìm địa điểm, tuyến đường và hướng dẫn trực tiếp. Dữ liệu vị trí, thiết bị và mạng cần thiết sẽ được xử lý theo chính sách của AMap khi bạn sử dụng dịch vụ.",
                           "Amap provides maps, place search, routes and live guidance. When you use the service, necessary location, device and network data is processed under Amap's privacy policy.", "高德提供地图、地点搜索、路线规划和实时导航。使用服务时，高德会按照其隐私政策处理所需的位置、设备和网络信息。"))
                    Link(L("Chính sách quyền riêng tư AMap", "Amap privacy policy", "高德隐私政策"), destination: URL(string: "https://lbs.amap.com/pages/privacy/")!)
                    Text(L("Chỉ vận hành app khi đã dừng xe an toàn. Tuyến Ô tô tránh cao tốc và phí không kiểm tra đầy đủ lệnh cấm xe máy.",
                           "Operate the app while safely stopped. Driving routes avoiding highways and tolls do not fully check motorcycle restrictions.", "请停车后操作。避开高速和收费道路的驾车路线可能经过摩托车限行路段。"))
                }
                Section {
                    LabeledContent(L("Bundle ID", "Bundle ID", "应用标识")) { Text(model.amap.bundleIdentifier).textSelection(.enabled).font(.footnote) }
                    if !model.amap.hasConfiguredKey {
                        SecureField("Amap iOS SDK Key", text: $apiKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        Label(L("Đã cấu hình Key", "Key configured", "已配置 Key"), systemImage: "key")
                    }
                    if let error = model.amap.errorMessage { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                    Button(L("Đồng ý và bật AMap", "Agree and enable Amap", "同意并启用高德")) {
                        model.amap.acceptPrivacyAndEnable(key: apiKey)
                        apiKey = ""
                    }
                    Button(L("Dùng Apple Maps", "Use Apple Maps", "使用苹果地图")) { model.usesAMap = false }
                }
            }
            .navigationTitle("Amap / 高德导航")
        }
    }

    private var controls: some View {
        VStack(spacing: 12) {
            switch model.phase {
            case .idle:
                Button { sheet = .search } label: {
                    Label(L("Tìm điểm đến bằng AMap", "Search Amap destinations", "在高德搜索目的地"), systemImage: "magnifyingglass")
                        .font(.headline).frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
            case .routing:
                HStack {
                    ProgressView()
                    Text(L("AMap đang tìm đường…", "Amap is finding a route…", "高德正在规划路线…"))
                    Spacer()
                    Button(L("Huỷ", "Cancel", "取消")) { model.stopNavigation() }
                }.card()
            case .preview:
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(model.amap.destination?.name ?? L("Điểm đến", "Destination", "目的地")).font(.title2.bold()).lineLimit(2)
                        Spacer()
                        Button { model.stopNavigation() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                            .accessibilityLabel(L("Huỷ tuyến", "Cancel route", "取消路线"))
                    }
                    Text("\(DurationFormatter.text(Double(model.amap.duration))) · \(DistanceFormatter.text(Double(model.amap.distance), language: appLanguage))")
                        .foregroundStyle(.secondary)
                    Text(L("AMap · Ô tô, tránh cao tốc và phí", "Amap · Driving, avoiding highways and tolls", "高德驾车 · 避开高速和收费道路")).font(.caption).foregroundStyle(.secondary)
                    Button { model.startAMapNavigation() } label: {
                        Text(L("Bắt đầu dẫn đường", "Start navigation", "开始导航")).font(.headline).frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                }.card()
            case .navigating:
                HStack {
                    if let state = model.navState {
                        Text("\(DurationFormatter.text(state.remainingDuration)) · \(DistanceFormatter.text(state.remainingDistance, language: appLanguage))")
                            .font(.headline)
                    } else { Text(L("Đang chờ hướng dẫn AMap…", "Waiting for Amap guidance…", "正在等待高德导航提示…")) }
                    Spacer()
                    Button { model.amap.recenter() } label: { Image(systemName: "location.fill").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel(L("Về vị trí hiện tại", "Recenter map", "回到当前位置"))
                    Button(role: .destructive) { model.stopNavigation() } label: { Image(systemName: "xmark.circle.fill").font(.largeTitle).frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel(L("Dừng dẫn đường", "Stop navigation", "结束导航"))
                }.card()
            }
        }
    }
}

private struct AMapNativeView: UIViewRepresentable {
    let service: AMapNavigationService
    func makeUIView(context: Context) -> UIView { service.nativeMapView ?? UIView() }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

private struct AMapSearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [VNAMapPlace] = []
    @State private var loading = false
    @State private var error: String?
    @State private var revision = UUID()
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField(L("Địa điểm hoặc địa chỉ", "Place or address", "地点或地址"), text: $query)
                            .submitLabel(.search).onSubmit { search() }
                        Button(L("Tìm", "Search", "搜索")) { search() }.disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loading)
                    }
                }
                if loading { ProgressView() }
                if let error { Text(error).foregroundStyle(.red) }
                ForEach(Array(results.enumerated()), id: \.offset) { _, place in
                    Button {
                        dismiss()
                        Task { await model.planAMap(to: place) }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(place.name).foregroundStyle(.primary)
                            Text(place.address).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(L("Tìm bằng AMap", "Search Amap", "高德搜索"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Xong", "Done", "完成")) { dismiss() } } }
            .onDisappear { revision = UUID() }
        }
    }
    private func search() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let token = UUID(); revision = token; loading = true; error = nil
        Task {
            do {
                let found = try await model.amap.search(text, near: model.location.lastLocation)
                guard revision == token else { return }
                results = found; loading = false
                if found.isEmpty { error = L("Không tìm thấy địa điểm.", "No places found.", "未找到地点") }
            } catch {
                guard revision == token else { return }
                loading = false; self.error = error.localizedDescription
            }
        }
    }
}
