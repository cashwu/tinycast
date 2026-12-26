import Foundation

/// The aliases of the items every Mac can have, by launcher key.
@MainActor
final class AliasSyncSource: FolderSyncSource {
    let id = FolderSyncSourceID.aliases
    private let aliases: AliasStore
    private let owners: FolderSyncOwners

    var isWidened: Bool { owners.settingsItems != nil }

    init(aliases: AliasStore, owners: FolderSyncOwners) {
        self.aliases = aliases
        self.owners = owners
    }

    func observe() {
        _ = aliases.revision
        owners.observe()
    }

    func refreshOwners() { owners.refresh() }

    func snapshot() async -> [String: Data]? {
        guard owners.isAvailable else { return nil }
        return aliases.aliases.filter { owners.contains(entry: $0.key) }.compactMapValues(SyncPayload.encode)
    }

    func canHold(_ key: String) -> Bool { owners.contains(entry: key) }

    func ownerKind(of key: String) -> FolderSyncOwners.Kind? { owners.kind(ofEntry: key) }

    func apply(_ winners: [FolderSyncItem], pending: Set<String>) async -> Set<String> {
        for item in winners where pending.contains(item.key) {
            guard let payload = item.payload else {
                aliases.setAlias("", for: item.key)
                continue
            }
            guard let alias = SyncPayload.decode(String.self, from: payload) else { continue }
            aliases.setAlias(alias, for: item.key)
        }
        return []
    }
}
