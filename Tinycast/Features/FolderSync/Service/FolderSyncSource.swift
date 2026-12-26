import Foundation

/// One kind of synced content. A session calls these back to back on the main actor, so an
/// implementation never suspends: a change the user makes in between would be lost.
@MainActor
protocol FolderSyncSource: AnyObject {
    var id: FolderSyncSourceID { get }
    /// Reads the observable state that changes whenever the content might have.
    func observe()
    /// Looks again at which apps are here. Called before a sync reads anything: until the next one,
    /// `snapshot` and `canHold` have to agree, or an app that comes or goes would look like an edit.
    func refreshOwners()
    /// Every local item's payload, or nil while the source can't speak for its data.
    func snapshot() async -> [String: Data]?
    /// False for an alias or hotkey whose item isn't on this Mac: absent, but not deleted.
    func canHold(_ key: String) -> Bool
    /// Whether every key it can hold always has a value, so one read for the first time is no edit.
    var isAlwaysSet: Bool { get }
    /// Whether it now holds what settings.json names too, which an earlier version of it never recorded.
    var isWidened: Bool { get }
    /// What `key` belongs to, for a source of what is attached to other items.
    func ownerKind(of key: String) -> FolderSyncOwners.Kind?
    /// Whether applying can clear items that aren't pending, as when a hotkey goes to another one.
    var clearsOtherItems: Bool { get }
    func merge(_ items: [FolderSyncItem]) -> [FolderSyncItem.ID: FolderSyncItem]
    /// Brings this Mac to `winners`, of which only `pending` differ from what it already took.
    /// Returns the keys to try again on every sync.
    func apply(_ winners: [FolderSyncItem], pending: Set<String>) async -> Set<String>
}

extension FolderSyncSource {
    func refreshOwners() {}

    func canHold(_ key: String) -> Bool { true }

    var clearsOtherItems: Bool { false }

    var isAlwaysSet: Bool { false }

    var isWidened: Bool { false }

    func ownerKind(of key: String) -> FolderSyncOwners.Kind? { nil }

    func merge(_ items: [FolderSyncItem]) -> [FolderSyncItem.ID: FolderSyncItem] {
        FolderSyncItem.latest(items)
    }
}

/// What the synced aliases, hotkeys and hidden marks belong to, and whether that is on this Mac.
@MainActor
struct FolderSyncOwners {
    enum Kind {
        /// A quicklink or quick action, whose shortcuts have synced from the first version on.
        case library
        /// An app or settings pane: it can go and return without the user having done anything here.
        case installed
        /// Everything else settings.json names: commands, system actions and window management.
        case builtIn
    }

    /// Where the items settings.json names are found.
    struct SettingsItems {
        let layouts: WindowLayoutStore
        let rooms: RoomStore
        let sizes: CustomWindowSizeStore
        /// The launcher's index, observable.
        let installedEntries: () -> [AppEntry]
        /// Every place LaunchServices has an app, by bundle ID; it may name ones that are gone.
        let locateApps: (String) -> [URL]
    }

    /// Which apps and panes were found, by bundle ID, since the last refresh.
    private final class Found {
        var apps: [String: Bool] = [:]
        var panes: [String: Bool] = [:]
    }

    let quicklinks: QuicklinkStore
    let quickActions: CustomQuickActionStore
    /// Nil leaves out everything but what belongs to quicklinks and quick actions.
    let settingsItems: SettingsItems?
    /// Shared by the sources that share these owners.
    private let found = Found()

    /// While either library is unreadable, a missing item says nothing.
    var isAvailable: Bool { quicklinks.isAvailable && quickActions.isAvailable }

    func observe() {
        _ = quicklinks.quicklinks
        _ = quicklinks.isAvailable
        _ = quickActions.actions
        _ = quickActions.isAvailable
        guard let settingsItems else { return }
        _ = settingsItems.layouts.layouts
        _ = settingsItems.rooms.rooms
        _ = settingsItems.sizes.sizes
        _ = settingsItems.installedEntries()
    }

