import Foundation
import IOKit
import OSLog

/// What this Mac knows about every synced item. Its published file is made from this, and read back only
/// until a source joins.
@MainActor
final class FolderSyncStateStore {
    struct Entry: Codable, Equatable, Sendable {
        var item: FolderSyncItem
        /// The local content as last read; a different one means the user changed it.
        var localVersion: String?
        /// The source took `item`'s content, even if it reads back differently.
        var isApplied: Bool
        /// Here when the source joined and unchanged since, so a deletion from before then is undone once.
        var isFromJoin: Bool
        /// Its app or settings pane isn't on this Mac, so what is here once that returns is no edit.
        var isAbsent = false
    }

    struct State: Equatable, Sendable {
        var deviceID = UUID().uuidString
        var hardwareID: String?
        var folder: String?
        /// When each source joined, in milliseconds since 1970.
        var joined: [FolderSyncSourceID: Int64] = [:]
        /// The sources that have recorded what settings.json names, which earlier versions left out.
        var widened: Set<FolderSyncSourceID> = []
        /// The last regular quit, until the next sync has dated the changes made before it.
        var endedAt: Date?
        /// On disk while a sync applies; still there at launch, that sync never got to save the outcome.
        var isApplying = false
        /// The conflicts the user has been told about, so a relaunch doesn't repeat them.
        var announcedConflicts: Set<HotKeyConflict> = []
        var entries: [FolderSyncItem.ID: Entry] = [:]
    }

    private nonisolated static let logger = Logger(subsystem: "com.tinycast", category: "FolderSync")

    var state: State
    private var savedState: State?
    /// Whether the last write asked for marks a sync that is applying.
    private var isMarkedApplying = false
    /// Tells a write that ends late that a newer one has replaced it.
    private var writeCount = 0
    private let directory: URL
    /// Keeps writes in order, so the one made at quit is the last.
    private let writes = DispatchQueue(label: "com.tinycast.foldersync.state")

    /// Reads the state off the main actor, as it holds every synced item.
    static func open(
        directory: URL = AppPaths.applicationSupport().appending(
            path: "FolderSync", directoryHint: .isDirectory),
        hardwareID: String? = FolderSyncStateStore.hardwareID()
    ) async -> FolderSyncStateStore {
        FolderSyncStateStore(
            directory: directory, stored: await read(from: directory), hardwareID: hardwareID)
    }

    private init(directory: URL, stored: State?, hardwareID: String?) {
        self.directory = directory
        if let stored, stored.hardwareID == hardwareID || stored.hardwareID == nil || hardwareID == nil {
            state = stored
            savedState = stored
            if let hardwareID { state.hardwareID = hardwareID }
        } else {
            // Unreadable, or moved here from another Mac that still writes under the old identifier.
            state = State(hardwareID: hardwareID)
        }
    }

    var hasChanges: Bool { state != savedState }

    /// Forgets everything but which Mac this is.
    func reset() {
        state = State(deviceID: state.deviceID, hardwareID: state.hardwareID)
    }

    /// Returns whether the state is on disk; an unchanged one isn't written again. `isApplying` marks only
    /// the file: a quit before anything is applied writes over it, and leaves no mark.
    func save(isApplying: Bool = false) async -> Bool {
        var saving = state
        if isApplying { saving.isApplying = true }
        isMarkedApplying = saving.isApplying
        guard saving != savedState else { return true }
        writeCount += 1
        let count = writeCount
        let isSaved = await withCheckedContinuation { continuation in
            writes.async { [directory, saving] in
                continuation.resume(returning: Self.write(saving, to: directory))
            }
        }
        if isSaved, count == writeCount { savedState = saving }
        // Without the mark on disk, the sync goes no further.
        if !isSaved { isMarkedApplying = false }
        return isSaved
    }

    /// For what a crash before the next save must not lose. Blocks, and leaves the mark of a sync that is
    /// applying in place.
    func saveAtOnce() {
        var saving = state
        saving.isApplying = saving.isApplying || isMarkedApplying
        guard saving != savedState else { return }
        writeCount += 1
        savedState = writes.sync { Self.write(saving, to: directory) } ? saving : nil
    }

    /// Changes found at the next launch were made before now, or before an earlier quit no sync has used
    /// yet. Blocks, as the process is about to end.
    func recordQuit(at date: Date) {
        state.endedAt = state.endedAt ?? date
        let saving = state
        writeCount += 1
        if writes.sync(execute: { Self.write(saving, to: directory) }) { savedState = saving }
    }

    static func hardwareID() -> String? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(
            service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
    }

    @concurrent
    private static func read(from directory: URL) async -> State? {
        guard let data = try? Data(contentsOf: file(in: directory)) else { return nil }
        return try? JSONDecoder().decode(State.self, from: data)
    }

    private nonisolated static func file(in directory: URL) -> URL {
        directory.appending(path: "state.json", directoryHint: .notDirectory)
    }

    private nonisolated static func write(_ state: State, to directory: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let url = file(in: directory)
            try JSONEncoder().encode(state).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            logger.error("Saving the state failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }
}

extension FolderSyncStateStore.Entry {
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        item = try container.decode(FolderSyncItem.self, forKey: .item)
        localVersion = try container.decodeIfPresent(String.self, forKey: .localVersion)
        isApplied = try container.decode(Bool.self, forKey: .isApplied)
        isFromJoin = try container.decode(Bool.self, forKey: .isFromJoin)
        // Missing in the state of an earlier version, which must not cost the rest of it.
        isAbsent = try container.decodeIfPresent(Bool.self, forKey: .isAbsent) ?? false
    }
}

extension FolderSyncStateStore.State: Codable {
    private enum CodingKeys: String, CodingKey {
        case deviceID, hardwareID, folder, joined, widened, endedAt, isApplying, announcedConflicts, entries
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try container.decode(String.self, forKey: .deviceID)
        hardwareID = try container.decodeIfPresent(String.self, forKey: .hardwareID)
        folder = try container.decodeIfPresent(String.self, forKey: .folder)
        joined = try container.decode([FolderSyncSourceID: Int64].self, forKey: .joined)
        widened = try container.decodeIfPresent(Set<FolderSyncSourceID>.self, forKey: .widened) ?? []
        endedAt = try container.decodeIfPresent(Date.self, forKey: .endedAt)
        isApplying = try container.decode(Bool.self, forKey: .isApplying)
        // Unreadable, these cost a repeated message, never the rest of the state.
        announcedConflicts =
            (try? container.decode(Set<HotKeyConflict>.self, forKey: .announcedConflicts)) ?? []
        let stored = try container.decode([FolderSyncStateStore.Entry].self, forKey: .entries)
        entries = Dictionary(stored.map { ($0.item.id, $0) }) { first, _ in first }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(deviceID, forKey: .deviceID)
        try container.encodeIfPresent(hardwareID, forKey: .hardwareID)
        try container.encodeIfPresent(folder, forKey: .folder)
        try container.encode(joined, forKey: .joined)
        try container.encode(widened, forKey: .widened)
        try container.encodeIfPresent(endedAt, forKey: .endedAt)
        try container.encode(isApplying, forKey: .isApplying)
        try container.encode(announcedConflicts, forKey: .announcedConflicts)
        try container.encode(Array(entries.values), forKey: .entries)
    }
}
