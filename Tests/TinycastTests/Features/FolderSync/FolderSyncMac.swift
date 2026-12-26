import Carbon.HIToolbox
import Foundation
import Testing

@testable import Tinycast

/// The folder a sync tool shares. An offline Mac works in a copy, which reaches the others later.
@MainActor
final class SharedFolder {
    static let bundleID = "com.example.tinycast"
    private let scratch: ScratchDirectory
    var url: URL { scratch.url.appending(path: "shared", directoryHint: .isDirectory) }
    var files: URL { url.appending(path: Self.bundleID, directoryHint: .isDirectory) }

    init() throws {
        scratch = try ScratchDirectory("folder-sync")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func file(of mac: FolderSyncMac) -> URL { files.appending(path: mac.fileName) }

    func document(of mac: FolderSyncMac) throws -> FolderSyncDocument {
        let reading = FolderSyncDocument.read(
            try Data(contentsOf: file(of: mac)), fileName: mac.fileName)
        guard case .document(let document) = reading else { throw CocoaError(.fileReadCorruptFile) }
        return document
    }

    /// The bytes and modification date of every file, to tell a rewrite from no write at all.
    func contents() throws -> [String: [AnyHashable]] {
        var contents: [String: [AnyHashable]] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: files.path) {
            let path = files.appending(path: name).path
            let modified = try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
            contents[name] = [try Data(contentsOf: URL(filePath: path)), try #require(modified)]
        }
        return contents
    }

    fileprivate func privateCopy(for name: String) -> URL {
        scratch.url.appending(path: "offline-\(name)", directoryHint: .isDirectory)
    }
}

/// One Mac: its own libraries, preferences and state, the shipped sources, and a clock.
@MainActor
final class FolderSyncMac {
    static let day = Date(timeIntervalSince1970: 1_798_070_400)

    let name: String
    var time = FolderSyncMac.day
    var isAIEnabled: Bool {
        get { settings.aiEnabled }
        set { settings.aiEnabled = newValue }
    }
    /// Whether what settings.json names syncs too; without it, this Mac is as an older version was.
    private(set) var syncsSettings: Bool
    /// Settings this Mac's version doesn't have yet.
    var unknownSettings: Set<SettingsFileKey> = []
    private(set) var waits: [Duration] = []
    /// Those that weren't cancelled.
    private(set) var endedWaits: [Duration] = []
    var onWait: () async throws -> Void = {}
    var beforeApply: () -> Void = {}
    /// Wraps a source, to act at a chosen moment of a sync.
    var wrap: (any FolderSyncSource) -> any FolderSyncSource = { $0 }
    /// Runs once a session has its sources, before it reads any.
    var onSources: () -> Void = {}

    let shared: SharedFolder
    private let scratch: ScratchDirectory
    private let preferences: ScratchDefaults
    private(set) var store: FolderSyncStateStore
    private(set) var quicklinks: QuicklinkStore
    private(set) var presets: ChatPresetStore
    private(set) var quickActions: CustomQuickActionStore
    private(set) var favorites: FavoritesStore
    private(set) var fallbacks: FallbackStore
    private(set) var aliases: AliasStore
    private(set) var hotKeys: HotKeyManager
    private(set) var visibility: VisibilityStore
    private(set) var layouts: WindowLayoutStore
    private(set) var rooms: RoomStore
    private(set) var sizes: CustomWindowSizeStore
    /// What the launcher lists, and where LaunchServices finds an app: real places that can be gone.
    let index = Index()
    var launchServices: [String: [URL]] = [:]
    private(set) var hotKeySource: HotKeySyncSource?
    private(set) var session: FolderSyncSession?
    private(set) var settings: AppSettings
    private(set) var coordinator: FolderSyncCoordinator?
    private(set) var sourceCount = 0
    /// How often a sync got as far as applying.
    private(set) var syncs = 0
    private(set) var messages: [String] = []
    /// The 15 minutes between refreshes, which a test ends when it wants to.
    private(set) var refresh = ControlledWaits()
    /// When set, the folder counts as settled once a test says so.
    var settling: ControlledWaits?
    let wakeCenter = NotificationCenter()

