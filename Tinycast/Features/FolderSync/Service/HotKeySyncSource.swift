import Foundation

/// A synced hotkey this Mac can't use: `owner` has a binding that rules it out, or is a synced item
/// with a later claim to one.
struct HotKeyConflict: Codable, Hashable, Sendable {
    let action: HotKeyAction
    let binding: HotKeyBinding
    let owner: HotKeyAction
}

/// The hotkeys of quicklinks and quick actions, by entry ID. The user settles conflicts, not Tinycast.
@MainActor
final class HotKeySyncSource: FolderSyncSource {
    private struct Wanted {
        let key: String
        let action: HotKeyAction
        let binding: HotKeyBinding
    }

    let id = FolderSyncSourceID.hotKeys
    let clearsOtherItems = true
    /// Every conflict the last sync found, or nil until one has looked.
    private(set) var conflicts: [HotKeyConflict]?
    private let hotKeys: HotKeyManager
    private let owners: FolderSyncOwners

    init(hotKeys: HotKeyManager, owners: FolderSyncOwners) {
        self.hotKeys = hotKeys
        self.owners = owners
    }

    func observe() {
        _ = hotKeys.revision
        owners.observe()
    }

    func snapshot() async -> [String: Data]? {
        guard owners.isAvailable else { return nil }
        let actions =
            hotKeys.boundQuicklinkIDs.map { HotKeyAction.quicklink(id: $0) }
            + hotKeys.boundQuickActionIDs.map { HotKeyAction.quickAction(id: $0) }
        var payloads: [String: Data] = [:]
        for action in actions {
            guard let key = action.entryID, owners.contains(key) else { continue }
            payloads[key] = hotKeys.binding(for: action).flatMap(SyncPayload.encode)
        }
        return payloads
    }

    func canHold(_ key: String) -> Bool { owners.contains(key) }

    /// Weighs every winner each time: a conflict can come or go without any of them changing.
    func apply(_ winners: [FolderSyncItem], pending: Set<String>) async -> Set<String> {
        var targets: [HotKeyAction: HotKeyBinding?] = [:]
        var wanted: [Wanted] = []
        for item in winners.sorted(by: Self.isPreferred) where owners.contains(item.key) {
            guard let action = HotKeyAction(entryID: item.key) else { continue }
            if let payload = item.payload {
                guard let binding = SyncPayload.decode(HotKeyBinding.self, from: payload) else { continue }
                wanted.append(Wanted(key: item.key, action: action, binding: binding))
            } else if pending.contains(item.key) {
                targets[action] = .some(nil)
            }
        }

        // Among synced items first, without this Mac's own bindings, so every Mac agrees who gets one.
        var granted: [Wanted] = []
        var blocked: [Wanted] = []
        var refused: Set<String> = []
        var conflicts: [HotKeyConflict] = []
        defer { self.conflicts = conflicts }
        func refuse(_ item: Wanted, for owner: HotKeyAction) {
            refused.insert(item.key)
            conflicts.append(HotKeyConflict(action: item.action, binding: item.binding, owner: owner))
        }
        for item in wanted {
            if let rival = (granted + blocked).first(where: { $0.binding.conflicts(with: item.binding) }) {
                targets[item.action] = .some(nil)
                refuse(item, for: rival.action)
            } else if let owner = hotKeys.conflictingAction(
                with: item.binding, for: item.action, excluding: Self.isSynced)
            {
                blocked.append(item)
                refuse(item, for: owner)
            } else {
                granted.append(item)
                targets[item.action] = item.binding
            }
        }
        // A blocked item keeps what it has here, unless that now belongs to another one.
        for item in blocked {
            guard let current = hotKeys.binding(for: item.action),
                granted.contains(where: { $0.binding.conflicts(with: current) })
            else { continue }
            targets[item.action] = .some(nil)
        }

        let changes = targets.filter { hotKeys.binding(for: $0.key) != $0.value }
        // Cleared first: a chord that moves is never registered twice.
        for action in changes.keys where hotKeys.binding(for: action) != nil {
            hotKeys.setBinding(nil, for: action)
        }
        for (action, binding) in changes {
            if let binding { hotKeys.setBinding(binding, for: action) }
        }
        return refused
    }

    private static func isPreferred(_ lhs: FolderSyncItem, _ rhs: FolderSyncItem) -> Bool {
        lhs.stamp == rhs.stamp ? lhs.key < rhs.key : lhs.stamp > rhs.stamp
    }

    private static func isSynced(_ action: HotKeyAction) -> Bool {
        switch action {
        case .quicklink, .quickAction: true
        default: false
        }
    }
}
