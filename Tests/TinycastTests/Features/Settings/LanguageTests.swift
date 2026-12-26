import Foundation
import Testing

@testable import Tinycast

extension SettingsSuite {
    @Suite("Language")
    struct LanguageTests {
        struct Reading: CustomTestStringConvertible, Sendable {
            let testDescription: String
            let stored: [String]?
            var system: [String] = []
            let language: AppLanguage
        }

        struct ContextualLabel: CustomTestStringConvertible, Sendable {
            let key: String
            let source: String
            var overrides: [String: String] = [:]

            var testDescription: String { key }
        }

        static let readings = [
            Reading(testDescription: "nothing stored", stored: nil, language: .english),
            Reading(testDescription: "an empty list", stored: [], language: .english),
            Reading(
                testDescription: "a fresh installation", stored: nil, system: ["zh-Hant-TW"],
                language: .chineseTraditional),
            Reading(
                testDescription: "E3: an unsupported system language", stored: nil,
                system: ["it-IT", "zh-Hant-TW"], language: .english),
            Reading(
                testDescription: "a stored choice over the system", stored: ["zh-Hant"], system: ["en-US"],
                language: .chineseTraditional),
            Reading(
                testDescription: "an empty stored choice", stored: [], system: ["zh-Hant-TW"],
                language: .english),
            Reading(testDescription: "an unshipped language", stored: ["it"], language: .english)
        ]

        /// Every tag System Settings may write for Traditional Chinese.
        static let traditionalChineseTags = ["zh-Hant", "zh-Hant-TW", "zh-Hant-HK", "zh-TW", "zh-HK"]

        /// Upstream ships these; a choice saved by an earlier build may still hold one.
        static let removedLanguages = [
            "de", "es", "fr", "ja", "ko", "pt", "ru", "zh-Hans", "de-DE", "pt-BR", "zh-Hans-CN", "zh-CN"
        ]

        static let windows: [AppLanguage: (one: String, two: String)] = [
            .english: ("1 window", "2 windows"),
            .chineseTraditional: ("1 個視窗", "2 個視窗")
        ]

        static let rootSearchTerms: [(key: String, chinese: String)] = [
            ("Pop to Root Search", "返回主搜尋"),
            ("Pop to root", "返回主搜尋"),
            ("Close window and pop to root", "關閉視窗並返回主搜尋"),
            ("Hidden from root search", "已從主搜尋中隱藏"),
            ("Hide from Root Search", "從主搜尋中隱藏"),
            ("Show in root search", "在主搜尋中顯示")
        ]

        /// No view shows a bare "Installed" or "On", so the word these labels share is spelled out.
        private static let installed = ["zh-Hant": "已安裝"]
        private static let on = ["zh-Hant": "開啟"]

        static let contextualLabels = [
            ContextualLabel(key: "applications-empty", source: "Nothing here yet."),
            ContextualLabel(key: "system-settings-empty", source: "Nothing here yet."),
            ContextualLabel(key: "system-actions-empty", source: "Nothing here yet."),
            ContextualLabel(key: "commands-empty", source: "Nothing here yet."),
            ContextualLabel(key: "apple-shortcuts-empty", source: "Nothing here yet."),
            ContextualLabel(key: "snippets-use-default-folder", source: "Use Default"),
            ContextualLabel(key: "notes-use-default-folder", source: "Use Default"),
            ContextualLabel(key: "dictation-model-installed", source: "Installed", overrides: installed),
            ContextualLabel(key: "dictation-language-auto", source: "Auto"),
            ContextualLabel(key: "ai-installed-tools", source: "Installed", overrides: installed),
            ContextualLabel(key: "window-position-center", source: "Center"),
            ContextualLabel(key: "ai-pinned-conversations", source: "Pinned"),
            ContextualLabel(key: "ai-system-prompt-on", source: "On", overrides: on),
            ContextualLabel(key: "ai-system-prompt-off", source: "Off"),
            ContextualLabel(key: "ai-web-search-on", source: "On", overrides: on),
            ContextualLabel(key: "ai-web-search-off", source: "Off"),
            ContextualLabel(key: "reasoning-effort-low", source: "Low"),
            ContextualLabel(key: "reasoning-effort-medium", source: "Medium"),
            ContextualLabel(key: "reasoning-effort-high", source: "High"),
            ContextualLabel(key: "emoji-skin-tone-light", source: "Light"),
            ContextualLabel(
                key: "emoji-skin-tone-medium", source: "Medium", overrides: ["zh-Hant": "中等"]),
            ContextualLabel(key: "emoji-skin-tone-dark", source: "Dark")
        ]

