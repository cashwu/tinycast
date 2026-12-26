import Foundation

extension AppCore {
    func makeContentFolderCoordinator() -> ContentFolderCoordinator {
        ContentFolderCoordinator(
            settings: settings, notes: notesStore, snippets: snippetsStore,
            records: SnippetRecordMove(
                hotKeys: hotKeys, aliases: aliases, favorites: favorites, visibility: visibility,
                ranking: launcherRanking),
            applicationSupport: AppPaths.applicationSupport(),
            trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
            showMessage: { [unowned self] in showMessage($0, tone: .danger) })
    }
}
