import AppKit

/// Folder Sync's lifecycle: when to sync, and joining or leaving a folder as the setting changes.
@MainActor
@Observable
final class FolderSyncCoordinator {
    typealias Sources = (all: [any FolderSyncSource], hotKeys: HotKeySyncSource)

    private static let changeDelay: Duration = .seconds(1)
    private static let settleDelay: Duration = .milliseconds(500)
    private static let refreshInterval: Duration = .seconds(15 * 60)

    /// How the last sync ended; nil while no folder is chosen, or before the first sync.
    private(set) var status: FolderSyncStatus?
    private(set) var isSyncing = false
    private(set) var conflicts: [HotKeyConflict] = []

    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let hotKeys: HotKeyManager
    @ObservationIgnored private let makeSources: () -> Sources
    @ObservationIgnored private let openStore: () async -> FolderSyncStateStore
    @ObservationIgnored private let makeFolder: (URL) -> FolderSyncFolder
    @ObservationIgnored private let deviceName: String
    @ObservationIgnored private let showMessage: (String) -> Void
    @ObservationIgnored private let wakeCenter: NotificationCenter
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let wait: (Duration) async throws -> Void

    @ObservationIgnored private var store: FolderSyncStateStore?
    @ObservationIgnored private var session: FolderSyncSession?
    @ObservationIgnored private var hotKeySource: HotKeySyncSource?
    @ObservationIgnored private var monitor: FolderSyncFolder.Monitor?
    /// Cleared while no session could be told, as before the state is open.
    @ObservationIgnored private var removedItems: [FolderSyncItem.ID] = []
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var needsRun = false
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var changeTask: Task<Void, Never>?
    @ObservationIgnored private var settleTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NotificationToken?
    /// Tells a change that arrives late, to the content or the folder, that its folder has been left.
    @ObservationIgnored private var generation = 0

    init(
        settings: AppSettings, hotKeys: HotKeyManager, makeSources: @escaping () -> Sources,
        openStore: @escaping () async -> FolderSyncStateStore,
        makeFolder: @escaping (URL) -> FolderSyncFolder = { FolderSyncFolder(url: $0) },
        deviceName: String, showMessage: @escaping (String) -> Void,
        wakeCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
        now: @escaping () -> Date = Date.init,
        wait: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.settings = settings
        self.hotKeys = hotKeys
        self.makeSources = makeSources
        self.openStore = openStore
        self.makeFolder = makeFolder
        self.deviceName = deviceName
        self.showMessage = showMessage
        self.wakeCenter = wakeCenter
        self.now = now
        self.wait = wait
    }

    isolated deinit { stopWatching() }

    // MARK: Lifecycle

    /// Starts after the first app scan, once everything that syncs has loaded.
    func appIndexDidScan() {
        guard !isReady else { return }
        isReady = true
        run()
    }

    /// Joins, leaves or changes the folder to match the setting.
    func applyFolder() {
        guard isReady else { return }
        if store?.state.folder != chosenFolder?.path {
            // Leaving the old folder can take long; none of this is about the new one.
            status = nil
            conflicts = []
        }
        run()
    }

    /// Tinycast itself cleared what these sources had of an app that is gone; other Macs keep theirs.
    func appWasRemoved(_ bundleID: String, clearing sources: Set<FolderSyncSourceID>) {
        let items = Self.items(of: bundleID, in: sources)
        if let session {
            session.markAbsent(items)
        } else {
            removedItems += items
        }
    }

    static func items(of bundleID: String, in sources: Set<FolderSyncSourceID>) -> [FolderSyncItem.ID] {
        sources.map { source in
            FolderSyncItem.ID(
                source: source,
                key: source == .hotKeys ? HotKeySyncSource.key(for: .app(bundleID: bundleID)) : bundleID)
        }
    }

    /// Changes not synced yet are dated by this quit at the next launch.
    func prepareForTermination() {
        guard let store, store.state.folder != nil else { return }
        store.recordQuit(at: now())
    }

    var hasChosenFolder: Bool { chosenFolder != nil }

