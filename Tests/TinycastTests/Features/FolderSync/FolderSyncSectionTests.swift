import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// What the Backup page says about the synced folder, and what choosing one does.
    @MainActor
    @Suite("Settings section")
    struct SectionTests {
        typealias Status = MainAppStatus.FolderSync

        // MARK: Status

        @Test("The time of the last sync is shown")
        func aSyncedFolderShowsWhen() {
            let sync = Status(status: .synced(at: Date(timeIntervalSinceNow: -3 * 3600), newerMacs: []))
            #expect(sync.problem == nil)
            #expect(sync.updateNotice == nil)
            // The rest of the time is in the Mac's own language.
            #expect(sync.progress.contains("last synced"))
            #expect(sync.progress.contains("3"))
        }

        @Test("A folder that was just chosen, and each sync after it, shows as syncing")
        func aRunningSyncShows() {
            #expect(Status().progress == "Syncing…")
            #expect(Status(status: .synced(at: .now, newerMacs: []), isSyncing: true).progress == "Syncing…")
        }

        @Test("E24, R12: the Macs to update for are named")
        func aNewerMacAsksForAnUpdate() throws {
            let sync = Status(status: .synced(at: .now, newerMacs: ["Mac A", "Mac C"]))
            let notice = try #require(sync.updateNotice)
            for part in ["Update Tinycast", "Mac A", "Mac C"] { #expect(notice.contains(part)) }
            #expect(sync.problem == nil)
            // Without that Mac's changes, it isn't up to date.
            #expect(sync.progress.hasPrefix("Last synced"))
        }

        @Test("E43, R11, R21: a missing and an unwritable folder read differently, also while trying again")
        func aProblemStaysWhileTryingAgain() throws {
            let missing = try #require(Status(status: .paused).problem)
            let unwritable = try #require(Status(status: .unwritable).problem)
            #expect(missing.contains("can't be found"))
            #expect(unwritable.contains("can't read or write"))
            #expect(Status(status: .paused, isSyncing: true).problem == missing)
            #expect(Status(status: .unwritable, isSyncing: true).problem == unwritable)
        }

        @Test("All of it reaches the Settings process")
        func theStatusCrossesProcesses() throws {
            let statuses: [FolderSyncStatus?] = [
                nil, .paused, .unwritable,
                .synced(at: Date(timeIntervalSinceReferenceDate: 100), newerMacs: ["Mac A"])
            ]
            for status in statuses {
                var sent = MainAppStatus()
                sent.folderSync = Status(status: status, isSyncing: true, conflicts: ["One", "Two"])
                let data = try JSONEncoder().encode(SettingsWire.ToSettings.status(sent))
                let received = try JSONDecoder().decode(SettingsWire.ToSettings.self, from: data)
                guard case .status(let received) = received else {
                    Issue.record("Not a status")
                    continue
                }
                #expect(received == sent)
            }
        }

        // MARK: Choosing

        @Test("A folder that can be written to is used, by its own path")
        func aFolderIsChosen() throws {
            let scratch = try ScratchDirectory("folder-sync-section")
            let preferences = try ScratchDefaults("folder-sync-section")
            let settings = AppSettings(defaults: preferences.defaults, domain: preferences.name)
            let link = scratch.url.appending(path: "Link")
            let folder = scratch.url.appending(path: "Folder", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
            #expect(settings.chooseFolderSyncFolder(folder) == nil)
            #expect(settings.folderSyncFolder == folder.path)
            // R11: not resolved.
            #expect(settings.chooseFolderSyncFolder(link) == nil)
            #expect(settings.folderSyncFolder == link.path)
        }

        @Test(
            "A folder that can't be written to says so and changes nothing",
            arguments: ["", Bundle.main.bundleIdentifier ?? "com.abueammar.tinycast"], [0o500, 0o300])
        func anUnwritableFolderIsRefused(locked: String, permissions: Int) throws {
            let scratch = try ScratchDirectory("folder-sync-section")
            let preferences = try ScratchDefaults("folder-sync-section")
            let settings = AppSettings(defaults: preferences.defaults, domain: preferences.name)
            let folder = scratch.url.appending(path: "Shared", directoryHint: .isDirectory)
            let lockedFolder = locked.isEmpty ? folder : folder.appending(path: locked)
            try FileManager.default.createDirectory(at: lockedFolder, withIntermediateDirectories: true)
            settings.folderSyncFolder = "/Current"
            try FileManager.default.setAttributes(
                [.posixPermissions: permissions], ofItemAtPath: lockedFolder.path)
            defer {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o700], ofItemAtPath: lockedFolder.path)
            }
            let reason = try #require(settings.chooseFolderSyncFolder(folder))
            #expect(reason.contains("can't read and write files in “Shared”"))
            #expect(settings.folderSyncFolder == "/Current")
        }

        // MARK: Search

        @Test(
            "Settings search finds the section",
            arguments: ["Folder Sync", "synology", "other macs", "settings", "preferences", "sync settings"])
        func searchFindsTheSection(_ query: String) {
            #expect(SettingsSearchCatalog.results(for: query).contains { $0.anchor == .backupFolderSync })
        }
    }
}
