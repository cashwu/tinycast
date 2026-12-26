import Foundation
import Testing

@testable import Tinycast

extension SettingsSuite {
    @MainActor
    @Suite("Without the settings file")
    struct SettingsWithoutSettingsFileTests {
        /// This fork syncs through a folder, so search never lands on the two sections it hides.
        @Test(arguments: [
            "Settings File", "Sync settings file", "settings.json", "dotfiles", "Not Included", "excluded",
            "api keys"
        ])
        func searchNeverOffersTheHiddenBackupSections(_ query: String) {
            let anchors = SettingsSearchCatalog.results(for: query).map(\.anchor)
            #expect(!anchors.contains(.backupSettingsFile))
            #expect(!anchors.contains(.backupNotIncluded))
        }

        /// Whoever still mirrors settings needs the switch once more, to turn it off.
        @Test func onlyARunningMirrorShowsItsSection() throws {
            let preferences = try ScratchDefaults("without-settings-file")
            let settings = AppSettings(defaults: preferences.defaults, domain: preferences.name)
            #expect(!BackupSettingsView.offersSettingsFile(settings))
            settings.settingsFileEnabled = true
            #expect(BackupSettingsView.offersSettingsFile(settings))
            settings.settingsFileEnabled = false
            #expect(!BackupSettingsView.offersSettingsFile(settings))
        }
    }
}