    var fileName: String { FolderSyncDocument.fileName(for: store.state.deviceID) }
    var stateFile: URL { stateDirectory.appending(path: "state.json") }
    var stateDirectory: URL { scratch.url.appending(path: "State", directoryHint: .isDirectory) }
    var quicklinkDatabase: URL { scratch.url.appending(path: "quicklinks.sqlite3") }
    /// What the user chose: a link, so going offline doesn't look like choosing another folder.
    var folder: URL { scratch.url.appending(path: "Synced", directoryHint: .notDirectory) }

    init(_ name: String, in shared: SharedFolder, syncsSettings: Bool = false) async throws {
        self.name = name
        self.syncsSettings = syncsSettings
        self.shared = shared
        scratch = try ScratchDirectory("folder-sync-\(name)")
        preferences = try ScratchDefaults("folder-sync-\(name)")
        let library = scratch.url
        store = await FolderSyncStateStore.open(
            directory: library.appending(path: "State", directoryHint: .isDirectory), hardwareID: name)
        quicklinks = QuicklinkStore(directory: library)
        presets = ChatPresetStore(directory: library, isEnabled: { true })
        quickActions = CustomQuickActionStore(directory: library)
        favorites = FavoritesStore(defaults: preferences.defaults)
        fallbacks = FallbackStore(defaults: preferences.defaults)
        aliases = AliasStore(defaults: preferences.defaults)
        hotKeys = HotKeyManager(defaults: preferences.defaults, center: FakeHotKeyCenter())
        settings = AppSettings(defaults: preferences.defaults, domain: preferences.name)
        visibility = VisibilityStore(defaults: preferences.defaults)
        layouts = WindowLayoutStore(defaults: preferences.defaults)
        rooms = RoomStore(defaults: preferences.defaults)
        sizes = CustomWindowSizeStore(defaults: preferences.defaults)
        settings.aiEnabled = true
        // Ordered by name, as the smaller identifier wins a tie.
        store.state.deviceID = "\(String(repeating: name, count: 8))-0000-4000-8000-000000000000"
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: shared.url)
        load()
    }

    // MARK: Lifecycle

