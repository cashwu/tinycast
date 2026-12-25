import Foundation

/// Merges this Mac's content with the synced folder's. Its owner runs one call at a time.
@MainActor
final class FolderSyncSession {
    /// Lets content load after its source comes back; read too early, it would look deleted.
    private static let settlingTime: Duration = .seconds(1)

    private let store: FolderSyncStateStore
    private let folder: FolderSyncFolder
    private let sources: [any FolderSyncSource]
    private let deviceName: String
    private let now: () -> Date
    private let wait: (Duration) async throws -> Void
    private var unavailable: Set<FolderSyncSourceID> = []

    init(
        store: FolderSyncStateStore, folder: FolderSyncFolder, sources: [any FolderSyncSource],
        deviceName: String, now: @escaping () -> Date = Date.init,
        wait: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.store = store
        self.folder = folder
        // Items come before the aliases and hotkeys that need them.
        self.sources = FolderSyncSourceID.allCases.flatMap { id in sources.filter { $0.id == id } }
        self.deviceName = deviceName
        self.now = now
        self.wait = wait
        if store.state.folder != folder.url.path {
            // What was known of another folder says nothing about this one.
            store.reset()
            store.state.folder = folder.url.path
        }
    }

    /// Reads the observable state that changes whenever anything synced might have.
    func observe() {
        for source in sources { source.observe() }
    }

    /// Returns nil when cancelled before anything was applied.
    func sync() async -> FolderSyncStatus? {
        guard let local = await recordLocalChanges() else { return nil }
        let contents: FolderSyncFolder.Contents
        do {
            contents = try await folder.read(deviceID: store.state.deviceID)
        } catch {
            guard await store.save() else { return .unwritable }
            return status(for: error)
        }
        guard !Task.isCancelled else { return nil }
        let own = ownItems(in: contents)
        for source in sources { merge(contents, own: own, into: source, local: local[source.id]) }
        // Saved first: after a crash, this tells what was applied from what the user did.
        guard await store.save(isApplying: store.hasChanges) else { return .unwritable }
        for source in sources where local[source.id] != nil { await apply(to: source) }
        guard await store.save() else { return .unwritable }
        do {
            try await folder.publish(document, replacing: contents.own)
        } catch {
            return status(for: error)
        }
        return .synced(at: now(), newerMacs: contents.newerMacs)
    }

    /// Publishes what the user changed so far, then forgets the folder. Local content stays.
    func leave() async {
        if !store.state.joined.isEmpty, await recordLocalChanges(settling: false) != nil {
            let contents = try? await folder.read(deviceID: store.state.deviceID)
            // Without a folder, a state left behind by a crash after publishing is never carried on.
            store.state.folder = nil
            if await store.save(), let contents {
                try? await folder.publish(document, replacing: contents.own)
            }
        }
        store.reset()
        _ = await store.save()
    }

    private var document: FolderSyncDocument {
        FolderSyncDocument(
            deviceID: store.state.deviceID, deviceName: deviceName,
            items: store.state.entries.values.map(\.item))
    }

    private func status(for failure: FolderSyncFolder.Failure) -> FolderSyncStatus {
        switch failure {
        case .missing: .paused
        case .inaccessible: .unwritable
        }
    }

    private func ownItems(in contents: FolderSyncFolder.Contents) -> [FolderSyncItem] {
        let name = FolderSyncDocument.fileName(for: store.state.deviceID)
        guard let data = contents.own,
            case .document(let file) = FolderSyncDocument.read(data, fileName: name)
        else { return [] }
        return file.items
    }

    // MARK: Local changes

    /// Records what the user changed since the last sync, dated now or, on the first sync after a quit,
    /// by the time of that. Returns the content of every source that is available.
    private func recordLocalChanges(settling: Bool = true) async -> [FolderSyncSourceID: [String: Data]]? {
        let started = now()
        var local = await localContent()
        let returned = unavailable.intersection(local.keys)
        if !returned.isEmpty {
            if settling {
                guard (try? await wait(Self.settlingTime)) != nil, !Task.isCancelled else { return nil }
                local = await localContent()
            } else {
                for id in returned { local[id] = nil }
            }
        }
        unavailable = Set(sources.map(\.id)).subtracting(local.keys)
        let time = min(store.state.endedAt ?? started, started)
        for source in sources where store.state.joined[source.id] != nil {
            if let content = local[source.id] {
                record(content, of: source, at: time, isInterrupted: store.state.isApplying)
            }
        }
        store.state.endedAt = nil
        store.state.isApplying = false
        return local
    }

    private func localContent() async -> [FolderSyncSourceID: [String: Data]] {
        var content: [FolderSyncSourceID: [String: Data]] = [:]
        for source in sources { content[source.id] = await source.snapshot() }
        return content
    }

