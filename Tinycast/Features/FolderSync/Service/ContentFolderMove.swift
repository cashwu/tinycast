import CryptoKit
import Darwin
import Foundation
import OSLog

/// Brings one kind of content into the synced folder, and clears up after it. It blocks on files, so it
/// runs off the main actor; which folder is in use is for the caller to change in between.
struct ContentFolderMove: Sendable {
    typealias TrashOperation = @Sendable (URL) throws -> Void

    enum Failure: Error {
        /// The synced folder isn't there, or can't be used for now.
        case folderMissing
        /// The place in the synced folder is a link that leads out of it.
        case linkedOutside
        /// Some files couldn't be brought in or cleared up.
        case unfinished
    }

    /// Written before the first file, so that a move cut short is continued instead of made again.
    struct Journal: Codable, Equatable, Sendable {
        struct Copy: Codable, Equatable, Sendable {
            /// The file's name in the synced folder.
            var name: String
            /// The content brought in, or about to be.
            var version: String
            /// Whether the move made the file, rather than finding the same one there.
            var isCreated: Bool
            /// What the file holds until this content takes its place.
            var replacing: String?
            var isDone = false
        }

        var source: String
        var destination: String
        /// By the file's name in the source.
        var copies: [String: Copy] = [:]

        /// The new name of each file brought in, by its old one.
        var names: [String: String] { copies.filter(\.value.isDone).mapValues(\.name) }
    }

    private static let logger = Logger(subsystem: "com.tinycast", category: "FolderSync")
    /// Stands for content that is the same whatever it is, where the source couldn't be read.
    private static let unknownVersion = ""

    let kind: ContentFolderKind
    let source: URL
    /// The synced folder, and `place(of:in:)` it.
    let folder: URL
    let destination: URL
    /// The app's own folder, whose files go to the Trash once they are in the synced folder.
    let isDefaultSource: Bool
    let journalFile: URL
    let trash: TrashOperation

    static func journalFile(of kind: ContentFolderKind, applicationSupport: URL) -> URL {
        applicationSupport.appending(path: "FolderSync", directoryHint: .isDirectory)
            .appending(path: "\(kind.rawValue)-move.json", directoryHint: .notDirectory)
    }