    func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) {
        time = Self.day + Double(((day * 24 + hour) * 60 + minute) * 60)
    }

    /// Starts over from what is on disk, as a new process would.
    func relaunch(hardwareID: String? = nil) async {
        session = nil
        weak let ending = coordinator
        coordinator = nil
        while ending != nil { await Task.yield() }
        refresh = ControlledWaits()
        settings = AppSettings(defaults: preferences.defaults, domain: preferences.name)
        store = await FolderSyncStateStore.open(directory: stateDirectory, hardwareID: hardwareID ?? name)
        quicklinks = QuicklinkStore(directory: scratch.url)
        presets = ChatPresetStore(directory: scratch.url, isEnabled: { true })
        quickActions = CustomQuickActionStore(directory: scratch.url)
        favorites = FavoritesStore(defaults: preferences.defaults)
        fallbacks = FallbackStore(defaults: preferences.defaults)
        aliases = AliasStore(defaults: preferences.defaults)
        hotKeys = HotKeyManager(defaults: preferences.defaults, center: FakeHotKeyCenter())
        visibility = VisibilityStore(defaults: preferences.defaults)
        layouts = WindowLayoutStore(defaults: preferences.defaults)
        rooms = RoomStore(defaults: preferences.defaults)
        sizes = CustomWindowSizeStore(defaults: preferences.defaults)
        load()
    }

    /// Quits a version that knew nothing of what settings.json names, and launches this one on its state.
    func upgrade() async throws {
        #expect(store.state.widened.isEmpty)
        store.recordQuit(at: time)
        var state = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: stateFile)) as? [String: Any])
        state["widened"] = nil
        var entries = try #require(state["entries"] as? [[String: Any]])
        for index in entries.indices { entries[index]["isAbsent"] = nil }
        state["entries"] = entries
        try JSONSerialization.data(withJSONObject: state).write(to: stateFile)
        let known = (store.state.deviceID, entries.count)
        syncsSettings = true
        await relaunch()
        // An unreadable state would start over under a new identifier, with nothing in it.
        try #require((store.state.deviceID, store.state.entries.count) == known)
    }

    private func load() {
        quicklinks.load()
        presets.load()
        quickActions.load()
        hotKeys.load(
            customCommandIDs: [], quicklinkIDs: Set(quicklinks.quicklinks.map(\.id)),
            windowLayoutIDs: Set(layouts.layouts.map(\.id)), windowRoomIDs: Set(rooms.rooms.map(\.id)),
            customWindowSizeIDs: Set(sizes.sizes.map(\.id)),
            quickActionIDs: Set(quickActions.actions.map(\.id)))
        hotKeys.dictationHoldToTalk = settings.dictationMode == .pushToTalk
        followSettings()
    }

    /// Takes over what depends on a setting only once its change is observed, as `AppCore` does.
    private func followSettings() {
        withObservationTracking {
            _ = settings.dictationMode
            _ = settings.hyperKeyIncludesShift
        } onChange: { [weak self, settings] in
            Task { @MainActor in
                guard let self, settings === self.settings else { return }
                self.followSettings()
                self.hotKeys.dictationHoldToTalk = settings.dictationMode == .pushToTalk
                guard settings.hyperKey != .none else { return }
                self.hotKeys.retargetHyperBindings(includesShift: settings.hyperKeyIncludesShift)
            }
        }
    }

    /// Syncs, then starts over as if the app had ended after applying and before saving anything more.
    func crashWhileSyncing() async throws {
        let published = try Data(contentsOf: shared.file(of: self))
        var state: Data?
        beforeApply = { [unowned self] in state = state ?? (try? Data(contentsOf: stateFile)) }
        await sync()
        beforeApply = {}
        try #require(state).write(to: stateFile)
        try published.write(to: shared.file(of: self))
        await relaunch()
    }

    @discardableResult
    func sync() async -> FolderSyncStatus? {
        let session = session ?? makeSession()
        self.session = session
        return await session.sync()
    }

    func leave() async {
        await (session ?? makeSession()).leave()
        session = nil
    }

    /// Starts syncing by itself, as the app does once its first scan is done.
    func start(folder: URL? = nil) {
        settings.folderSyncFolder = (folder ?? self.folder).path
        launch()
    }

    func launch() {
        open()
        coordinator?.appIndexDidScan()
    }

    /// Runs `body` before the first scan is done, while the state isn't open yet.
    func launch(beforeScanEnds body: () throws -> Void) throws {
        open()
        try body()
        coordinator?.appIndexDidScan()
    }

    private func open() { coordinator = makeCoordinator() }

    /// What the app does when the setting changes.
    func choose(_ folder: URL?) {
        settings.folderSyncFolder = folder?.path
        coordinator?.applyFolder()
    }

    /// Its closures hold this Mac weakly, as a sync still running may outlive a test.
    func makeCoordinator() -> FolderSyncCoordinator {
        FolderSyncCoordinator(
            settings: settings, hotKeys: hotKeys, makeSources: { [unowned self] in makeSources() },
            openStore: { [store] in store },
            makeFolder: { FolderSyncFolder(url: $0, bundleID: SharedFolder.bundleID) },
            deviceName: "Mac \(name)", showMessage: { [weak self] in self?.messages.append($0) },
            wakeCenter: wakeCenter, now: { [weak self] in self?.time ?? Self.day },
            wait: { [weak self, refresh] duration in
                self?.waits.append(duration)
                if duration > .seconds(60) {
                    try await refresh.suspend(for: duration)
                } else if duration == .milliseconds(500), let settling = self?.settling {
                    try await settling.suspend(for: duration)
                } else {
                    try await Task.sleep(for: duration)
                }
                self?.endedWaits.append(duration)
            })
    }

    private func makeSession() -> FolderSyncSession {
        let sources = makeSources()
        return FolderSyncSession(
            store: store, folder: FolderSyncFolder(url: folder, bundleID: SharedFolder.bundleID),
            sources: sources.all,
            deviceName: "Mac \(name)", now: { [unowned self] in time },
            wait: { [unowned self] duration in
                waits.append(duration)
                try await onWait()
            })
    }

    private func makeSources() -> FolderSyncCoordinator.Sources {
        let home = scratch.url
        let owners = FolderSyncOwners(
            quicklinks: quicklinks, quickActions: quickActions,
            settingsItems: syncsSettings
                ? FolderSyncOwners.SettingsItems(
                    layouts: layouts, rooms: rooms, sizes: sizes,
                    installedEntries: { [index] in index.entries },
                    locateApps: { [weak self] in self?.launchServices[$0] ?? [] })
                : nil)
        let lists = LauncherListSyncSource(
            favorites: favorites, fallbacks: fallbacks,
            entryKeys: { SyncEntryKey(snippetFolder: home, homeDirectory: home) })
        let hotKeySource = HotKeySyncSource(hotKeys: hotKeys, owners: owners)
        self.hotKeySource = hotKeySource
        var sources: [any FolderSyncSource] = [
            hotKeySource, AliasSyncSource(aliases: aliases, owners: owners),
            RecordFolderSyncSource.quicklinks(quicklinks, aliases: aliases, hotKeys: hotKeys),
            RecordFolderSyncSource.chatPresets(
                presets, isActive: { [weak self] in self?.isAIEnabled ?? false }),
            RecordFolderSyncSource.quickActions(quickActions, aliases: aliases, hotKeys: hotKeys),
            ListFolderSyncSource.favorites(lists), ListFolderSyncSource.fallbacks(lists)
        ]
        if syncsSettings {
            sources += [
                HiddenItemsSyncSource(visibility: visibility, owners: owners),
                SettingsFolderSyncSource(bindings: makeBindings())
            ]
        }
        sourceCount = sources.count
        let watched = sources.map { source in
            wrap(
                WatchedSource(source) { [weak self] in
                    guard let self else { return }
                    if source.id == .quicklinks { syncs += 1 }
                    beforeApply()
                })
        }
        onSources()
        return (watched, hotKeySource)
    }

    /// The mirror's launcher records, with those a mirror from before left waiting.
    func makeLauncherFile() -> LauncherSettingsFile { makeLauncherFile(HotKeySettingsFile(hotKeys: hotKeys)) }

    private func makeLauncherFile(_ shortcuts: HotKeySettingsFile) -> LauncherSettingsFile {
        LauncherSettingsFile(
            installedEntries: { [index] in index.entries }, aliases: aliases, visibility: visibility,
            shortcuts: shortcuts, defaults: preferences.defaults)
    }

    /// The shipped bindings, over this Mac's own stores.
    private func makeBindings() -> SettingsBindingSet {
        let defaults = preferences.defaults
        let shortcuts = HotKeySettingsFile(hotKeys: hotKeys)
        let launcher = makeLauncherFile(shortcuts)
        let bindings = SettingsFileSchema.bindings(
            settings: settings, ai: AISettingsStore(defaults: defaults),
            quickActions: QuickActionSettingsStore(defaults: defaults), shortcuts: shortcuts,
            launcher: launcher,
            windowManagement: WindowManagementSettingsFile(
                sizes: sizes, layouts: layouts, rooms: rooms, aliases: aliases, shortcuts: shortcuts))
        return SettingsBindingSet(
            bindings: bindings.filter { !unknownSettings.contains($0.key) }, commit: shortcuts.commit,
            launcher: launcher)
    }

    // MARK: Apps

    @MainActor
    @Observable
    final class Index {
        var entries: [AppEntry] = []
    }

    private func place(of bundleID: String) -> URL {
        scratch.url.appending(path: "Applications/\(bundleID).app", directoryHint: .isDirectory)
    }

    /// Puts an app on disk and lets the launcher and LaunchServices find it.
    func install(_ bundleID: String) throws {
        let url = place(of: bundleID)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        launchServices[bundleID] = [url]
        list(bundleID, at: url, kind: .application)
    }

    func list(_ bundleID: String, at url: URL, kind: AppEntry.Kind) {
        index.entries.removeAll { $0.bundleID == bundleID }
        index.entries.append(
            AppEntry(id: url.path, name: bundleID, url: url, bundleID: bundleID, kind: kind))
    }

    /// Takes an app off the disk; the launcher and LaunchServices go on naming its place.
    func removeFromDisk(_ bundleID: String) throws {
        try FileManager.default.removeItem(at: place(of: bundleID))
    }

    /// Moves an app to `folder` in the scratch directory, where only LaunchServices finds it.
    func move(_ bundleID: String, to folder: String) throws {
        let folder = scratch.url.appending(path: folder, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(bundleID).app", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: place(of: bundleID), to: url)
        launchServices[bundleID] = [url]
    }

    /// Takes an app that `move` put in `folder` back to its place.
    func putBack(_ bundleID: String, from folder: String) throws {
        let url = place(of: bundleID)
        try FileManager.default.moveItem(
            at: scratch.url.appending(path: "\(folder)/\(bundleID).app"), to: url)
        launchServices[bundleID] = [url]
        list(bundleID, at: url, kind: .application)
    }

    /// What the app does once a scan is done: apps that are gone lose their hotkeys.
    func scan() {
        func isThere(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
        index.entries.removeAll { $0.kind == .application && !isThere($0.url) }
        launchServices = launchServices.mapValues { $0.filter(isThere) }.filter { !$0.value.isEmpty }
        for bundleID in hotKeys.removeAppBindings(where: { launchServices[$0] == nil }) {
            appWasRemoved(bundleID, clearing: [.hotKeys])
        }
    }

    /// What uninstalling with Tinycast clears.
    func clearReferences(to bundleID: String) {
        hotKeys.setBinding(nil, for: .app(bundleID: bundleID))
        visibility.removeItemKeys([bundleID])
        aliases.removeKeys([bundleID])
        appWasRemoved(bundleID, clearing: [.hotKeys, .aliases, .hiddenItems])
    }

    /// As its coordinator passes it on, where a test syncs without one.
    private func appWasRemoved(_ bundleID: String, clearing cleared: Set<FolderSyncSourceID>) {
        if let coordinator {
            coordinator.appWasRemoved(bundleID, clearing: cleared)
        } else {
            let session = session ?? makeSession()
            self.session = session
            session.markAbsent(FolderSyncCoordinator.items(of: bundleID, in: cleared))
        }
    }

    func bind(app bundleID: String, to digit: Int?) {
        hotKeys.setBinding(digit.map(Self.command), for: .app(bundleID: bundleID))
    }

    func hotKey(app bundleID: String) -> HotKeyBinding? { hotKeys.binding(for: .app(bundleID: bundleID)) }

    func setHidden(_ isHidden: Bool, _ key: String) { visibility.setItemVisible(!isHidden, forKey: key) }

    func isHidden(_ key: String) -> Bool { !visibility.isItemVisible(key: key) }

    // MARK: The network

    /// The chosen folder isn't there, until `findFolder`.
    func loseFolder() throws { try FileManager.default.removeItem(at: folder) }

    func findFolder() throws {
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: shared.url)
    }

    func goOffline() throws {
        let copy = shared.privateCopy(for: name)
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: shared.url, to: copy)
        try link(to: copy)
    }

    /// Delivers this Mac's file, and shows it everyone else's.
    func goOnline() throws {
        let own = shared.privateCopy(for: name).appending(path: SharedFolder.bundleID).appending(
            path: fileName)
        if let data = try? Data(contentsOf: own) {
            try FileManager.default.createDirectory(at: shared.files, withIntermediateDirectories: true)
            try data.write(to: shared.file(of: self), options: .atomic)
        }
        try link(to: shared.url)
    }

    private func link(to target: URL) throws {
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: target)
    }

    // MARK: The user

    @discardableResult
    func addLink(_ name: String, _ link: String = "https://example.com", id: UUID = UUID()) throws -> UUID {
        try quicklinks.add(Quicklink(id: id, name: name, link: link, createdAt: Self.day)).id
    }

    func editLink(_ id: UUID, name: String? = nil, link: String? = nil) throws {
        var value = try #require(quicklinks.quicklink(id: id))
        if let name { value.name = name }
        if let link { value.link = link }
        try quicklinks.update(value)
    }

    /// Removes a quicklink with everything that points at it, as its coordinator does.
    func deleteLink(_ id: UUID) throws {
        let key = Self.entryID(id)
        try quicklinks.remove(id: id)
        hotKeys.setBinding(nil, for: .quicklink(id: id))
        favorites.remove(keys: [key])
        aliases.removeKeys([key])
    }

    static func entryID(_ id: UUID) -> String { Quicklink.entryIDPrefix + id.uuidString.lowercased() }

    func bind(_ id: UUID, to digit: Int?) {
        hotKeys.setBinding(digit.map(Self.command), for: .quicklink(id: id))
    }

    func hotKey(_ id: UUID) -> HotKeyBinding? { hotKeys.binding(for: .quicklink(id: id)) }

    /// ⌘ and a digit.
    static func command(_ digit: Int) -> HotKeyBinding {
        let codes = [kVK_ANSI_0, kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5]
        return .combo(KeyShortcut(carbonKeyCode: codes[digit], carbonModifiers: cmdKey))
    }

    /// Every quicklink as "name|link".
    var links: Set<String> { Set(quicklinks.quicklinks.map { "\($0.name)|\($0.link)" }) }
    var linkNames: [String] { quicklinks.quicklinks.map(\.name).sorted() }

    func entry(_ source: FolderSyncSourceID, _ key: String) -> FolderSyncStateStore.Entry? {
        store.state.entries[.init(source: source, key: key)]
    }

    func entry(_ id: UUID) -> FolderSyncStateStore.Entry? { entry(.quicklinks, id.uuidString.lowercased()) }
}

