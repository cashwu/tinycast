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
    fileprivate let directory: URL

    init(url: URL, bundleID: String = Bundle.main.bundleIdentifier ?? "com.abueammar.tinycast") {
        self.url = url
        directory = url.appending(path: bundleID, directoryHint: .isDirectory)
    }

    /// Whether this Mac may read and write what a sync would, checked before the folder is chosen.
    var isAccessible: Bool {
        func canUse(_ folder: URL) -> Bool { access(folder.path, R_OK | W_OK | X_OK) == 0 }
        return canUse(url) && (canUse(directory) || !FileManager.default.fileExists(atPath: directory.path))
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

extension FolderSyncFolder {
    /// Watches the folder, Tinycast's own subfolder and every Mac's file: a sync tool may replace a file
    /// or write into it. While the folder is missing, looks for it every second.
    actor Monitor {
        /// Which folder is at the path; another one can take its place.
        private struct Identity: Equatable {
            let device: dev_t
            let inode: ino_t

            init(_ info: stat) {
                device = info.st_dev
                inode = info.st_ino
            }

            /// Nil unless a folder is there, as for a sync.
            init?(folder url: URL) {
                var info = stat()
                guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
                self.init(info)
            }
        }

        private final class Watch {
            let identity: Identity
            private let source: any DispatchSourceFileSystemObject

            init?(_ url: URL, onEvent: @escaping @Sendable () -> Void) {
                let descriptor = Darwin.open(url.path, O_EVTONLY)
                guard descriptor >= 0 else { return nil }
                var info = stat()
                fstat(descriptor, &info)
                identity = Identity(info)
                source = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .revoke],
                    queue: .global(qos: .utility))
                source.setEventHandler(handler: onEvent)
                source.setCancelHandler { Darwin.close(descriptor) }
                source.resume()
            }

            deinit { source.cancel() }
        }

        private static let retryDelay: Duration = .seconds(1)

        private let folder: FolderSyncFolder
        private let onChange: @Sendable () -> Void
        private var watches: [Watch] = []
        private var retry: Task<Void, Never>?

        init(_ folder: FolderSyncFolder, onChange: @escaping @Sendable () -> Void) {
            self.folder = folder
            self.onChange = onChange
        }

        deinit { retry?.cancel() }

        /// Starts watching. Returns whether the folder is there.
        @discardableResult
        func start() -> Bool {
            let onEvent: @Sendable () -> Void = { [weak self] in
                Task { await self?.didChange() }
            }
            guard Identity(folder: folder.url) != nil, let root = Watch(folder.url, onEvent: onEvent) else {
                watches = []
                scheduleRetry()
                return false
            }
            // Watched before it is listed, so a file that comes in between is still told of.
            let directory = Watch(folder.directory, onEvent: onEvent)
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.directory.path)) ?? []
            let files = names.filter(FolderSyncDocument.isFileName)
                .map { folder.directory.appending(path: $0) }
            watches = ([root, directory] + files.map { Watch($0, onEvent: onEvent) }).compactMap(\.self)
            return true
        }

        /// Finds a folder that came, went or was replaced without an event, as when its parent moves.
        /// Otherwise the watches stay, as an event may be on its way. Returns whether the folder is there.
        @discardableResult
        func check() -> Bool {
            guard let identity = Identity(folder: folder.url), identity == watches.first?.identity else {
                let hadFolder = !watches.isEmpty
                let hasFolder = start()
                if hadFolder || hasFolder { onChange() }
                return hasFolder
            }
            return true
        }

        /// Watches anew, as files may have come or been replaced; a sync that follows reads them all.
        private func didChange() {
            start()
            onChange()
        }

        private func scheduleRetry() {
            guard retry == nil else { return }
            retry = Task { [weak self] in
                guard (try? await Task.sleep(for: Self.retryDelay)) != nil else { return }
                await self?.retryNow()
            }
        }

        private func retryNow() {
            retry = nil
            check()
        }
    }
}