    static func journal(at file: URL) -> Journal? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Journal.self, from: $0) }
    }

    // MARK: Steps

    /// Copies what the source holds; throws unless every file made it. Nothing existing is replaced.
    func bring() throws -> Journal {
        try openDestination()
        var journal = storedJournal()
        if try sourceExists() {
            try copyAll(into: &journal, isInUse: false)
        } else {
            // A renamed synced folder has the same files, so they keep what belongs to them.
            for name in try Self.documents(in: destination) where journal.copies[name] == nil {
                journal.copies[name] = Journal.Copy(
                    name: name, version: Self.unknownVersion, isCreated: false, isDone: true)
            }
        }
        try save(journal)
        return journal
    }

    /// Catches what changed in the source until the switch, then empties it if it is the app's own.
    /// Nil while there is still a source to wait for.
    func finish() throws -> Journal? {
        try openDestination()
        var journal = storedJournal()
        guard try sourceExists() else { return isDefaultSource ? journal : nil }
        try copyAll(into: &journal, isInUse: true)
        guard isDefaultSource, !Self.isSame(source, destination),
            !Self.isInside(source, destination), !Self.isInside(destination, source)
        else { return journal }
        var isClear = true
        for (name, copy) in journal.copies where copy.isDone {
            isClear = clear(name, copiedAs: copy) && isClear
        }
        guard isClear else { throw Failure.unfinished }
        return journal
    }

    func removeJournal() { try? FileManager.default.removeItem(at: journalFile) }

    // MARK: Folders

    /// The folder first: a path whose end doesn't exist yet keeps the links before it.
    static func place(of kind: ContentFolderKind, in folder: URL) -> URL {
        folder.resolvingSymlinksInPath()
            .appending(path: kind.folderName, directoryHint: .isDirectory).resolvingSymlinksInPath()
    }

    private func openDestination() throws {
        guard Self.isFolder(folder), access(folder.path, R_OK | W_OK | X_OK) == 0 else {
            throw Failure.folderMissing
        }
        let place = Self.place(of: kind, in: folder)
        // Another place than when the move began, as with a link that was broken then.
        guard place.path == destination.path else { throw Failure.folderMissing }
        guard place.deletingLastPathComponent().path == folder.resolvingSymlinksInPath().path else {
            throw Failure.linkedOutside
        }
        guard !Self.isFolder(place) else { return }
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false)
    }

    /// False only when it is known not to be there; one that can't be looked at is a failure.
    private func sourceExists() throws -> Bool {
        var status = stat()
        if stat(source.path, &status) == 0 { return true }
        guard errno == ENOENT || errno == ENOTDIR else { throw Failure.unfinished }
        return false
    }

    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    /// By file, not by path: a volume mounted twice has two paths that nothing resolves.
    private static func isSame(_ first: URL, _ second: URL) -> Bool {
        var one = stat()
        var other = stat()
        return stat(first.path, &one) == 0 && stat(second.path, &other) == 0
            && one.st_dev == other.st_dev && one.st_ino == other.st_ino
    }

    private static func isInside(_ inner: URL, _ outer: URL) -> Bool {
        var folder = inner.resolvingSymlinksInPath()
        while folder.path != "/" {
            folder = folder.deletingLastPathComponent()
            if isSame(folder, outer) { return true }
        }
        return false
    }

    /// The files the app would list, apart from links.
    private static func documents(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles
        )
        .filter {
            $0.pathExtension.lowercased() == "md"
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        .map(\.lastPathComponent).sorted()
    }

    // MARK: Journal

    /// Whatever an earlier move between the same two folders got done.
    private func storedJournal() -> Journal {
        if let stored = Self.journal(at: journalFile), stored.source == source.path,
            stored.destination == destination.path
        {
            return stored
        }
        return Journal(source: source.path, destination: destination.path)
    }

    private func save(_ journal: Journal) throws {
        guard Self.journal(at: journalFile) != journal else { return }
        try FileManager.default.createDirectory(
            at: journalFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(journal).write(to: journalFile, options: .atomic)
    }

    // MARK: Copying

    /// `isInUse` tells that the app already works in the destination, where a file that is gone was deleted.
    private func copyAll(into journal: inout Journal, isInUse: Bool) throws {
        var names = Names(try FileManager.default.contentsOfDirectory(atPath: destination.path))
        var failures = 0
        var unplaced: [(name: String, version: String)] = []
        let originals = try Self.documents(in: source)
        for name in originals {
            guard let version = Self.version(of: source.appending(path: name)) else {
                failures += 1
                continue
            }
            if let copy = journal.copies[name] {
                if let updated = continued(copy, version: version, names: names, isInUse: isInUse) {
                    journal.copies[name] = updated
                    continue
                }
                journal.copies[name] = nil
            }
            unplaced.append((name, version))
        }
        // What was deleted or renamed before its turn came is no longer waited for.
        journal.copies = journal.copies.filter { $0.value.isDone || originals.contains($0.key) }
        for copy in journal.copies.values { names.claim(copy.name) }
        // Those that can keep their name come first, so no other file takes it.
        for keepsName in [true, false] {
            unplaced.removeAll { file in
                guard let copy = placed(file.name, version: file.version, names: names, keepsName: keepsName)
                else { return false }
                names.claim(copy.name)
                journal.copies[file.name] = copy
                return true
            }
        }
        try save(journal)
        for (name, copy) in journal.copies where !copy.isDone {
            do {
                try write(name, as: copy)
                journal.copies[name]?.isDone = true
                journal.copies[name]?.replacing = nil
            } catch {
                Self.logger.error("A file couldn't be brought in: \(error, privacy: .public)")
                failures += 1
            }
        }
        try save(journal)
        guard failures == 0 else { throw Failure.unfinished }
    }

    /// What is left to do for a file brought in before; nil when it needs a new place.
    private func continued(
        _ copy: Journal.Copy, version: String, names: Names, isInUse: Bool
    ) -> Journal.Copy? {
        let file = destination.appending(path: copy.name)
        let exists = names.contains(copy.name)
        let current = Self.version(of: file)
        var copy = copy
        if copy.version == version {
            if copy.isDone { return exists || isInUse ? copy : nil }
            if current == version {
                copy.isDone = true
                copy.replacing = nil
                return copy
            }
            return !exists || (current != nil && current == copy.replacing) ? copy : nil
        }
        // The source changed since. Only a copy nobody else has touched may follow it.
        guard copy.isCreated, exists, let current else { return nil }
        guard current == copy.replacing || current == copy.version else { return nil }
        copy.replacing = current
        copy.version = version
        copy.isDone = false
        return copy
    }

    /// Where a file goes: a free name, or a file that is there already and the same.
    private func placed(_ name: String, version: String, names: Names, keepsName: Bool) -> Journal.Copy? {
        var number = 2
        var candidate = keepsName ? name : kind.alternative(to: name, number)
        while true {
            if !names.isClaimed(candidate) {
                guard let existing = names.existing(candidate) else {
                    return Journal.Copy(name: candidate, version: version, isCreated: true)
                }
                if Self.version(of: destination.appending(path: existing)) == version {
                    return Journal.Copy(name: existing, version: version, isCreated: false, isDone: true)
                }
            }
            guard !keepsName else { return nil }
            number += 1
            candidate = kind.alternative(to: name, number)
        }
    }

    private func write(_ name: String, as copy: Journal.Copy) throws {
        let original = source.appending(path: name)
        let attributes = try FileManager.default.attributesOfItem(atPath: original.path)
        let data = try Data(contentsOf: original)
        // Changed since it was read a moment ago; the next try starts from what it is by then.
        guard SyncVersion.of(data) == copy.version else { throw Failure.unfinished }
        let file = destination.appending(path: copy.name)
        let temporary = destination.appending(path: ".\(copy.name).\(UUID().uuidString).tmp")
        do {
            try data.write(to: temporary, options: .withoutOverwriting)
            // An original may go to the Trash on the strength of this copy.
            let handle = try FileHandle(forWritingTo: temporary)
            try handle.synchronize()
            try handle.close()
            try FileManager.default.setAttributes(
                attributes.filter { $0.key == .modificationDate || $0.key == .creationDate },
                ofItemAtPath: temporary.path)
            guard Self.version(of: temporary) == copy.version else { throw Failure.unfinished }
            if let replacing = copy.replacing {
                guard Self.version(of: file) == replacing, rename(temporary.path, file.path) == 0 else {
                    throw Failure.unfinished
                }
            } else {
                try FileManager.default.moveItem(at: temporary, to: file)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    // MARK: Clearing up

    /// Whether the original needs no more attention: it is gone, or stays because it differs.
    private func clear(_ name: String, copiedAs copy: Journal.Copy) -> Bool {
        let original = source.appending(path: name)
        var coordinationError: NSError?
        var isClear = false
        NSFileCoordinator(filePresenter: nil).coordinate(
            writingItemAt: original, options: .forDeleting, error: &coordinationError
        ) { original in
            guard Self.version(of: original) == copy.version,
                Self.version(of: destination.appending(path: copy.name)) == copy.version
            else {
                isClear = true
                return
            }
            do {
                try trash(original)
                isClear = true
            } catch {
                Self.logger.error("An original couldn't be moved to the Trash: \(error, privacy: .public)")
            }
        }
        return isClear
    }

    /// Nil unless it is a file of its own that can be read.
    private static func version(of file: URL) -> String? {
        var status = stat()
        guard lstat(file.path, &status) == 0, status.st_mode & S_IFMT == S_IFREG else { return nil }
        return (try? Data(contentsOf: file)).map(SyncVersion.of)
    }
}

/// The names in a folder, and those about to be used there. Case never tells two apart, whether or not
/// the volume would.
private struct Names {
    private var files: [String: String]
    private var claimed: Set<String> = []

    init(_ names: [String]) {
        files = Dictionary(names.map { (Self.folded($0), $0) }, uniquingKeysWith: { first, _ in first })
    }

    func existing(_ name: String) -> String? { files[Self.folded(name)] }
    func contains(_ name: String) -> Bool { existing(name) != nil }
    func isClaimed(_ name: String) -> Bool { claimed.contains(Self.folded(name)) }
    mutating func claim(_ name: String) { claimed.insert(Self.folded(name)) }

    private static func folded(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }
}
