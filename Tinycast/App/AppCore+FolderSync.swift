import AppKit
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

    /// The folder carries what settings.json mirrors, and two ways of syncing it would undo each other.
    /// At launch this runs before the first scan, which starts the mirror, and before Settings can open:
    /// with syncing stopped by then, the file would still be applied.
    func retireSettingsFileForFolderSync() {
        guard folderSyncCoordinator.hasChosenFolder else { return }
        if settings.settingsFileEnabled { stopSettingsFile() }
        settingsBindings.launcher.discardWaiting()
    }

    private func makeFolderSyncSources() -> FolderSyncCoordinator.Sources {
        let owners = FolderSyncOwners(
            quicklinks: quicklinks, quickActions: customQuickActions,
            settingsItems: .init(
                layouts: windowLayouts, rooms: rooms, sizes: customWindowSizes, appIndex: appIndex))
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
            SettingsFolderSyncSource(bindings: settingsBindings),
            AliasSyncSource(aliases: aliases, owners: owners),
            HiddenItemsSyncSource(visibility: visibility, owners: owners), shortcuts
        ]
        return (sources, shortcuts)
    }
}

extension FolderSyncOwners.SettingsItems {
    @MainActor
    init(layouts: WindowLayoutStore, rooms: RoomStore, sizes: CustomWindowSizeStore, appIndex: AppIndex) {
        self.init(
            layouts: layouts, rooms: rooms, sizes: sizes,
            // Every scanned entry: one whose launcher category is off is still on this Mac.
            installedEntries: { [appIndex] in appIndex.apps },
            locateApps: { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0) })
    }
}