        // MARK: Reading a stored list

        @Test(arguments: readings)
        func aStoredListReadsBackAsItsChoice(_ reading: Reading) {
            #expect(
                AppLanguage(storedPreferences: reading.stored, systemPreferences: reading.system)
                    == reading.language)
        }

        /// E1
        @Test func onlyEnglishAndTraditionalChineseAreOffered() {
            #expect(AppLanguage.allCases.map(\.rawValue) == ["en", "zh-Hant"])
            #expect(AppLanguage.allCases.map(\.title) == ["English", "繁體中文"])
        }

        /// E2
        @Test(arguments: traditionalChineseTags)
        func everyTraditionalChineseTagReadsAsTraditionalChinese(_ tag: String) {
            #expect(AppLanguage(storedPreferences: nil, systemPreferences: [tag]) == .chineseTraditional)
            #expect(AppLanguage(storedPreferences: [tag]) == .chineseTraditional)
        }

        /// E4, E5. The stored choice still wins over a Traditional Chinese Mac, and reads as English.
        @Test(arguments: removedLanguages)
        func aRemovedLanguageFallsBackToEnglish(_ tag: String) {
            #expect(AppLanguage(rawValue: tag) == nil)
            #expect(AppLanguage(storedPreferences: nil, systemPreferences: [tag]) == .english)
            #expect(AppLanguage(storedPreferences: [tag], systemPreferences: ["zh-Hant-TW"]) == .english)
        }