    // MARK: By launcher key, as aliases and hidden items are kept

    /// Nil for a key that doesn't sync, or that this version doesn't know.
    func kind(ofEntry key: String) -> Kind? {
        // Before its action: Quit has an alias, but can't have a hotkey.
        if let command = CommandID(rawValue: key) {
            return settingsItems == nil || command.isQueryDriven ? nil : .builtIn
        }
        if let action = HotKeyAction(entryID: key) { return kind(of: action) }
        return settingsItems != nil && Self.isBundleID(key) ? .installed : nil
    }

    func contains(entry key: String) -> Bool {
        guard let kind = kind(ofEntry: key) else { return false }
        if kind == .installed { return hasApp(key) || hasPane(key) }
        return HotKeyAction(entryID: key).map(contains) ?? true
    }

    /// Whether `key` can be hidden from the launcher on every Mac.
    func syncsVisibility(ofEntry key: String) -> Bool {
        switch kind(ofEntry: key) {
        case .installed: true
        case .builtIn: CommandID(rawValue: key) != nil || SystemActionCatalog.action(forEntryID: key) != nil
        case .library, nil: false
        }
    }

    /// Every other entry's key is a path or has a prefix ending in a colon.
    private static func isBundleID(_ key: String) -> Bool {
        !key.isEmpty && !key.hasPrefix("/") && !key.contains(":")
    }

    // MARK: By hotkey action

    func kind(of action: HotKeyAction) -> Kind? {
        switch action {
        case .quicklink, .quickAction: .library
        case .app, .settingsPane: settingsItems == nil ? nil : .installed
        case .togglePalette, .dictation, .command, .systemAction, .windowCommand, .windowLayout, .windowRoom,
            .customWindowSize:
            settingsItems == nil ? nil : .builtIn
        case .customCommand, .appleShortcut, .extensionCommand, .snippet: nil
        }
    }

    func contains(_ action: HotKeyAction) -> Bool {
        guard kind(of: action) != nil else { return false }
        return switch action {
        case .quicklink(let id): quicklinks.quicklink(id: id) != nil
        case .quickAction(let id): quickActions.action(id: id) != nil
        case .app(let bundleID): hasApp(bundleID)
        case .settingsPane(let bundleID): hasPane(bundleID)
        case .windowLayout(let id): settingsItems?.layouts.layout(id: id) != nil
        case .windowRoom(let id): settingsItems?.rooms.room(id: id) != nil
        case .customWindowSize(let id): settingsItems?.sizes.size(id: id) != nil
        default: true
        }
    }

    // MARK: Apps and panes

    func refresh() {
        found.apps = [:]
        found.panes = [:]
    }

    private func hasApp(_ bundleID: String) -> Bool {
        if let isHere = found.apps[bundleID] { return isHere }
        let isHere = findApp(bundleID)
        found.apps[bundleID] = isHere
        return isHere
    }

    private func hasPane(_ bundleID: String) -> Bool {
        if let isHere = found.panes[bundleID] { return isHere }
        let isHere = findPane(bundleID)
        found.panes[bundleID] = isHere
        return isHere
    }

    /// The index and LaunchServices can both go on naming an app that is no longer there. Right after an
    /// uninstall, LaunchServices can also name its place in the Trash.
    private func findApp(_ bundleID: String) -> Bool {
        guard let settingsItems else { return false }
        func isThere(_ url: URL) -> Bool {
            !Self.isInTrash(url) && FileManager.default.fileExists(atPath: url.path)
        }
        return settingsItems.installedEntries().contains {
            $0.kind == .application && $0.bundleID == bundleID && isThere($0.url)
        } || settingsItems.locateApps(bundleID).contains(where: isThere)
    }

