import Foundation

/// Keeps notes and snippets in the synced folder: brings in what is elsewhere, then moves the app over.
/// `notesFolder` and `snippetsFolder` stay the one record of where the files are, so stopping, or an
/// older version, finds them.
@MainActor
final class ContentFolderCoordinator {
    private enum Outcome {
        case done
        /// The folder or a file can't be used for now.
        case retry
        /// The settings changed meanwhile.
        case outdated
    }

    private static let retryDelay: Duration = .seconds(30)
    private static let recheckDelay: Duration = .milliseconds(200)

    /// While files are still coming in, a snippet missing from the folder hasn't been deleted.
    private(set) var keepsSnippetShortcuts = false

    private let settings: AppSettings
    private let notes: NotesStore
    private let snippets: SnippetsStore
    private let records: SnippetRecordMove
    private let applicationSupport: URL
    private let trash: ContentFolderMove.TrashOperation
    private let showMessage: (String) -> Void
    private let wait: (Duration) async throws -> Void

    private var needsRun = false
    private var runTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    /// Whose failure the user has been told about, so that trying again doesn't repeat it.
    private var reportedFolder: URL?

    init(
        settings: AppSettings, notes: NotesStore, snippets: SnippetsStore, records: SnippetRecordMove,
        applicationSupport: URL, trash: @escaping ContentFolderMove.TrashOperation,
        showMessage: @escaping (String) -> Void,
        wait: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.settings = settings
        self.notes = notes
        self.snippets = snippets
        self.records = records
        self.applicationSupport = applicationSupport
        self.trash = trash
        self.showMessage = showMessage
        self.wait = wait
    }

    isolated deinit { stop() }

    // MARK: Lifecycle

    /// Before snippets load, and after shortcuts have: an earlier launch may have ended right between
    /// changing the folder and the shortcuts of what is in it.
    func start() {
        if let folder = settings.syncedFolder {
            let file = ContentFolderMove.journalFile(of: .snippets, applicationSupport: applicationSupport)
            if let journal = ContentFolderMove.journal(at: file),
                journal.destination == place(of: .snippets, in: folder).path,
                journal.destination == location(of: .snippets).path
            {
                keepsSnippetShortcuts = true
                moveRecords(journal)
            }
        }
        run()
    }

    func stop() {
        runTask?.cancel()
        retryTask?.cancel()
    }

    /// Brings everything to where it belongs, one run at a time.
    func run() {
        needsRun = true
        guard runTask == nil else { return }
        runTask = Task { [weak self] in
            while let self, self.needsRun, !Task.isCancelled {
                self.needsRun = false
                await self.runOnce()
            }
            self?.runTask = nil
        }
    }

    /// Awaits the run in flight.
    func settle() async { await runTask?.value }

    private func runOnce() async {
        retryTask?.cancel()
        retryTask = nil
        guard let folder = settings.syncedFolder else {
            // The list at hand may lack what came in last, so only the next one clears any.
            keepsSnippetShortcuts = false
            reportedFolder = nil
            return
        }
        var needsRetry = false
        for kind in ContentFolderKind.allCases {
            switch await sync(kind, in: folder) {
            case .done: break
            case .retry: needsRetry = true
            case .outdated:
                needsRun = true
                return
            }
            guard !Task.isCancelled else { return }
        }
        if needsRetry { scheduleRetry() } else { reportedFolder = nil }
    }

    private func scheduleRetry() {
        retryTask = Task { [weak self, wait] in
            guard (try? await wait(Self.retryDelay)) != nil, !Task.isCancelled else { return }
            self?.run()
        }
    }

    // MARK: Moving

    private func sync(_ kind: ContentFolderKind, in folder: URL) async -> Outcome {
        let source = location(of: kind)
        let destination = place(of: kind, in: folder)
        let file = ContentFolderMove.journalFile(of: kind, applicationSupport: applicationSupport)
        guard source.path == destination.path else {
            return await bring(
                makeMove(kind, from: source, in: folder, to: destination, journalFile: file))
        }
        let journal = await Task.detached { ContentFolderMove.journal(at: file) }.value
        guard let journal, journal.destination == destination.path else {
            if kind == .snippets { releaseSnippetShortcuts() }
            return .done
        }
        let origin = URL(filePath: journal.source, directoryHint: .isDirectory)
        return await finish(makeMove(kind, from: origin, in: folder, to: destination, journalFile: file))
    }

    private func bring(_ move: ContentFolderMove) async -> Outcome {
        while true {
            guard isCurrent(move, from: move.source) else { return .outdated }
            if move.kind == .notes {
                guard await notes.flush() else { return .retry }
            }
            let mark = idleMark(of: move.kind)
            let result = await Task.detached(priority: .utility) { Result { try move.bring() } }.value
            guard isCurrent(move, from: move.source) else { return .outdated }
            // What was written or typed since the copies began isn't in them, and may have failed one.
            guard let mark, idleMark(of: move.kind) == mark else {
                guard (try? await wait(Self.recheckDelay)) != nil, !Task.isCancelled else { return .retry }
                continue
            }
            switch result {
            case .success(let journal):
                await moveOver(move, journal)
                return await finish(move)
            case .failure(let error): return failed(error)
            }
        }
    }

