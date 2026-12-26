import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case chineseTraditional = "zh-Hant"

    var id: String { rawValue }

    /// Each language names itself, so someone who picked the wrong one can still find their own.
    var title: String {
        switch self {
        case .english: "English"
        case .chineseTraditional: "繁體中文"
        }
    }

    /// Reads a stored list, including a regional tag such as `zh-Hant-TW` that System Settings writes.
    init(storedPreferences: [String]?, systemPreferences: [String] = []) {
        let preferences = storedPreferences ?? Array(systemPreferences.prefix(1))
        guard !preferences.isEmpty else {
            self = .english
            return
        }
        let match = Bundle.preferredLocalizations(
            from: Self.allCases.map(\.rawValue), forPreferences: preferences)
        self = match.first.flatMap(Self.init(rawValue:)) ?? .english
    }
}