    /// Returns whether any item has another version now.
    @discardableResult
    private func record(
        _ local: [String: Data], of source: any FolderSyncSource, at time: Date, isInterrupted: Bool = false
    ) -> Bool {
        let known = store.state.entries.filter { $0.key.source == source.id }
        var hasEdits = false
        for key in Set(known.keys.map(\.key)).union(local.keys) {
            let id = FolderSyncItem.ID(source: source.id, key: key)
            var entry = known[id]
            guard source.canHold(key) else {
                store.state.entries[id]?.localVersion = nil
                store.state.entries[id]?.isApplied = entry?.item.payload == nil
                continue
            }
            let version = local[key].map(SyncVersion.of)
            guard version != entry?.localVersion else { continue }
            if let item = entry?.item, item.payload == local[key] {
                entry?.localVersion = version
                entry?.isApplied = true
            } else if let old = entry, isInterrupted,
                !old.isApplied || local[key] == nil && source.clearsOtherItems
            {
                // What the interrupted sync left here, to be applied again.
                entry?.localVersion = version
                entry?.isApplied = false
            } else {
                let stamp = FolderSyncStamp.edit(
                    at: time, after: entry?.item.stamp, by: store.state.deviceID)
                entry = FolderSyncStateStore.Entry(
                    item: FolderSyncItem(source: source.id, key: key, stamp: stamp, payload: local[key]),
                    localVersion: version, isApplied: true, isFromJoin: false)
                hasEdits = true
            }
            store.state.entries[id] = entry
        }
        return hasEdits
    }

    // MARK: Merging

    private func merge(
        _ contents: FolderSyncFolder.Contents, own: [FolderSyncItem], into source: any FolderSyncSource,
        local: [String: Data]?
    ) {
        var versions = contents.others.flatMap(\.items).filter { $0.source == source.id }
        if store.state.joined[source.id] == nil {
            // Until it joins, this Mac's own file is as good as any other.
            versions += own.filter { $0.source == source.id }
            if let local { versions += join(local, of: source, versions: versions) }
        }
        merge(versions, into: source, local: local)
    }

    /// Returns the local items, under the stamps they join with.
    private func join(
        _ local: [String: Data], of source: any FolderSyncSource, versions: [FolderSyncItem]
    ) -> [FolderSyncItem] {
        let time = FolderSyncStamp.milliseconds(now())
        store.state.joined[source.id] = time
        let known = store.state.entries.values.map(\.item).filter { $0.source == source.id }
        let byID = Dictionary(grouping: versions + known, by: \.id)
        return local.map { key, payload in
            let id = FolderSyncItem.ID(source: source.id, key: key)
            let same = byID[id, default: []].filter { $0.payload == payload }
            let item =
                FolderSyncItem.latest(same)[id]
                ?? FolderSyncItem(
                    source: source.id, key: key,
                    stamp: FolderSyncStamp(kind: .baseline, time: time, deviceID: store.state.deviceID),
                    payload: payload)
            store.state.entries[id] = FolderSyncStateStore.Entry(
                item: item, localVersion: SyncVersion.of(payload), isApplied: true, isFromJoin: true)
            return item
        } + known
    }

    private func merge(_ theirs: [FolderSyncItem], into source: any FolderSyncSource, local: [String: Data]?)
    {
        var entries = store.state.entries
        var versions = theirs + entries.values.map(\.item).filter { $0.source == source.id }
        var winners = source.merge(versions)
        while true {
            let restored = winners.values.compactMap { restoration(of: $0, from: versions, in: &entries) }
            guard !restored.isEmpty else { break }
            versions += restored
            winners = source.merge(versions)
        }
        for (id, winner) in winners {
            var entry =
                entries[id]
                ?? FolderSyncStateStore.Entry(
                    item: winner, localVersion: nil, isApplied: false, isFromJoin: false)
            if let local, local[id.key] == winner.payload {
                entry.isApplied = true
            } else if entry.item.payload != winner.payload {
                entry.isApplied = false
            }
            entry.item = winner
            if winner.payload == nil { entry.isFromJoin = false }
            entries[id] = entry
        }
        store.state.entries = entries
    }

    /// An item that was here when its source joined, if `winner` deletes it from before that. Once
    /// only: deleted again as a copy, it would otherwise come back on every sync.
    private func restoration(
        of winner: FolderSyncItem, from versions: [FolderSyncItem],
        in entries: inout [FolderSyncItem.ID: FolderSyncStateStore.Entry]
    ) -> FolderSyncItem? {
        guard winner.payload == nil, let entry = entries[winner.id], entry.isFromJoin,
            let joined = store.state.joined[winner.source], winner.stamp.time < joined,
            // The newest content anyone still has, so the order files are read in doesn't matter.
            var item = FolderSyncItem.latest(versions.filter { $0.id == winner.id && $0.payload != nil })[
                winner.id]
        else { return nil }
        entries[winner.id]?.isFromJoin = false
        item.stamp = winner.stamp.restored(by: store.state.deviceID)
        return item
    }

    // MARK: Applying

    /// Never suspends from reading the local content to reading back what was applied, so no change
    /// the user makes can fall in between.
    private func apply(to source: any FolderSyncSource) async {
        guard let local = await source.snapshot() else { return }
        if record(local, of: source, at: now()) { merge([], into: source, local: local) }
        let entries = store.state.entries.values.filter { $0.item.source == source.id }
        let pending = Set(entries.filter { !$0.isApplied }.map(\.item.key).filter(source.canHold))
        let refused = await source.apply(entries.map(\.item), pending: pending)
        guard !pending.isEmpty || !refused.isEmpty, let result = await source.snapshot() else { return }
        for var entry in entries {
            let key = entry.item.key
            // Only what applying changed: an item left alone keeps the version it had.
            if result[key] != local[key] { entry.localVersion = result[key].map(SyncVersion.of) }
            if refused.contains(key) {
                entry.isApplied = result[key] == entry.item.payload
            } else if pending.contains(key) {
                entry.isApplied = true
            }
            store.state.entries[entry.item.id] = entry
        }
    }
}
