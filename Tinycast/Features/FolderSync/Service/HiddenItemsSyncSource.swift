import Foundation

/// The apps, settings panes, system actions and built-in commands switched off in the launcher, by
/// launcher key. Only a hidden one is an item, so showing it again is a deletion.
@MainActor
final class HiddenItemsSyncSource: FolderSyncSource {
    let id = FolderSyncSourceID.hiddenItems
    private let visibility: VisibilityStore
    private let owners: FolderSyncOwners

    init(visibility: VisibilityStore, owners: FolderSyncOwners) {
        self.visibility = visibility
        self.owners = owners
    }

    func observe() {
        _ = visibility.revision
        owners.observe()
    }

    func refreshOwners() { owners.refresh() }

    func snapshot() async -> [String: Data]? {
        guard let hidden = SyncPayload.encode(true) else { return nil }
        return Dictionary(
            uniqueKeysWithValues: visibility.hiddenItemKeys.filter(canHold).map { ($0, hidden) })
    }

    func canHold(_ key: String) -> Bool {
        owners.syncsVisibility(ofEntry: key) && owners.contains(entry: key)
    }

    func ownerKind(of key: String) -> FolderSyncOwners.Kind? { owners.kind(ofEntry: key) }

    func apply(_ winners: [FolderSyncItem], pending: Set<String>) async -> Set<String> {
        for item in winners where pending.contains(item.key) {
            guard let payload = item.payload else {
                visibility.setItemVisible(true, forKey: item.key)
                continue
            }
            guard SyncPayload.decode(Bool.self, from: payload) == true else { continue }
            visibility.setItemVisible(false, forKey: item.key)
        }
        return []
    }
}