/// The real source, telling when a sync is about to apply.
@MainActor
private final class WatchedSource: FolderSyncSource {
    private let source: any FolderSyncSource
    private let beforeApply: () -> Void
    var id: FolderSyncSourceID { source.id }
    var clearsOtherItems: Bool { source.clearsOtherItems }
    var isAlwaysSet: Bool { source.isAlwaysSet }
    var isWidened: Bool { source.isWidened }

    init(_ source: any FolderSyncSource, beforeApply: @escaping () -> Void) {
        self.source = source
        self.beforeApply = beforeApply
    }

    func observe() { source.observe() }
    func refreshOwners() { source.refreshOwners() }
    func snapshot() async -> [String: Data]? { await source.snapshot() }
    func canHold(_ key: String) -> Bool { source.canHold(key) }
    func ownerKind(of key: String) -> FolderSyncOwners.Kind? { source.ownerKind(of: key) }
    func merge(_ items: [FolderSyncItem]) -> [FolderSyncItem.ID: FolderSyncItem] { source.merge(items) }

    func apply(_ winners: [FolderSyncItem], pending: Set<String>) async -> Set<String> {
        beforeApply()
        return await source.apply(winners, pending: pending)
    }
}

/// Three Macs on one folder, joined in order a minute apart from 08:00.
@MainActor
struct ThreeMacs {
    let shared: SharedFolder
    let a: FolderSyncMac
    let b: FolderSyncMac
    let c: FolderSyncMac
    var all: [FolderSyncMac] { [a, b, c] }

