import Foundation

/// A synced hotkey this Mac can't use: `owner` has a binding that rules it out, or is a synced item
/// with a later claim to one.
struct HotKeyConflict: Codable, Hashable, Sendable {
    let action: HotKeyAction
    let binding: HotKeyBinding
    let owner: HotKeyAction
}

/// The hotkeys of the items every Mac can have. The user settles conflicts, not Tinycast.
@MainActor
final class HotKeySyncSource: FolderSyncSource {
    private struct Wanted {
        let key: String
        let action: HotKeyAction
        let binding: HotKeyBinding
    }

    let id = FolderSyncSourceID.hotKeys
    let clearsOtherItems = true
    var isWidened: Bool { owners.settingsItems != nil }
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
        // Follows its setting only later, and changes what conflicts.
        if isWidened { _ = hotKeys.dictationHoldToTalk }
        owners.observe()
    }

    func refreshOwners() { owners.refresh() }

    func snapshot() async -> [String: Data]? {
        guard owners.isAvailable else { return nil }
        var payloads: [String: Data] = [:]
        for action in hotKeys.boundActions where owners.contains(action) {
            payloads[Self.key(for: action)] = hotKeys.binding(for: action).flatMap(SyncPayload.encode)
        }
        return payloads
    }

    func canHold(_ key: String) -> Bool { Self.action(for: key).map(owners.contains) ?? false }

    func ownerKind(of key: String) -> FolderSyncOwners.Kind? { Self.action(for: key).flatMap(owners.kind) }

    /// Its entry ID, or its defaults key where no entry ID names it, as for apps.
    static func key(for action: HotKeyAction) -> String { action.entryID ?? action.defaultsKey }

    private static func action(for key: String) -> HotKeyAction? {
        for action in [HotKeyAction.togglePalette, .dictation] where key == action.defaultsKey {
            return action
        }
        for make in [HotKeyAction.app, HotKeyAction.settingsPane] {
            let prefix = make("").defaultsKey
            if key.hasPrefix(prefix), key != prefix { return make(String(key.dropFirst(prefix.count))) }
        }
        return HotKeyAction(entryID: key)
    }

    /// Weighs every winner each time: a conflict can come or go without any of them changing.
    func apply(_ winners: [FolderSyncItem], pending: Set<String>) async -> Set<String> {
        var targets: [HotKeyAction: HotKeyBinding?] = [:]
        var wanted: [Wanted] = []
        for item in winners.sorted(by: Self.isPreferred) {
            guard let action = Self.action(for: item.key), owners.contains(action) else { continue }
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
            if let rival = (granted + blocked).first(where: {
                hotKeys.conflicts(item.binding, for: item.action, with: $0.binding, for: $0.action)
            }) {
                targets[item.action] = .some(nil)
                refuse(item, for: rival.action)
            } else if let owner = hotKeys.conflictingAction(
                with: item.binding, for: item.action, excluding: owners.contains)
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
                granted.contains(where: {
                    hotKeys.conflicts(current, for: item.action, with: $0.binding, for: $0.action)
                })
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
}
