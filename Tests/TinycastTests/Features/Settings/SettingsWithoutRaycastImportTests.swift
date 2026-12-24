import Foundation
import Testing

@testable import Tinycast

extension SettingsSuite {
    @MainActor
    @Suite("Without Raycast import")
    struct SettingsWithoutRaycastImportTests {
        /// This fork hides the Backup pane's Raycast section, so no result may land on it.
        @Test(arguments: ["Raycast Export", "Import from Raycast", "raycast", "rayconfig"])
        func searchNeverOffersTheHiddenRaycastSection(_ query: String) {
            let results = SettingsSearchCatalog.results(for: query)
            #expect(!results.contains { $0.anchor == .backupImportFromRaycast })
            #expect(!results.contains { $0.tab == .backup && $0.anchor == nil })
        }

        /// The command only opens the hidden section, so its row and shortcut go with it.
        @Test func theLauncherNeverOffersTheImportCommand() throws {
            let scratch = try ScratchDirectory("without-raycast-import")
            let preferences = try ScratchDefaults("without-raycast-import")
            let index = AppIndex(
                ranking: LauncherRankingStore(fileURL: scratch.url.appending(path: "ranking.json")),
                aliases: AliasStore(defaults: preferences.defaults))
            #expect(!index.isCommandEnabled(.importFromRaycast))
            #expect(index.isCommandEnabled(.importSettings))
        }

        @Test func searchingRestoreStillFindsBackup() {
            #expect(SettingsSearchCatalog.results(for: "restore").contains { $0.tab == .backup })
        }
    }
}