    init(syncsSettings: Bool = false) async throws {
        shared = try SharedFolder()
        a = try await FolderSyncMac("A", in: shared, syncsSettings: syncsSettings)
        b = try await FolderSyncMac("B", in: shared, syncsSettings: syncsSettings)
        c = try await FolderSyncMac("C", in: shared, syncsSettings: syncsSettings)
    }

    static func joined(
        syncsSettings: Bool = false, _ prepare: (Self) throws -> Void = { _ in }
    ) async throws -> Self {
        let macs = try await Self(syncsSettings: syncsSettings)
        try prepare(macs)
        for (minute, mac) in macs.all.enumerated() {
            mac.at(8, minute)
            await mac.sync()
        }
        try await macs.settle()
        return macs
    }

    func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) {
        all.forEach { $0.at(hour, minute, day: day) }
    }

    /// Syncs until every Mac has seen the others' last word, then checks that nobody writes any more.
    func settle(_ macs: [FolderSyncMac]? = nil) async throws {
        let macs = macs ?? all
        for _ in 0..<3 { for mac in macs { await mac.sync() } }
        let files = try shared.contents()
        for mac in macs { await mac.sync() }
        #expect(try shared.contents() == files)
    }

    /// Whether every Mac publishes the same items under the same stamps.
    func agree() throws -> Bool {
        let items = try all.map { mac in
            try shared.document(of: mac).items.sorted {
                ($0.source.rawValue, $0.key) < ($1.source.rawValue, $1.key)
            }
        }
        return items.allSatisfy { $0 == items[0] }
    }
}
