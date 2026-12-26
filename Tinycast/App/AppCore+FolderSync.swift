import Foundation
import SystemConfiguration

extension AppCore {
    func makeFolderSyncCoordinator() -> FolderSyncCoordinator {
        FolderSyncCoordinator(
            settings: settings, hotKeys: hotKeys, makeSources: { [unowned self] in makeFolderSyncSources() },
            openStore: { await FolderSyncStateStore.open() },
            deviceName: SCDynamicStoreCopyComputerName(nil, nil) as String?
                ?? ProcessInfo.processInfo.hostName,
            showMessage: { [unowned self] in showMessage($0, tone: .neutral) })
    }

    private func makeFolderSyncSources() -> FolderSyncCoordinator.Sources {
        // Until preferences sync too, only what belongs to quicklinks and quick actions does.
        let owners = FolderSyncOwners(
            quicklinks: quicklinks, quickActions: customQuickActions, settingsItems: nil)
        let lists = LauncherListSyncSource(
            favorites: favorites, fallbacks: fallbacks,
            entryKeys: { [unowned self] in
                SyncEntryKey(
                    snippetFolder: snippetsStore.snippetsDirectory,
                    homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
            })
        let shortcuts = HotKeySyncSource(hotKeys: hotKeys, owners: owners)
        let sources: [any FolderSyncSource] = [
            RecordFolderSyncSource.quicklinks(quicklinks, aliases: aliases, hotKeys: hotKeys),
            RecordFolderSyncSource.chatPresets(
                chatPresets, isActive: { [unowned self] in settings.aiEnabled }),
            RecordFolderSyncSource.quickActions(customQuickActions, aliases: aliases, hotKeys: hotKeys),
            ListFolderSyncSource.favorites(lists), ListFolderSyncSource.fallbacks(lists),
            AliasSyncSource(aliases: aliases, owners: owners), shortcuts
        ]
        return (sources, shortcuts)
    }
}