    /// Everything up to the first load happens in one step, so nothing sees half of it.
    private func moveOver(_ move: ContentFolderMove, _ journal: ContentFolderMove.Journal) async {
        let setting = AppPaths.contentFolderSetting(
            for: move.destination, named: move.kind.folderName, applicationSupport: applicationSupport)
        switch move.kind {
        case .notes:
            settings.notesFolder = setting
            notes.handOver(
                to: Self.notesRepository(for: settings, applicationSupport), names: journal.names)
            if notes.isLoaded { _ = await notes.reload() }
        case .snippets:
            keepsSnippetShortcuts = true
            settings.snippetsFolder = setting
            moveRecords(journal)
            await snippets.relocate(to: Self.snippetsRepository(for: settings, applicationSupport))
        }
    }

    private func finish(_ move: ContentFolderMove) async -> Outcome {
        let result = await Task.detached(priority: .utility) { Result { try move.finish() } }.value
        guard isCurrent(move, from: move.destination) else { return .outdated }
        let journal: ContentFolderMove.Journal?
        switch result {
        case .success(let finished): journal = finished
        case .failure(let error): return failed(error)
        }
        if move.kind == .snippets {
            if let journal {
                moveRecords(journal)
                // A load that began before the last file came in doesn't know of it.
                guard await snippets.refresh() else { return .retry }
                await records.settle()
                guard isCurrent(move, from: move.destination) else { return .outdated }
            }
            releaseSnippetShortcuts()
        } else if journal != nil, notes.isLoaded {
            // The last files may include the open note, and typing on would undo what they brought.
            _ = await notes.reload()
        }
        if journal != nil { await Task.detached { move.removeJournal() }.value }
        return .done
    }

    private func failed(_ error: any Error) -> Outcome {
        if case ContentFolderMove.Failure.folderMissing = error { return .retry }
        if reportedFolder != settings.syncedFolder {
            reportedFolder = settings.syncedFolder
            showMessage(
                String(
                    localized:
                        "Couldn't copy everything into the sync folder. Tinycast will keep trying."))
        }
        return .retry
    }

    private func moveRecords(_ journal: ContentFolderMove.Journal) {
        records.move(
            from: URL(filePath: journal.source, directoryHint: .isDirectory),
            to: URL(filePath: journal.destination, directoryHint: .isDirectory), names: journal.names)
    }

    private func idleMark(of kind: ContentFolderKind) -> Int? {
        switch kind {
        case .notes: notes.idleMark
        case .snippets: snippets.idleMark
        }
    }

    // MARK: Places

    private func makeMove(
        _ kind: ContentFolderKind, from source: URL, in folder: URL, to destination: URL, journalFile: URL
    ) -> ContentFolderMove {
        let standard = AppPaths.contentFolder(
            nil, named: kind.folderName, applicationSupport: applicationSupport)
        return ContentFolderMove(
            kind: kind, source: source, folder: folder, destination: destination,
            isDefaultSource: source.path == standard.resolvingSymlinksInPath().path,
            journalFile: journalFile, trash: trash)
    }

    /// Where the files are now.
    private func location(of kind: ContentFolderKind) -> URL {
        let setting =
            switch kind {
            case .notes: settings.notesFolder
            case .snippets: settings.snippetsFolder
            }
        return AppPaths.contentFolder(
            setting, named: kind.folderName, applicationSupport: applicationSupport
        ).resolvingSymlinksInPath()
    }

    /// Where the files belong.
    private func place(of kind: ContentFolderKind, in folder: URL) -> URL {
        ContentFolderMove.place(of: kind, in: folder)
    }

    private func isCurrent(_ move: ContentFolderMove, from location: URL) -> Bool {
        settings.syncedFolder == move.folder && self.location(of: move.kind).path == location.path
    }

    // MARK: Snippets

    /// Only a folder that has listed can tell a snippet was deleted.
    func pruneSnippetShortcuts(_ snapshot: SnippetRepository.Snapshot) {
        guard snippets.hasListed, !keepsSnippetShortcuts else { return }
        records.hotKeys.removeSnippetBindings(keeping: snapshot.fileIDs)
    }

    /// Makes up for the lists that came while shortcuts were kept: the same one isn't published again.
    private func releaseSnippetShortcuts() {
        guard keepsSnippetShortcuts else { return }
        keepsSnippetShortcuts = false
        pruneSnippetShortcuts(
            SnippetRepository.Snapshot(records: snippets.snippets, issues: snippets.issues))
    }

    // MARK: Repositories

    static func snippetsRepository(
        for settings: AppSettings,
        _ applicationSupport: @autoclosure () -> URL = AppPaths.applicationSupport()
    ) -> SnippetRepository {
        SnippetRepository(
            snippetsDirectory: AppPaths.contentFolder(
                settings.snippetsFolder, named: ContentFolderKind.snippets.folderName,
                applicationSupport: applicationSupport()),
            createsParentFolders: settings.snippetsFolder == nil)
    }

    static func notesRepository(
        for settings: AppSettings,
        _ applicationSupport: @autoclosure () -> URL = AppPaths.applicationSupport()
    ) -> NotesRepository {
        NotesRepository(
            notesDirectory: AppPaths.contentFolder(
                settings.notesFolder, named: ContentFolderKind.notes.folderName,
                applicationSupport: applicationSupport()),
            createsParentFolders: settings.notesFolder == nil)
    }
}

extension AppSettings {
    /// Not resolved: a link that is broken for now must not look like another folder.
    var syncedFolder: URL? {
        guard let path = folderSyncFolder, AppPaths.isFolderPath(path) else { return nil }
        return URL(filePath: (path as NSString).expandingTildeInPath, directoryHint: .isDirectory)
    }
}