    /// By name, as asking the system would need access to the Trash. Other disks have a `.Trashes`.
    private static func isInTrash(_ url: URL) -> Bool {
        url.pathComponents.dropLast().contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    private func findPane(_ bundleID: String) -> Bool {
        settingsItems?.installedEntries().contains {
            $0.kind == .systemSettings && $0.bundleID == bundleID
        } == true
    }
}

/// A library of items by UUID, read and written through its upstream source.
@MainActor
final class RecordFolderSyncSource<Record: Decodable>: FolderSyncSource {
    let id: FolderSyncSourceID
    private let source: any SyncSource
    private let canonical: (Data) -> Data
    private let isCopy: (Record, Record) -> Bool
    private let didDelete: (String) -> Void

    /// `canonical` gives equal content equal bytes where the upstream payload doesn't.
    init(
        _ id: FolderSyncSourceID, source: any SyncSource, canonical: @escaping (Data) -> Data = { $0 },
        isCopy: @escaping (Record, Record) -> Bool, didDelete: @escaping (String) -> Void = { _ in }
    ) {
        self.id = id
        self.source = source
        self.canonical = canonical
        self.isCopy = isCopy
        self.didDelete = didDelete
    }

    func observe() { source.observe() }

    func snapshot() async -> [String: Data]? {
        guard let versions = await source.snapshot() else { return nil }
        var payloads: [String: Data] = [:]
        for key in versions.keys { payloads[key] = await source.payload(for: key).map(canonical) }
        return payloads
    }

    func merge(_ items: [FolderSyncItem]) -> [FolderSyncItem.ID: FolderSyncItem] {
        FolderSyncItem.merge(
            items, decode: { $0.payload.flatMap { SyncPayload.decode(Record.self, from: $0) } },
            isCopy: isCopy)
    }

    func apply(_ winners: [FolderSyncItem], pending: Set<String>) async -> Set<String> {
        var changes = SyncChanges()
        for item in winners where pending.contains(item.key) {
            if let payload = item.payload {
                changes.upserts[item.key] = payload
            } else {
                changes.deletions.insert(item.key)
            }
        }
        guard !changes.isEmpty else { return [] }
        // Two calls, as upstream sources differ in which they do first.
        var refused: Set<String> = []
        if !changes.deletions.isEmpty {
            refused = await source.apply(SyncChanges(deletions: changes.deletions))
            changes.deletions.subtracting(refused).forEach(didDelete)
        }
        if !changes.upserts.isEmpty {
            refused.formUnion(await source.apply(SyncChanges(upserts: changes.upserts)))
        }
        return refused
    }
}

extension RecordFolderSyncSource where Record == Quicklink {
    static func quicklinks(_ store: QuicklinkStore, aliases: AliasStore, hotKeys: HotKeyManager) -> Self {
        Self(
            .quicklinks, source: QuicklinkSyncSource(store: store), isCopy: QuicklinkSyncSource.sameName,
            didDelete: {
                clearShortcuts(of: Quicklink.entryIDPrefix + $0, aliases: aliases, hotKeys: hotKeys)
            })
    }
}

extension RecordFolderSyncSource where Record == CustomQuickAction {
    static func quickActions(
        _ store: CustomQuickActionStore, aliases: AliasStore, hotKeys: HotKeyManager
    ) -> Self {
        Self(
            .quickActions, source: RecordSyncSource.customQuickActions(store),
            isCopy: { $0.name == $1.name && $0.instructions == $1.instructions },
            didDelete: {
                clearShortcuts(of: CustomQuickAction.entryIDPrefix + $0, aliases: aliases, hotKeys: hotKeys)
            })
    }
}

extension RecordFolderSyncSource where Record == ChatPreset {
    static func chatPresets(_ store: ChatPresetStore, isActive: @escaping () -> Bool) -> Self {
        Self(
            .chatPresets, source: RecordSyncSource.chatPresets(store, isActive: isActive),
            canonical: sortingExcludedServers,
            isCopy: { $0.name == $1.name && $0.instructions == $1.instructions })
    }

