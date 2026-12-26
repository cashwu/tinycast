import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// What `AppCore` puts together to sync preferences, and to retire the settings.json mirror.
    @Suite("In the app")
    @MainActor
    struct FolderSyncWiringTests {
        private let app = "com.example.app"

        @Test(
            "E72: a record the mirror left waiting never replaces what the folder has",
            arguments: [true, false])
        func aRecordTheMirrorLeftIsNeverApplied(isRelaunched: Bool) async throws {
            let shared = try SharedFolder()
            let a = try await FolderSyncMac("A", in: shared, syncsSettings: true)
            let b = try await FolderSyncMac("B", in: shared, syncsSettings: true)
            try a.install(app)
            a.aliases.setAlias("x", for: app)
            a.bind(app: app, to: 1)
            a.at(8)
            await a.sync()

            var launcher = b.makeLauncherFile()
            let record: SettingsFileJSON = .object(["alias": "old", "showInLauncher": false])
            #expect(launcher.appsBinding(for: .applications).write(.object([app: record])).isEmpty)
            launcher.discardWaiting()
            b.at(9)
            await b.sync()
            if isRelaunched {
                await b.relaunch()
                launcher = b.makeLauncherFile()
                _ = launcher.appsBinding(for: .applications)
            }
            try b.install(app)
            #expect(launcher.applyInstalled().isEmpty)
            for hour in 10...11 {
                for mac in [a, b] {
                    mac.at(hour)
                    await mac.sync()
                }
            }
            func expectFromFolder(_ mac: FolderSyncMac) {
                #expect(mac.aliases.aliases == [app: "x"])
                #expect(mac.hotKey(app: app) == FolderSyncMac.command(1))
                #expect(!mac.isHidden(app))
            }
            for mac in [a, b] { expectFromFolder(mac) }

            await b.leave()
            #expect(launcher.applyInstalled().isEmpty)
            expectFromFolder(b)
        }

        @Test(
            "R31: only a folder that can sync retires the mirror",
            arguments: [(nil, false), ("", false), ("Synced", false), ("/Synced", true), ("~/Synced", true)])
        func onlyAUsableFolderCounts(_ path: String?, _ isChosen: Bool) async throws {
            let mac = try await FolderSyncMac("A", in: SharedFolder())
            mac.settings.folderSyncFolder = path
            #expect(mac.makeCoordinator().hasChosenFolder == isChosen)
        }

        @Test("R28: a settings pane is still here while the launcher's category for them is off")
        func aPaneInACategoryThatIsOffIsStillHere() async throws {
            let mac = try await FolderSyncMac("A", in: SharedFolder())
            let scratch = try ScratchDirectory("folder-sync-index")
            let index = AppIndex(
                ranking: LauncherRankingStore(fileURL: scratch.url.appending(path: "ranking.json")),
                aliases: mac.aliases)
            mac.settings.searchScopes = [scratch.url.path]
            mac.visibility.setKindEnabled(false, for: .systemSettings)
            index.start(settings: mac.settings)
            await index.refresh()
            let pane = try #require(index.apps.first { $0.kind == .systemSettings })
            let bundleID = try #require(pane.bundleID)
            #expect(!mac.visibility.isVisible(pane))

            let owners = FolderSyncOwners(
                quicklinks: mac.quicklinks, quickActions: mac.quickActions,
                settingsItems: .init(
                    layouts: mac.layouts, rooms: mac.rooms, sizes: mac.sizes, appIndex: index))
            #expect(owners.contains(entry: bundleID))
            #expect(owners.contains(.settingsPane(bundleID: bundleID)))
            #expect(owners.contains(.app(bundleID: "com.apple.finder")))
            #expect(!owners.contains(.app(bundleID: app)))
        }

        @Test("R28: clearing the hotkeys of apps that are gone tells which")
        func clearingHotkeysTellsWhich() async throws {
            let mac = try await FolderSyncMac("A", in: SharedFolder())
            mac.bind(app: app, to: 1)
            mac.bind(app: "com.example.mail", to: 2)
            #expect(mac.hotKeys.removeAppBindings { $0 == app } == [app])
            #expect(mac.hotKeys.boundBundleIDs == ["com.example.mail"])
            #expect(mac.hotKeys.removeAppBindings { $0 == app }.isEmpty)
        }
    }
}
