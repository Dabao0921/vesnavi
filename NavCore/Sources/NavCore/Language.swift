import Foundation

/// Language of every text the app generates itself: instructions, distances, TFT lines.
public enum Language: String, Codable, CaseIterable, Sendable {
    case vi, en, zhHans = "zh-Hans"

    /// Existing two-language clients continue to use English for additional locales.
    public func pick(_ vi: String, _ en: String) -> String { self == .vi ? vi : en }

    /// Picks the localized variant.
    public func pick(_ vi: String, _ en: String, _ zh: String) -> String {
        switch self {
        case .vi: return vi
        case .en: return en
        case .zhHans: return zh
        }
    }
}
