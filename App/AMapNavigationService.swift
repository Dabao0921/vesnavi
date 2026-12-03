import Foundation
import CoreLocation
import Observation
import UIKit
import NavCore

@MainActor
@Observable
final class AMapNavigationService {
    private(set) var isReady = false
    private(set) var isNavigating = false
    private(set) var distance = 0
    private(set) var duration = 0
    private(set) var destination: VNAMapPlace?
    private(set) var plannedOrigin: CLLocation?
    private(set) var errorMessage: String?
    var voiceEnabled = UserDefaults.standard.object(forKey: "amapVoiceEnabled") as? Bool ?? true {
        didSet { bridge?.voiceEnabled = voiceEnabled; UserDefaults.standard.set(voiceEnabled, forKey: "amapVoiceEnabled") }
    }
    @ObservationIgnored private var bridge: VNAMapBridge?
    @ObservationIgnored private var planRevision = UUID()
    @ObservationIgnored var onGuidance: ((NavigationState) -> Void)?
    @ObservationIgnored var onLog: ((String) -> Void)?
    @ObservationIgnored var onArrival: (() -> Void)?

    var hasConsent: Bool { UserDefaults.standard.bool(forKey: "amapPrivacyAcceptedV1") }
    var bundleIdentifier: String { Bundle.main.bundleIdentifier ?? "unknown" }
    var nativeMapView: UIView? { bridge?.mapView }
    var hasConfiguredKey: Bool { !apiKey.isEmpty }

    private var privateConfiguration: [String: String] {
        guard let url = Bundle.main.url(forResource: "AMapPrivate", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let value = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] else { return [:] }
        return value
    }
    private var apiKey: String {
        UserDefaults.standard.string(forKey: "amapUserKey") ?? privateConfiguration["APIKey"] ?? ""
    }

    func acceptPrivacyAndEnable(key: String = "") {
        if !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            UserDefaults.standard.set(key.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "amapUserKey")
        }
        UserDefaults.standard.set(true, forKey: "amapPrivacyAcceptedV1")
        enable()
    }

    func enable() {
        guard hasConsent, !isReady else { return }
        errorMessage = nil
        guard apiKey.count == 32, apiKey.allSatisfy(\.isHexDigit) else {
            errorMessage = L("Cần AMap iOS SDK Key hợp lệ.", "A valid Amap iOS SDK Key is required.", "请输入有效的高德 iOS SDK Key。")
            return
        }
        if UserDefaults.standard.string(forKey: "amapUserKey") == nil,
           let expected = privateConfiguration["ExpectedBundleIdentifier"], !expected.isEmpty,
           expected.caseInsensitiveCompare(bundleIdentifier) != .orderedSame {
            errorMessage = L("Bundle ID sau ký không khớp Key: \(bundleIdentifier)",
                             "The installed Bundle ID does not match this Key: \(bundleIdentifier)", "当前安装的 App 标识与 Key 不匹配：\(bundleIdentifier)")
            return
        }
        guard let native = VNAMapBridge(apiKey: apiKey) else {
            errorMessage = L("Không khởi tạo được SDK AMap.", "Could not initialize the Amap SDK.", "高德 SDK 初始化失败。")
            return
        }
        bridge = native
        native.voiceEnabled = voiceEnabled
        native.onLog = { [weak self] text in MainActor.assumeIsolated { self?.onLog?(text) } }
        native.onGuidance = { [weak self] icon, current, next, meters, remaining, seconds, arrived in
            MainActor.assumeIsolated {
                guard let self, self.isNavigating else { return }
                if let state = AMapGuidance.state(icon: icon, currentRoad: current, nextRoad: next,
                    distance: meters, remaining: remaining, seconds: seconds, arrived: arrived, language: appLanguage) {
                    self.onGuidance?(state)
                } else {
                    self.onLog?("AMap unsupported guidance icon=\(icon); no invented turn sent")
                }
            }
        }
        native.onArrival = { [weak self] in MainActor.assumeIsolated { self?.onArrival?() } }
        isReady = true
        onLog?("AMap SDK initialized; map/search/navigation native; authorization checked by SDK requests; Key omitted")
    }

    func search(_ query: String, near location: CLLocation?) async throws -> [VNAMapPlace] {
        guard let bridge else { throw unavailableError }
        return try await withCheckedThrowingContinuation { continuation in
            bridge.search(query, nearGPS: location?.coordinate ?? kCLLocationCoordinate2DInvalid) { places, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: places ?? []) }
            }
        }
    }

    func plan(to place: VNAMapPlace, from location: CLLocation) async throws {
        guard let bridge else { throw unavailableError }
        let revision = UUID()
        planRevision = revision
        destination = place
        let result: (Int, Int) = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                bridge.plan(to: place, fromGPS: location) { distance, seconds, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: (distance, seconds)) }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if self?.planRevision == revision { self?.stop() }
            }
        }
        try Task.checkCancellation()
        guard planRevision == revision else { throw CancellationError() }
        distance = result.0; duration = result.1; plannedOrigin = location
    }

    func start() -> Bool {
        guard bridge?.startNavigation() == true else { return false }
        isNavigating = true
        return true
    }
    func stop() {
        planRevision = UUID(); isNavigating = false
        bridge?.stop(); distance = 0; duration = 0; destination = nil; plannedOrigin = nil
    }
    func deactivate() { stop(); bridge = nil; isReady = false }
    func recenter() { bridge?.recenter() }
    func clearError() { errorMessage = nil }
    private var unavailableError: NSError {
        NSError(domain: "VesNavi.AMap", code: -1, userInfo: [NSLocalizedDescriptionKey:
            L("AMap chưa sẵn sàng. Kiểm tra Key và quyền riêng tư.", "Amap is not ready. Check the Key and privacy consent.", "高德尚未就绪，请检查 Key 和隐私授权。")])
    }
}
