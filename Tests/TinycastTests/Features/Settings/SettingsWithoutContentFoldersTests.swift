import Testing

@testable import Tinycast

extension SettingsSuite {
    /// This fork keeps notes and snippets in the synced folder, so search offers no place to choose one.
    @MainActor
    @Suite("Without content folders to choose")
    struct SettingsWithoutContentFoldersTests {
        @Test("E111: search finds no choice of a folder", arguments: ["Notes Folder", "dotfiles", "location"])
        func searchOffersNoFolderToChoose(_ query: String) {
            let anchors = SettingsSearchCatalog.results(for: query).map(\.anchor)
            #expect(!anchors.contains(.notesOptions))
            #expect(!anchors.contains(.snippetsLibrary))
        }

        @Test("E111: the snippets folder can still be found and opened")
        func searchFindsTheSnippetsFolder() {
            let anchors = SettingsSearchCatalog.results(for: "Snippets Folder").map(\.anchor)
            #expect(anchors.contains(.snippetsLibrary))
        }
    }
}
