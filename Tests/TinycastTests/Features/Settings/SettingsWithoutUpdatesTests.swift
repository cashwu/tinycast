import Testing

@testable import Tinycast

extension SettingsSuite {
    @MainActor
    @Suite("Without updates")
    struct SettingsWithoutUpdatesTests {
        /// This fork never updates itself, so the rows these results would land on are hidden.
        @Test(arguments: ["Check for Updates", "Automatically check for updates", "upgrade", "release"])
        func searchNeverOffersTheHiddenUpdateRows(_ query: String) {
            let titles = SettingsSearchCatalog.results(for: query).map(\.title)
            #expect(!titles.contains(String(localized: "Check for Updates")))
            #expect(!titles.contains(String(localized: "Automatically check for updates")))
        }

        @Test func searchingVersionStillFindsAbout() {
            let titles = SettingsSearchCatalog.results(for: "version").map(\.title)
            #expect(titles.contains(SettingsTab.about.title))
        }
    }
}
