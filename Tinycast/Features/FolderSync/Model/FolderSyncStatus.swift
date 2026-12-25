import Foundation

/// How the last sync ended.
enum FolderSyncStatus: Codable, Equatable, Sendable {
    /// `newerMacs` names the Macs whose files need a newer Tinycast to read.
    case synced(at: Date, newerMacs: [String])
    /// The synced folder isn't there. Changes are still recorded, and published once it is back.
    case paused
    /// The synced folder or this Mac's own state can't be read or written.
    case unwritable
}