        /// E4, E5
        @MainActor
        @Test(arguments: ["de", "zh-Hans"])
        func aSavedRemovedLanguageOpensInEnglishAndCanBeChanged(_ tag: String) throws {
            let scratch = try ScratchDefaults()
            scratch.defaults.set([tag], forKey: AppSettingsKey.language.rawValue)
            let settings = AppSettings(defaults: scratch.defaults, domain: scratch.name)
            #expect(settings.language == .english)
            settings.language = .chineseTraditional
            #expect(
                AppSettings(defaults: scratch.defaults, domain: scratch.name).language
                    == .chineseTraditional)
        }

        /// E6
        @Test(arguments: [
            ("en" as SettingsFileJSON, AppLanguage.english), ("zh-Hant", .chineseTraditional),
            ("de", nil), ("zh-Hans", nil), ("zh-TW", nil)
        ])
        func theSettingsFileAcceptsOnlyShippedLanguages(_ json: SettingsFileJSON, _ expected: AppLanguage?) {
            #expect(AppLanguage(settingsJSON: json) == expected)
        }

        @Test(arguments: AppLanguage.allCases)
        func aFreshInstallationSupportsEachLanguage(_ language: AppLanguage) {
            #expect(AppLanguage(storedPreferences: nil, systemPreferences: [language.rawValue]) == language)
        }

        @Test(arguments: AppLanguage.allCases)
        func eachLanguageRoundTrips(_ language: AppLanguage) {
            #expect(AppLanguage(storedPreferences: [language.rawValue]) == language)
        }

        @Test(arguments: AppLanguage.allCases)
        func eachChoiceLaunchesIntoItsOwnLocalization(_ language: AppLanguage) {
            let shipped = ["en", "zh-Hant"]
            #expect(
                Bundle.preferredLocalizations(from: shipped, forPreferences: [language.rawValue]).first
                    == language.rawValue)
        }

        @Test func everyLanguageNamesItselfDistinctly() {
            #expect(Set(AppLanguage.allCases.map(\.title)).count == AppLanguage.allCases.count)
        }

        @Test func anUnknownRawValueIsRejected() {
            #expect(AppLanguage(rawValue: "klingon") == nil)
        }

        // MARK: The shipped catalogs

        @Test(arguments: AppLanguage.allCases)
        func pluralFormsAreSelectedAtRuntime(_ language: AppLanguage) throws {
            let (one, two) = try #require(Self.windows[language], "every language has plural forms to check")
            let bundle = try Self.strings(for: language)
            let locale = Locale(identifier: language.rawValue)
            let (single, pair) = (1, 2)
            #expect(String(localized: "\(single) windows", bundle: bundle, locale: locale) == one)
            #expect(String(localized: "\(pair) windows", bundle: bundle, locale: locale) == two)
        }

        @Test(arguments: AppLanguage.allCases)
        func mixedStringAndCountArgumentsSurviveTranslation(_ language: AppLanguage) throws {
            let bundle = try Self.strings(for: language)
            let layout = "Desk"
            let count = 2
            let text = String(
                localized: "Preview of \(layout), \(count) windows", bundle: bundle,
                locale: Locale(identifier: language.rawValue))
            #expect(text.contains(layout))
            #expect(text.contains("2"))
            #expect(!text.contains("%@"))
        }

        @Test(arguments: AppLanguage.allCases)
        func theCameraPrivacyPromptLoads(_ language: AppLanguage) throws {
            let prompt = try Self.strings(for: language)
                .localizedString(forKey: "NSCameraUsageDescription", value: nil, table: "InfoPlist")
            #expect(prompt.contains("Tinycast"))
        }

        @Test(arguments: AppLanguage.allCases, rootSearchTerms)
        func rootSearchTerminologyIsPreserved(
            _ language: AppLanguage, _ term: (key: String, chinese: String)
        ) throws {
            let label = try Self.strings(for: language).localizedString(
                forKey: term.key, value: nil, table: nil)
            #expect(label == (language == .chineseTraditional ? term.chinese : term.key))
        }

        @Test(arguments: AppLanguage.allCases, contextualLabels)
        func aContextualKeyResolvesInItsContext(_ language: AppLanguage, _ label: ContextualLabel) throws {
            let bundle = try Self.strings(for: language)
            let expected =
                label.overrides[language.rawValue]
                ?? bundle.localizedString(forKey: label.source, value: nil, table: nil)
            #expect(bundle.localizedString(forKey: label.key, value: nil, table: nil) == expected)
        }

        @Test(arguments: [
            (AppLanguage.english, "1 window · 2 displays", "2 windows · 1 display"),
            (.chineseTraditional, "1 個視窗 · 2 個顯示器", "2 個視窗 · 1 個顯示器")
        ])
        func pluralSubstitutionsSelectEachArgumentIndependently(
            _ language: AppLanguage, _ secondPlural: String, _ secondSingular: String
        ) throws {
            let bundle = try Self.strings(for: language)
            let locale = Locale(identifier: language.rawValue)
            let (single, pair) = (1, 2)
            #expect(
                String(localized: "\(single) windows · \(pair) displays", bundle: bundle, locale: locale)
                    == secondPlural)
            #expect(
                String(localized: "\(pair) windows · \(single) displays", bundle: bundle, locale: locale)
                    == secondSingular)
        }

        /// Names macOS prints itself, so instructions match what System Settings shows.
        @Test(arguments: [
            ("Full Disk Access", "完全取用磁碟"), ("Accessibility", "輔助使用"),
            ("System Settings", "系統設定")
        ])
        func systemNamesMatchTraditionalChineseMacOS(_ key: String, _ expected: String) throws {
            let bundle = try Self.strings(for: .chineseTraditional)
            #expect(bundle.localizedString(forKey: key, value: nil, table: nil) == expected)
        }

        private static func strings(for language: AppLanguage) throws -> Bundle {
            let table = try #require(
                Bundle.tinycast.url(forResource: language.rawValue, withExtension: "lproj"))
            return try #require(Bundle(url: table))
        }
    }
}