    /// Not resolved: a link that is broken for now must not look like another folder.
    private var chosenFolder: URL? {
        guard let path = settings.folderSyncFolder, AppPaths.isFolderPath(path) else { return nil }
        return URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory)
    }

    // MARK: Running

    /// Everything that touches the session or the folder goes through here, one run at a time.
    private func run() {
        needsRun = true
        guard runTask == nil else { return }
        runTask = Task { [weak self] in
            while let self, self.needsRun {
                self.needsRun = false
                await self.runOnce()
            }
            self?.runTask = nil
        }
    }

    private func runOnce() async {
        let store: FolderSyncStateStore
        if let opened = self.store {
            store = opened
        } else {
            store = await openStore()
            self.store = store
        }
        if let left = store.state.folder, left != chosenFolder?.path {
            await leave(URL(filePath: left, directoryHint: .isDirectory), store: store)
        }
        if session == nil, let url = chosenFolder { await join(url, store: store) }
        guard let session else {
            // Without a folder nothing is remembered that they could be missing from.
            removedItems = []
            return
        }
        if hotKeySource?.conflicts == nil, store.state.folder == chosenFolder?.path {
            // Until a sync weighs them again, those from before a relaunch hold.
            conflicts = store.state.announcedConflicts
                .sorted { $0.action.defaultsKey < $1.action.defaultsKey }
        }
        isSyncing = true
        let result = await session.sync()
        isSyncing = false
        // Another folder was chosen meanwhile, and the next run leaves this one.
        guard store.state.folder == chosenFolder?.path else { return }
        if let result { status = result }
        await reportConflicts(store: store)
        let hasFolder = await monitor?.check() ?? false
        // It came back since the sync looked.
        if status == .paused, hasFolder { run() }
    }

    private func join(_ url: URL, store: FolderSyncStateStore) async {
        session = makeSession(for: url, store: store)
        generation += 1
        let generation = generation
        observeSources(generation: generation)
        observeWake()
        startRefreshing()
        let monitor = FolderSyncFolder.Monitor(makeFolder(url)) { [weak self] in
            Task { @MainActor in self?.folderDidChange(generation: generation) }
        }
        self.monitor = monitor
        await monitor.start()
    }

    private func leave(_ url: URL, store: FolderSyncStateStore) async {
        stopWatching()
        // After a relaunch there is no session yet for a folder the setting no longer names.
        await (session ?? makeSession(for: url, store: store)).leave()
        session = nil
        hotKeySource = nil
    }

    private func makeSession(for url: URL, store: FolderSyncStateStore) -> FolderSyncSession {
        let sources = makeSources()
        hotKeySource = sources.hotKeys
        let session = FolderSyncSession(
            store: store, folder: makeFolder(url), sources: sources.all, deviceName: deviceName, now: now,
            wait: wait)
        session.markAbsent(removedItems)
        removedItems = []
        return session
    }

    // MARK: Conflicts

    private func reportConflicts(store: FolderSyncStateStore) async {
        // Nil until a sync got as far as weighing them, which says nothing about earlier ones.
        guard let found = hotKeySource?.conflicts else { return }
        if conflicts != found { conflicts = found }
        let new = found.filter { !store.state.announcedConflicts.contains($0) }
        store.state.announcedConflicts = Set(found)
        if let first = new.first {
            showMessage(
                new.count == 1
                    ? message(for: first)
                    : String(localized: "Several synced shortcuts conflict with other items"))
        }
        _ = await store.save()
    }

    /// What Settings lists, in the words of the message.
    var conflictMessages: [String] { conflicts.map(message) }

    private func message(for conflict: HotKeyConflict) -> String {
        let item = hotKeys.displayName(of: conflict.action)
        let owner = hotKeys.displayName(of: conflict.owner)
        let keys = conflict.binding.keycaps.joined()
        return String(localized: "“\(item)” can't use \(keys): it conflicts with \(owner)")
    }

    // MARK: Watching

    private func stopWatching() {
        generation += 1
        for task in [changeTask, settleTask, refreshTask] { task?.cancel() }
        changeTask = nil
        settleTask = nil
        refreshTask = nil
        wakeObserver = nil
        monitor = nil
    }

    /// One-shot and fired before the write lands, so watching again waits for a task.
    private func observeSources(generation: Int) {
        guard let session else { return }
        withObservationTracking {
            session.observe()
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, generation == self.generation else { return }
                self.observeSources(generation: generation)
                self.contentDidChange()
            }
        }
    }

    private func contentDidChange() {
        guard changeTask == nil else { return }
        changeTask = Task { [weak self, wait] in
            guard (try? await wait(Self.changeDelay)) != nil, !Task.isCancelled, let self else { return }
            changeTask = nil
            run()
        }
    }

    private func folderDidChange(generation: Int) {
        guard generation == self.generation else { return }
        settleTask?.cancel()
        settleTask = Task { [weak self, wait] in
            guard (try? await wait(Self.settleDelay)) != nil, !Task.isCancelled else { return }
            self?.run()
        }
    }

    private func observeWake() {
        let token = wakeCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.run() }
        }
        wakeObserver = NotificationToken(token, center: wakeCenter)
    }

    /// Catches what sent no event, such as a file on a network volume.
    private func startRefreshing() {
        refreshTask = Task { [weak self, wait] in
            while (try? await wait(Self.refreshInterval)) != nil, !Task.isCancelled {
                self?.run()
            }
        }
    }
}
