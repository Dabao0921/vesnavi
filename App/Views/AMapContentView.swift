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
        .alert(L("Có lỗi", "Error"), isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    private var consent: some View {
        NavigationStack {
            Form {
                Section {
                    Text(L("Bật bản đồ và dẫn đường AMap", "Enable Amap maps and navigation")).font(.headline)
                    Text(L("AMap cung cấp bản đồ, tìm địa điểm, tuyến đường và hướng dẫn trực tiếp. Dữ liệu vị trí, thiết bị và mạng cần thiết sẽ được xử lý theo chính sách của AMap khi bạn sử dụng dịch vụ.",
                           "Amap provides maps, place search, routes and live guidance. When you use the service, necessary location, device and network data is processed under Amap's privacy policy."))
                    Link(L("Chính sách quyền riêng tư AMap", "Amap privacy policy"), destination: URL(string: "https://lbs.amap.com/pages/privacy/")!)
                    Text(L("Chỉ vận hành app khi đã dừng xe an toàn. Tuyến Ô tô tránh cao tốc và phí không kiểm tra đầy đủ lệnh cấm xe máy.",
                           "Operate the app while safely stopped. Driving routes avoiding highways and tolls do not fully check motorcycle restrictions."))
                }
                Section {
                    LabeledContent("Bundle ID") { Text(model.amap.bundleIdentifier).textSelection(.enabled).font(.footnote) }
                    if !model.amap.hasConfiguredKey {
                        SecureField("Amap iOS SDK Key", text: $apiKey).textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        Label(L("Đã cấu hình Key", "Key configured"), systemImage: "key")
                    }
                    if let error = model.amap.errorMessage { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                    Button(L("Đồng ý và bật AMap", "Agree and enable Amap")) {
                        model.amap.acceptPrivacyAndEnable(key: apiKey)
                        apiKey = ""
                    }
                    Button(L("Dùng Apple Maps", "Use Apple Maps")) { model.usesAMap = false }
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
                    Label(L("Tìm điểm đến bằng AMap", "Search Amap destinations"), systemImage: "magnifyingglass")
                        .font(.headline).frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
            case .routing:
                HStack {
                    ProgressView()
                    Text(L("AMap đang tìm đường…", "Amap is finding a route…"))
                    Spacer()
                    Button(L("Huỷ", "Cancel")) { model.stopNavigation() }
                }.card()
            case .preview:
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(model.amap.destination?.name ?? L("Điểm đến", "Destination")).font(.title2.bold()).lineLimit(2)
                        Spacer()
                        Button { model.stopNavigation() } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                            .accessibilityLabel(L("Huỷ tuyến", "Cancel route"))
                    }
                    Text("\(DurationFormatter.text(Double(model.amap.duration))) · \(DistanceFormatter.text(Double(model.amap.distance), language: appLanguage))")
                        .foregroundStyle(.secondary)
                    Text(L("AMap · Ô tô, tránh cao tốc và phí", "Amap · Driving, avoiding highways and tolls")).font(.caption).foregroundStyle(.secondary)
                    Button { model.startAMapNavigation() } label: {
                        Text(L("Bắt đầu dẫn đường", "Start navigation")).font(.headline).frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).controlSize(.large)
                }.card()
            case .navigating:
                HStack {
                    if let state = model.navState {
                        Text("\(DurationFormatter.text(state.remainingDuration)) · \(DistanceFormatter.text(state.remainingDistance, language: appLanguage))")
                            .font(.headline)
                    } else { Text(L("Đang chờ hướng dẫn AMap…", "Waiting for Amap guidance…")) }
                    Spacer()
                    Button { model.amap.recenter() } label: { Image(systemName: "location.fill").frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel(L("Về vị trí hiện tại", "Recenter map"))
                    Button(role: .destructive) { model.stopNavigation() } label: { Image(systemName: "xmark.circle.fill").font(.largeTitle).frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel(L("Dừng dẫn đường", "Stop navigation"))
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
                        TextField(L("Địa điểm hoặc địa chỉ", "Place or address"), text: $query)
                            .submitLabel(.search).onSubmit { search() }
                        Button(L("Tìm", "Search")) { search() }.disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loading)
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
            .navigationTitle(L("Tìm bằng AMap", "Search Amap"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("Xong", "Done")) { dismiss() } } }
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
                if found.isEmpty { error = L("Không tìm thấy địa điểm.", "No places found.") }
            } catch {
                guard revision == token else { return }
                loading = false; self.error = error.localizedDescription
            }
        }
    }
}