    /// The servers a preset leaves out are a set, which encodes in a new order on every launch.
    private static func sortingExcludedServers(_ payload: Data) -> Data {
        guard var preset = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
            var scope = preset["toolScope"] as? [String: Any], let excluded = scope["excluded"] as? [String],
            excluded.count > 1
        else { return payload }
        scope["excluded"] = excluded.sorted()
        preset["toolScope"] = scope
        return (try? JSONSerialization.data(withJSONObject: preset, options: .sortedKeys)) ?? payload
    }
}

/// Left behind, they would come back with an item of the same identifier.
@MainActor
private func clearShortcuts(of entryID: String, aliases: AliasStore, hotKeys: HotKeyManager) {
    aliases.setAlias("", for: entryID)
    if let action = HotKeyAction(entryID: entryID), hotKeys.binding(for: action) != nil {
        hotKeys.setBinding(nil, for: action)
    }
}

/// One of the launcher's lists, synced whole. An empty one isn't published.
@MainActor
final class ListFolderSyncSource: FolderSyncSource {
    let id: FolderSyncSourceID
    private let source: LauncherListSyncSource
    private let published: (Data) -> Data?
    private let adopted: (_ incoming: Data?, _ current: Data) -> Data?

    private init(
        _ id: FolderSyncSourceID, source: LauncherListSyncSource, published: @escaping (Data) -> Data?,
        adopted: @escaping (_ incoming: Data?, _ current: Data) -> Data?
    ) {
        self.id = id
        self.source = source
        self.published = published
        self.adopted = adopted
    }

    /// Rows not every Mac has stay out of the file, and stay last in a list that arrives.
    static func favorites(_ source: LauncherListSyncSource) -> ListFolderSyncSource {
        func decode(_ data: Data) -> [String]? { SyncPayload.decode([String].self, from: data) }
        return ListFolderSyncSource(
            .favorites, source: source,
            published: { data in
                guard let keys = decode(data)?.filter({ !isLocalOnly($0) }), !keys.isEmpty else { return nil }
                return SyncPayload.encode(keys)
            },
            adopted: { incoming, current in
                guard let keys = incoming.map(decode) ?? [], let own = decode(current) else { return nil }
                return SyncPayload.encode(keys.filter { !isLocalOnly($0) } + own.filter(isLocalOnly))
            })
    }

    static func fallbacks(_ source: LauncherListSyncSource) -> ListFolderSyncSource {
        /// Its order and what is switched off, both empty until customized.
        func decode(_ data: Data) -> [String: [String]]? {
            SyncPayload.decode([String: [String]].self, from: data)
        }
        return ListFolderSyncSource(
            .fallbacks, source: source,
            published: { data in
                decode(data)?.values.contains { !$0.isEmpty } == true ? data : nil
            },
            adopted: { incoming, current in
                incoming ?? decode(current).flatMap { SyncPayload.encode($0.mapValues { _ in [String]() }) }
            })
    }

    /// The upstream source calls each list by the same name.
    private var key: String { id.rawValue }

    func observe() { source.observe() }

    func snapshot() async -> [String: Data]? {
        guard let list = await source.payload(for: key).flatMap(published) else { return [:] }
        return [key: list]
    }

    func apply(_ winners: [FolderSyncItem], pending: Set<String>) async -> Set<String> {
        guard pending.contains(key), let winner = winners.first(where: { $0.key == key }),
            let current = await source.payload(for: key), let list = adopted(winner.payload, current)
        else { return [] }
        return await source.apply(SyncChanges(upserts: [key: list]))
    }

    private static func isLocalOnly(_ key: String) -> Bool {
        [ExtensionCommandID.entryIDPrefix, AppleShortcut.entryIDPrefix, StoredSnippet.entryIDPrefix]
            .contains { key.hasPrefix($0) }
    }
}
