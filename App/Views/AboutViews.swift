import SwiftUI

/// OpenStreetMap's licence page (ODbL attribution for routes and speed limits).
let osmCopyrightURL = URL(string: "https://www.openstreetmap.org/copyright")

/// Shown once on first launch (and from Settings): ride safely, data is indicative, unofficial app.
struct SafetyNoticeView: View {
    let onAccept: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.accent)
                Text(L("Trước khi lên xe", "Before you ride", "骑行前须知"))
                    .font(.largeTitle.weight(.bold))
                point("hand.raised.fill",
                      L("Đặt điểm đến trước khi chạy. Không thao tác điện thoại khi đang lái — luôn chú ý đường và tuân thủ luật giao thông.",
                        "Set your destination before riding. Don't handle the phone while riding — watch the road and follow traffic law.", "请在出发前设置目的地。骑行时请留意路况、遵守交通规则，停车后再操作手机。"))
                point("signpost.right.fill",
                      L("Chỉ đường và giới hạn tốc độ chỉ để tham khảo, có thể sai hoặc thiếu. Biển báo thực tế luôn được ưu tiên.",
                        "Directions and speed limits are for reference only and can be wrong or missing. Road signs always take priority.", "导航和限速提示可能缺失或有误，请以现场交通标志为准。"))
                point("person.fill.questionmark",
                      L("VesNavi là dự án cá nhân, không liên kết với Piaggio / Vespa. Bạn tự chịu trách nhiệm khi sử dụng.",
                        "VesNavi is an unofficial hobby project, not affiliated with Piaggio / Vespa. Use it at your own risk.", "VesNavi 是独立开发的个人项目，与 Piaggio 或 Vespa 无隶属关系。请自行判断使用风险。"))
            }
            .padding(24)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: onAccept) {
                Text(L("Tôi đã hiểu", "I understand", "我知道了"))
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding(24)
        }
        .tint(Theme.accent)
        .interactiveDismissDisabled()
    }

    private func point(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
            Text(text).font(.body)
        }
    }
}

/// Settings → About: data attribution, the safety notice again, version.
struct AboutSection: View {
    let version: String
    @State private var showSafety = false
    @State private var showReport = false
    @State private var showSupport = false

    var body: some View {
        Section {
            if let osmCopyrightURL {
                Link(destination: osmCopyrightURL) {
                    Label("© OpenStreetMap contributors", systemImage: "map")
                }
            }
            Button { showSafety = true } label: {
                Label(L("Lưu ý an toàn", "Safety notice", "安全提示"), systemImage: "exclamationmark.shield")
            }
            .sheet(isPresented: $showSafety) {
                SafetyNoticeView { showSafety = false }
            }
            Button { showSupport = true } label: {
                Label(L("Ủng hộ tác giả", "Support the author", "支持作者"), systemImage: "cup.and.saucer")
            }
            .sheet(isPresented: $showSupport) { SupportView() }
            Button { showReport = true } label: {
                Label(L("Báo lỗi lên GitHub", "Report a bug on GitHub", "在 GitHub 上反馈问题"), systemImage: "ladybug")
            }
            .sheet(isPresented: $showReport) { BugReportView() }
            LabeledContent(L("Phiên bản", "Version", "版本"), value: version)
        } header: {
            Text(L("Thông tin", "About", "关于"))
        } footer: {
            Text(L("Tuyến đường (OSRM, GraphHopper) và giới hạn tốc độ (Overpass) dùng dữ liệu OpenStreetMap theo giấy phép ODbL. Bản đồ và tìm kiếm: Apple Maps. VesNavi là dự án cá nhân, không liên kết với Piaggio / Vespa.",
                   "Routes (OSRM, GraphHopper) and speed limits (Overpass) use OpenStreetMap data under the ODbL. Map and search: Apple Maps. VesNavi is an unofficial hobby project, not affiliated with Piaggio / Vespa.", "OSRM、GraphHopper 路线和 Overpass 限速使用按 ODbL 许可提供的 OpenStreetMap 数据。苹果地图提供地图和搜索。VesNavi 是独立项目，与 Piaggio 或 Vespa 无隶属关系。"))
        }
    }
}
