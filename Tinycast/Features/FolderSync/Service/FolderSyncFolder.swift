import Foundation
import OSLog

/// The folder the user chose. Tinycast keeps to a subfolder named after its bundle identifier.
struct FolderSyncFolder: Sendable {
    enum Failure: Error {
        case missing
        case inaccessible
    }

    struct Contents: Sendable {
        var others: [FolderSyncDocument] = []
        /// This Mac's own file as it is now, whoever last touched it.
        var own: Data?
        /// The Macs whose files a newer Tinycast wrote.
        var newerMacs: [String] = []
    }

    private static let logger = Logger(subsystem: "com.tinycast", category: "FolderSync")

    let url: URL
    private let directory: URL

    init(url: URL, bundleID: String = Bundle.main.bundleIdentifier ?? "com.abueammar.tinycast") {
        self.url = url
        directory = url.appending(path: bundleID, directoryHint: .isDirectory)
    }

    /// Reads every Mac's file; one that isn't valid, or not all there yet, waits for the next read.
    @concurrent
    func read(deviceID: String) async throws(Failure) -> Contents {
        try checkFolder()
        var contents = Contents()
        guard FileManager.default.fileExists(atPath: directory.path) else { return contents }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            throw .inaccessible
        }
        let ownName = FolderSyncDocument.fileName(for: deviceID)
        for name in names.sorted() {
            // A sync tool keeps files of its own here, of any size.
            guard FolderSyncDocument.isFileName(name),
                let data = try? Data(contentsOf: directory.appending(path: name))
            else { continue }
            if name == ownName {
                contents.own = data
                continue
            }
            switch FolderSyncDocument.read(data, fileName: name) {
            case .document(let document): contents.others.append(document)
            case .needsUpdate(let deviceName): contents.newerMacs.append(deviceName)
            case .unreadable: break
            }
        }
        return contents
    }

    /// Replaces this Mac's file, unless `current` already says the same.
    @concurrent
    func publish(_ document: FolderSyncDocument, replacing current: Data?) async throws(Failure) {
        do {
            let data = try document.encoded()
            guard data != current else { return }
            // Only the subfolder is ever created: a missing synced folder has to stay missing.
            if !FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            }
            try data.write(to: directory.appending(path: document.fileName), options: .atomic)
        } catch {
            Self.logger.error("Publishing failed: \(String(describing: error), privacy: .public)")
            try checkFolder()
            throw .inaccessible
        }
    }

    private func checkFolder() throws(Failure) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { throw .missing }
    }
}
