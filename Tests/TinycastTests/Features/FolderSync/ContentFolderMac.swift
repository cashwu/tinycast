import Foundation
import Synchronization
import Testing

@testable import Tinycast

/// One Mac's notes and snippets over real folders, wired as the app wires them, with a Trash of its own.
@MainActor
final class ContentFolderMac {
    private let scratch: ScratchDirectory
    private let preferences: ScratchDefaults
    private(set) var settings: AppSettings
    private(set) var notes: NotesStore
    private(set) var snippets: SnippetsStore
    private(set) var hotKeys: HotKeyManager
    private(set) var aliases: AliasStore
    private(set) var favorites: FavoritesStore
    private(set) var visibility: VisibilityStore
    private(set) var ranking: LauncherRankingStore
    private(set) var coordinator: ContentFolderCoordinator
    private(set) var messages: [String] = []
    /// The long waits before a retry, which a test ends when it wants to.
    private(set) var retries = ControlledWaits()
    private let bin = Bin()
    var trashFails: Bool {
        get { bin.refuses.withLock { $0 } }
        set { bin.refuses.withLock { $0 = newValue } }
    }

    var support: URL { root.appending(path: "Support", directoryHint: .isDirectory) }
    var synced: URL { root.appending(path: "Synced", directoryHint: .isDirectory) }
    var custom: URL { root.appending(path: "Custom", directoryHint: .isDirectory) }
    var trash: URL { root.appending(path: "Trash", directoryHint: .isDirectory) }
    /// Resolved, as the locations are, so paths compare.
    let root: URL

    init() throws {
        scratch = try ScratchDirectory("content-folder")
        preferences = try ScratchDefaults("content-folder")
        root = scratch.url.resolvingSymlinksInPath()
        for name in ["Support", "Synced", "Custom", "Trash"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: name), withIntermediateDirectories: true)
        }
        let parts = Parts(root: root, defaults: preferences.defaults, domain: preferences.name)
        settings = parts.settings
        notes = parts.notes
        snippets = parts.snippets
        hotKeys = parts.hotKeys
        aliases = parts.aliases
        favorites = parts.favorites
        visibility = parts.visibility
        ranking = parts.ranking
        coordinator = parts.coordinator(trash: { _ in }, showMessage: { _ in }, wait: { _ in })
        connect(parts)
    }

    private struct Parts {
        let root: URL
        let settings: AppSettings
        let notes: NotesStore
        let snippets: SnippetsStore
        let hotKeys: HotKeyManager
        let aliases: AliasStore
        let favorites: FavoritesStore
        let visibility: VisibilityStore
        let ranking: LauncherRankingStore

        @MainActor
        init(root: URL, defaults: UserDefaults, domain: String) {
            self.root = root
            let support = root.appending(path: "Support", directoryHint: .isDirectory)
            settings = AppSettings(defaults: defaults, domain: domain)
            notes = NotesStore(
                repository: ContentFolderCoordinator.notesRepository(for: settings, support),
                loadSelection: { nil })
            snippets = SnippetsStore(
                repository: ContentFolderCoordinator.snippetsRepository(for: settings, support))
            hotKeys = HotKeyManager(defaults: defaults, center: FakeHotKeyCenter())
            hotKeys.load(
                customCommandIDs: [], quicklinkIDs: [], windowLayoutIDs: [], windowRoomIDs: [],
                customWindowSizeIDs: [], quickActionIDs: [])
            aliases = AliasStore(defaults: defaults)
            favorites = FavoritesStore(defaults: defaults)
            visibility = VisibilityStore(defaults: defaults)
            ranking = LauncherRankingStore(fileURL: support.appending(path: "launcher-ranking.json"))
        }

        @MainActor
        func coordinator(
            trash: @escaping ContentFolderMove.TrashOperation, showMessage: @escaping (String) -> Void,
            wait: @escaping (Duration) async throws -> Void
        ) -> ContentFolderCoordinator {
            ContentFolderCoordinator(
                settings: settings, notes: notes, snippets: snippets,
                records: SnippetRecordMove(
                    hotKeys: hotKeys, aliases: aliases, favorites: favorites, visibility: visibility,
                    ranking: ranking),
                applicationSupport: root.appending(path: "Support", directoryHint: .isDirectory),
                trash: trash, showMessage: showMessage, wait: wait)
        }
    }

    private func connect(_ parts: Parts) {
        settings = parts.settings
        notes = parts.notes
        snippets = parts.snippets
        hotKeys = parts.hotKeys
        aliases = parts.aliases
        favorites = parts.favorites
        visibility = parts.visibility
        ranking = parts.ranking
        retries = ControlledWaits()
        let trash = trash
        coordinator = parts.coordinator(
            trash: { [bin] url in
                if bin.refuses.withLock({ $0 }) { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.moveItem(at: url, to: trash.appending(path: url.lastPathComponent))
            },
            showMessage: { [weak self] in self?.messages.append($0) },
            wait: { [retries] duration in
                if duration < .seconds(1) {
                    try await Task.sleep(for: .milliseconds(5))
                } else {
                    try await retries.suspend(for: duration)
                }
            })
        snippets.onSnapshot = { [weak self] in self?.coordinator.pruneSnippetShortcuts($0) }
    }

    private final class Bin: Sendable {
        let refuses = Mutex(false)
    }

    // MARK: Lifecycle

    /// As the app does at launch: records first, then the stores and the move, side by side.
    func start() async {
        coordinator.start()
        let snippets = snippets
        async let loaded: Void = snippets.start()
        await settle()
        await loaded
    }

    func settle() async { await coordinator.settle() }

    /// Starts over from what is on disk, as a new process would.
    func relaunch() async {
        quit()
        connect(Parts(root: root, defaults: preferences.defaults, domain: preferences.name))
        await start()
    }

    func quit() {
        coordinator.stop()
        snippets.stop()
        notes.stop()
    }

    func choose(_ folder: URL?) async {
        settings.folderSyncFolder = folder?.path
        coordinator.run()
        await settle()
    }

    // MARK: Files

    func defaultFolder(_ kind: ContentFolderKind) -> URL { support.appending(path: kind.folderName) }
    func syncedFolder(_ kind: ContentFolderKind) -> URL { synced.appending(path: kind.folderName) }
    func customFolder(_ kind: ContentFolderKind) -> URL { custom.appending(path: kind.folderName) }

    func write(_ text: String, to name: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appending(path: name))
    }

    /// Every file by name; nil when the folder isn't there.
    func files(in folder: URL) -> [String: String]? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            return nil
        }
        return Dictionary(
            uniqueKeysWithValues: names.map { name in
                (name, (try? String(contentsOf: folder.appending(path: name), encoding: .utf8)) ?? "?")
            })
    }

    var journals: [String] {
        let folder = support.appending(path: "FolderSync")
        return (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    func setPermissions(_ permissions: Int, on url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    // MARK: Snippets

    func snippet(_ name: String) -> String {
        SnippetMarkdownSerializer.serialize(Snippet(name: name, text: "text of \(name)"))
    }

    func bind(_ digit: Int, to name: String, in folder: URL) {
        hotKeys.setBinding(
            FolderSyncMac.command(digit), for: .snippet(id: folder.appending(path: name).path))
    }

    func hotKey(_ name: String, in folder: URL) -> HotKeyBinding? {
        hotKeys.binding(for: .snippet(id: folder.appending(path: name).path))
    }

    static func key(_ name: String, in folder: URL) -> String {
        StoredSnippet.entryIDPrefix + folder.appending(path: name).path
    }
}
