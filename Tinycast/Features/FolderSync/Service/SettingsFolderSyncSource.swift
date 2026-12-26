import Foundation
import OSLog

/// The settings of settings.json, one item per key, in the words of that file. Hotkeys, aliases and
/// hidden items are left to their own sources, which merge them one by one.
@MainActor
final class SettingsFolderSyncSource: FolderSyncSource {
    private static let logger = Logger(subsystem: "com.tinycast", category: "FolderSync")
    /// Whose records also spell out a shortcut and an alias.
    private static let lists: Set<SettingsFileKey> = [.windowLayouts, .windowRooms, .customWindowSizes]

    let id = FolderSyncSourceID.settings
    let isAlwaysSet = true
    /// In the file's order, so a change to several settings always applies in the same one.
    private let bindings: [SettingsFileBinding]
    private let keys: Set<String>

    init(bindings: SettingsBindingSet) {
        self.bindings = bindings.bindings.filter { Self.syncs($0.key) }
        keys = Set(self.bindings.map(\.key.rawValue))
    }

    /// `SyncSettingScope` has to place every new key, so one that holds shortcuts can't slip in here.
    private static func syncs(_ key: SettingsFileKey) -> Bool {
        switch key {
        // Each Mac's own synced folder decides these, and another Mac's path would lead away from it.
        case .notesFolder, .snippetsFolder: false
        case .hyperKey, .hyperKeyIncludesShift, .hyperKeyQuickPress, .hyperKeySecureInputCompatibility: true
        default: SyncSettingScope.category(of: key) != .hotkeysAndAliases
        }
    }

    func observe() {
        for binding in bindings { _ = binding.read() }
    }

    func snapshot() async -> [String: Data]? {
        Dictionary(
            uniqueKeysWithValues: bindings.map { binding in
                let value = Self.withoutShortcuts(binding.read(), of: binding.key)
                return (binding.key.rawValue, SettingsFileFormat.render([binding.key: value]))
            })
    }

    func canHold(_ key: String) -> Bool { keys.contains(key) }

    func apply(_ winners: [FolderSyncItem], pending: Set<String>) async -> Set<String> {
        let payloads = Dictionary(
            uniqueKeysWithValues: winners.filter { pending.contains($0.key) }.map { ($0.key, $0.payload) })
        var issues: [SettingsFileIssue] = []
        for binding in bindings {
            guard let payload = payloads[binding.key.rawValue] ?? nil else { continue }
            guard let value = (try? SettingsFileFormat.parse(payload))?.values[binding.key] else {
                issues.append(.invalidValue(binding.key))
                continue
            }
            // A field the records leave out keeps what this Mac has.
            issues += binding.write(Self.withoutShortcuts(value, of: binding.key))
        }
        if let summary = SettingsFileIssue.summary(issues) {
            Self.logger.notice("Synced settings kept this Mac's value: \(summary, privacy: .public)")
        }
        return []
    }

    private static func withoutShortcuts(
        _ value: SettingsFileJSON, of key: SettingsFileKey
    ) -> SettingsFileJSON {
        guard lists.contains(key), let records = value.items else { return value }
        return .array(
            records.map { record in
                guard let members = record.members else { return record }
                return .object(members.filter { $0.key != "shortcut" && $0.key != "alias" })
            })
    }
}
