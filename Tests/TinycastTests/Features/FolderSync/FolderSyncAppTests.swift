import Foundation
import SQLite3
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// What must never pass for the user's doing: an app that goes or returns, and an older version's state.
    @Suite("Apps and upgrades")
    @MainActor
    struct FolderSyncAppTests {
        private let app = "com.example.app"
        private let mail = "com.example.mail"

        // MARK: Apps that go and return

        @Test(
            "E63: uninstalling an app here leaves it alone elsewhere, and it returns with it",
            arguments: [true, false])
        func uninstallingAnAppLeavesItAloneElsewhere(isRelaunched: Bool) async throws {
            let macs = try await withApp()
            macs.at(10)
            try macs.b.removeFromDisk(app)
            if isRelaunched { await macs.b.relaunch() }
            macs.b.scan()
            #expect(macs.b.hotKey(app: app) == nil)
            try await macs.settle()
            for mac in [macs.a, macs.c] { expect(mac, alias: "x", digit: 1, isHidden: true) }
            #expect(macs.b.hotKey(app: app) == nil)

            macs.at(11)
            try macs.b.install(app)
            try await macs.settle()
            for mac in macs.all { expect(mac, alias: "x", digit: 1, isHidden: true) }
        }

        @Test("E64: clearing the alias of an app that is still here clears it everywhere")
        func clearingAnAliasClearsItEverywhere() async throws {
            let macs = try await withApp()
            macs.at(10)
            macs.b.aliases.setAlias("", for: app)
            try await macs.settle()
            for mac in macs.all { expect(mac, alias: nil, digit: 1, isHidden: true) }
        }

        @Test("E64, R28: an app outside the search scopes is still on this Mac")
        func anAppOutsideTheSearchScopesIsStillHere() async throws {
            let macs = try await withApp()
            macs.b.index.entries = []
            macs.b.scan()
            macs.at(10)
            macs.b.aliases.setAlias("", for: app)
            macs.b.bind(app: app, to: nil)
            try await macs.settle()
            for mac in macs.all { expect(mac, alias: nil, digit: nil, isHidden: true) }
        }

        @Test("E75: uninstalling with Tinycast counts for nothing elsewhere, though the app is still listed")
        func uninstallingWithTinycastCountsForNothingElsewhere() async throws {
            let macs = try await withApp()
            macs.at(10)
            try macs.b.removeFromDisk(app)
            macs.b.clearReferences(to: app)
            #expect(macs.b.index.entries.contains { $0.bundleID == app })
            #expect(macs.b.launchServices[app] != nil)
            try await macs.settle()
            for mac in [macs.a, macs.c] { expect(mac, alias: "x", digit: 1, isHidden: true) }
            expect(macs.b, alias: nil, digit: nil, isHidden: false)
        }

        @Test(
            "E83: an app in the Trash is gone, though LaunchServices finds it there",
            arguments: [".Trash", "Volumes/Disk/.Trashes/501"], [true, false])
        func anAppInTheTrashIsGone(trash: String, isScanned: Bool) async throws {
            let macs = try await withApp()
            macs.at(10)
            try macs.b.move(app, to: trash)
            macs.b.clearReferences(to: app)
            if isScanned { macs.b.index.entries = [] }
            try await macs.settle()
            for mac in [macs.a, macs.c] { expect(mac, alias: "x", digit: 1, isHidden: true) }
            expect(macs.b, alias: nil, digit: nil, isHidden: false)

            macs.at(11)
            try macs.b.putBack(app, from: trash)
            try await macs.settle()
            for mac in macs.all { expect(mac, alias: "x", digit: 1, isHidden: true) }
        }

        @Test(
            "E83: an app in a folder only named like the Trash is still here",
            arguments: ["Trash", ".Trash-old", "My.Trash", ".Trashes.app"])
        func anAppInAFolderNamedLikeTheTrashIsStillHere(folder: String) async throws {
            let macs = try await withApp()
            macs.at(10)
            try macs.b.move(app, to: folder)
            macs.b.index.entries = []
            macs.b.aliases.setAlias("", for: app)
            try await macs.settle()
            for mac in macs.all { expect(mac, alias: nil, digit: 1, isHidden: true) }
        }

        @Test(
            "E83: another copy still counts, wherever it is listed", arguments: [true, false], [true, false])
        func anotherCopyStillCounts(isIndexed: Bool, isFirstInTrash: Bool) async throws {
            let macs = try await withApp()
            macs.at(10)
            try macs.b.move(app, to: isFirstInTrash ? ".Trash" : "Elsewhere")
            let old = try #require(macs.b.launchServices[app]?.first)
            if !isFirstInTrash { try FileManager.default.removeItem(at: old) }
            macs.b.index.entries = []
            try macs.b.install(app)
            let copy = try #require(macs.b.launchServices[app]?.first)
            macs.b.launchServices[app] = isIndexed ? [old] : [old, copy]
            if !isIndexed { macs.b.index.entries = [] }
            macs.b.aliases.setAlias("", for: app)
            try await macs.settle()
            for mac in macs.all { expect(mac, alias: nil, digit: 1, isHidden: true) }
        }

        @Test("R28: a settings pane the launcher doesn't list counts as gone, and returns with everything")
        func aPaneThatIsNotListedCountsAsGone() async throws {
            let pane = "com.example.pane"
            func list(_ mac: FolderSyncMac) {
                mac.list(pane, at: URL(filePath: "/System/pane.appex"), kind: .systemSettings)
            }
            let action = HotKeyAction.settingsPane(bundleID: pane)
            let macs = try await ThreeMacs.joined(syncsSettings: true) { macs in
                macs.all.forEach(list)
                macs.a.aliases.setAlias("p", for: pane)
                macs.a.hotKeys.setBinding(FolderSyncMac.command(1), for: action)
            }
            macs.at(10)
            macs.b.index.entries = []
            macs.b.aliases.setAlias("", for: pane)
            macs.b.hotKeys.setBinding(nil, for: action)
            try await macs.settle()
            #expect(macs.a.aliases.aliases == [pane: "p"])
            list(macs.b)
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.aliases.aliases == [pane: "p"])
                #expect(mac.hotKeys.binding(for: action) == FolderSyncMac.command(1))
            }
        }

        @Test(
            "E78: what an app on a disk that was away still has here gives way", arguments: [true, false],
            [true, false])
        func anAppThatWasAwayGivesWay(isScanned: Bool, isRelaunched: Bool) async throws {
            let macs = try await withApp()
            macs.at(10)
            try macs.b.removeFromDisk(app)
            if isScanned { macs.b.scan() }
            await macs.b.sync()
            if isRelaunched { await macs.b.relaunch() }
            macs.at(11)
            macs.a.aliases.setAlias("y", for: app)
            macs.a.bind(app: app, to: nil)
            macs.a.setHidden(false, app)
            try await macs.settle()
            expect(macs.b, alias: "x", digit: isScanned ? nil : 1, isHidden: true)
            macs.at(12)
            try macs.b.install(app)
            try await macs.settle()
            for mac in macs.all { expect(mac, alias: "y", digit: nil, isHidden: false) }
        }

        @Test("E80: a hotkey cleared while its app is gone isn't deleted by a crash before the next sync")
        func aClearedHotkeySurvivesACrash() async throws {
            let macs = try await withApp()
            macs.at(10)
            try macs.b.removeFromDisk(app)
            macs.b.scan()
            #expect(macs.b.hotKey(app: app) == nil)
            try macs.b.install(app)
            await macs.b.relaunch()
            try await macs.settle()
            for mac in macs.all { expect(mac, alias: "x", digit: 1, isHidden: true) }
        }

        @Test(
            "E80: a hotkey cleared after a sync has read it isn't deleted elsewhere", arguments: [true, false]
        )
        func aHotkeyClearedAfterItWasReadIsNotDeleted(isJoining: Bool) async throws {
            let macs = try await ThreeMacs(syncsSettings: true)
            for mac in macs.all {
                try mac.install(app)
                mac.bind(app: app, to: 1)
            }
            macs.at(8)
            try await macs.settle([macs.a, macs.b])
            if !isJoining { try await macs.settle() }
            let c = macs.c
            await c.relaunch()
            let editing = watch(.hotKeys, of: c)
            c.onSources = {
                editing.value?.afterSnapshot[0] = {
                    try c.removeFromDisk(app)
                    c.scan()
                    try c.install(app)
                }
            }
            macs.at(9)
            try await macs.settle()
            #expect(editing.value?.afterSnapshot.isEmpty == true)
            for mac in macs.all { #expect(mac.hotKey(app: app) == FolderSyncMac.command(1)) }
        }

        @Test("R28: an app that returns while a sync reads what is here deletes nothing", arguments: [0, 1])
        func anAppThatReturnsDuringAReadDeletesNothing(read: Int) async throws {
            let macs = try await withApp()
            let b = macs.b
            await b.relaunch()
            for id in [FolderSyncSourceID.aliases, .hiddenItems, .hotKeys] {
                let editing = watch(id, of: b)
                b.onSources = {
                    editing.value?.beforeSnapshot[read] = { try b.removeFromDisk(app) }
                    editing.value?.afterSnapshot[read] = { try b.install(app) }
                }
                macs.at(10)
                await b.sync()
                #expect(editing.value?.afterSnapshot.isEmpty == true)
                try await macs.settle()
                for mac in macs.all { expect(mac, alias: "x", digit: 1, isHidden: true) }
                for item in try macs.shared.document(of: b).items where item.key.hasSuffix(app) {
                    #expect(item.stamp.kind == .baseline)
                }
                await b.relaunch()
            }
        }

        @Test("E79: an app that returns while the folder is read takes what was cleared")
        func anAppThatReturnsWhileTheFolderIsReadGivesWay() async throws {
            let macs = try await beforeUpgrade { $0.aliases.setAlias("x", for: app) }
            try await macs.a.upgrade()
            macs.at(9)
            await macs.a.sync()
            macs.at(10)
            macs.a.aliases.setAlias("", for: app)
            await macs.a.sync()
            let b = macs.b
            try b.removeFromDisk(app)
            try await b.upgrade()
            // The last source read before the folder is.
            let editing = watch(.hotKeys, of: b)
            b.onSources = { editing.value?.afterSnapshot[0] = { try b.install(app) } }
            macs.at(11)
            try await macs.settle([macs.a, b])
            for mac in [macs.a, b] { #expect(mac.aliases.aliases.isEmpty) }
        }

        @Test("R19: a mark that never reached the disk isn't written later")
        func aMarkThatWasNotSavedIsNotWrittenLater() async throws {
            let scratch = try ScratchDirectory("folder-sync-state")
            let store = await FolderSyncStateStore.open(directory: scratch.url, hardwareID: "mac")
            #expect(await store.save())
            func setMode(_ mode: Int) throws {
                try FileManager.default.setAttributes(
                    [.posixPermissions: mode], ofItemAtPath: scratch.url.path)
            }
            store.state.folder = "/Sync"
            try setMode(0o500)
            #expect(await !store.save(isApplying: true))
            try setMode(0o700)
            store.saveAtOnce()
            let opened = await FolderSyncStateStore.open(directory: scratch.url, hardwareID: "mac")
            #expect(opened.state.folder == "/Sync" && !opened.state.isApplying)
        }

        @Test("R19, R28: saving at once in the middle of a sync keeps the mark that it is applying")
        func savingAtOnceKeepsTheApplyingMark() async throws {
            let scratch = try ScratchDirectory("folder-sync-state")
            let store = await FolderSyncStateStore.open(directory: scratch.url, hardwareID: "mac")
            store.state.folder = "/Sync"
            #expect(await store.save(isApplying: true))
            store.state.folder = "/Other"
            store.saveAtOnce()
            var opened = await FolderSyncStateStore.open(directory: scratch.url, hardwareID: "mac")
            #expect(opened.state.folder == "/Other" && opened.state.isApplying)
            #expect(await store.save())
            opened = await FolderSyncStateStore.open(directory: scratch.url, hardwareID: "mac")
            #expect(!opened.state.isApplying)
        }

        @Test("E81: once an app that returned has synced, a change to it counts")
        func aChangeAfterTheReturnCounts() async throws {
            let macs = try await withApp()
            macs.at(10)
            try macs.b.removeFromDisk(app)
            macs.b.scan()
            try await macs.settle()
            macs.at(11)
            try macs.b.install(app)
            await macs.b.sync()
            macs.at(12)
            macs.b.aliases.setAlias("y", for: app)
            try await macs.settle()
            for mac in macs.all { expect(mac, alias: "y", digit: 1, isHidden: true) }
        }

        @Test(
            "R28: an app installed after its shortcuts arrived takes them, then changes as any other",
            arguments: [true, false])
        func anAppInstalledLaterTakesItsShortcuts(isReadable: Bool) async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true) { try $0.a.install(app) }
            macs.at(10)
            macs.a.aliases.setAlias("x", for: app)
            macs.a.bind(app: app, to: 1)
            await macs.a.sync()
            // Left here from long ago; the app is installed right after what A has arrived.
            macs.b.aliases.setAlias("old", for: app)
            if !isReadable { try hideQuicklinks(of: macs.b) }
            await macs.b.sync()
            #expect(macs.b.aliases.aliases == [app: "old"])
            try macs.b.install(app)
            if !isReadable { try showQuicklinks(of: macs.b) }
            macs.at(10, 30)
            try await macs.settle()
            #expect(macs.b.aliases.aliases == [app: "x"])
            #expect(macs.b.hotKey(app: app) == FolderSyncMac.command(1))
            macs.at(11)
            macs.b.aliases.setAlias("y", for: app)
            try await macs.settle()
            #expect(macs.a.aliases.aliases == [app: "y"])
        }

        @Test(
            "E82: a deleted item that a backup brings back has the backup's shortcuts",
            arguments: [true, false])
        func aRestoredItemHasTheBackupsShortcuts(isLayout: Bool) async throws {
            let layout = WindowLayout(
                name: "Desk",
                entries: [
                    WindowLayoutEntry(bundleID: app, display: WindowLayoutDisplay(uuid: "1", name: "Main"))
                ])
            let id = isLayout ? layout.id : UUID()
            let key = isLayout ? layout.entryID : FolderSyncMac.entryID(id)
            let action = isLayout ? HotKeyAction.windowLayout(id: id) : .quicklink(id: id)
            func add(to mac: FolderSyncMac) throws {
                if isLayout { try mac.layouts.add(layout) } else { try mac.addLink("Jira", id: id) }
                mac.aliases.setAlias("backup", for: key)
                mac.hotKeys.setBinding(FolderSyncMac.command(1), for: action)
            }
            let macs = try await ThreeMacs.joined(syncsSettings: true) { try add(to: $0.a) }
            macs.at(10)
            macs.b.aliases.setAlias("later", for: key)
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: action)
            try await macs.settle()
            #expect(macs.a.aliases.aliases == [key: "later"])
            macs.at(11)
            if isLayout {
                macs.b.layouts.remove(id: id)
                macs.b.hotKeys.setBinding(nil, for: action)
                macs.b.aliases.removeKeys([key])
            } else {
                try macs.b.deleteLink(id)
            }
            try await macs.settle()
            #expect(macs.a.aliases.aliases.isEmpty)
            macs.at(12)
            try add(to: macs.b)
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.aliases.aliases == [key: "backup"])
                #expect(mac.hotKeys.binding(for: action) == FolderSyncMac.command(1))
            }
        }

        // MARK: Upgrades

        enum Change: CaseIterable { case rebind, clear, move, unhide }
        enum Start: CaseIterable { case ready, folderMissing, quicklinksUnreadable }

        @Test(
            "E69: a Mac that updates later takes what changed since the first one did",
            arguments: Change.allCases, Start.allCases)
        func aMacThatUpdatesLaterTakesWhatChanged(change: Change, start: Start) async throws {
            let macs = try await beforeUpgrade { mac in
                mac.bind(app: app, to: 1)
                mac.aliases.setAlias("x", for: app)
                mac.setHidden(true, app)
            }
            try await macs.a.upgrade()
            macs.a.at(9)
            await macs.a.sync()
            macs.a.at(10)
            switch change {
            case .rebind: macs.a.bind(app: app, to: 2)
            case .clear:
                macs.a.bind(app: app, to: nil)
                macs.a.aliases.setAlias("", for: app)
            case .move:
                macs.a.bind(app: app, to: nil)
                macs.a.bind(app: mail, to: 1)
            case .unhide: macs.a.setHidden(false, app)
            }
            await macs.a.sync()

            macs.at(11)
            try await macs.b.upgrade()
            switch start {
            case .ready: break
            case .folderMissing:
                try macs.b.loseFolder()
                #expect(await macs.b.sync() == .paused)
                try macs.b.findFolder()
            case .quicklinksUnreadable:
                try hideQuicklinks(of: macs.b)
                await macs.b.sync()
                try showQuicklinks(of: macs.b)
            }
            macs.at(12)
            try await macs.settle([macs.a, macs.b])
            for mac in [macs.a, macs.b] {
                let digit: Int? =
                    switch change {
                    case .rebind: 2
                    case .clear, .move: nil
                    case .unhide: 1
                    }
                expect(mac, alias: change == .clear ? nil : "x", digit: digit, isHidden: change != .unhide)
                #expect(mac.hotKey(app: mail) == (change == .move ? FolderSyncMac.command(1) : nil))
            }
        }

        @Test(
            "E76: a change made after updating counts, though the folder was missing",
            arguments: [true, false])
        func aChangeMadeAfterUpdatingCounts(isCleared: Bool) async throws {
            let macs = try await beforeUpgrade()
            for mac in [macs.a, macs.b] { try await mac.upgrade() }
            macs.at(8, 30)
            await macs.a.sync()
            try macs.b.loseFolder()
            #expect(await macs.b.sync() == .paused)
            macs.a.at(9)
            macs.a.bind(app: app, to: 4)
            await macs.a.sync()
            if isCleared {
                macs.a.bind(app: app, to: nil)
                await macs.a.sync()
            }
            macs.b.at(10)
            macs.b.bind(app: app, to: 5)
            await macs.b.sync()
            try macs.b.findFolder()
            macs.at(11)
            try await macs.settle([macs.a, macs.b])
            for mac in [macs.a, macs.b] { #expect(mac.hotKey(app: app) == FolderSyncMac.command(5)) }
        }

        @Test("E77: an alias given to a quicklink just before updating counts", arguments: [true, false])
        func anAliasGivenJustBeforeUpdatingCounts(wasCleared: Bool) async throws {
            let id = UUID()
            let key = FolderSyncMac.entryID(id)
            let macs = try await ThreeMacs()
            macs.at(8)
            try macs.a.addLink("Jira", id: id)
            macs.a.aliases.setAlias("old", for: key)
            try await macs.settle([macs.a, macs.b])
            if wasCleared {
                macs.at(8, 30)
                macs.b.aliases.setAlias("", for: key)
                try await macs.settle([macs.a, macs.b])
            }
            try await macs.a.upgrade()
            await macs.a.sync()
            macs.at(9)
            macs.b.aliases.setAlias("new", for: key)
            try await macs.b.upgrade()
            macs.at(10)
            try await macs.settle([macs.a, macs.b])
            for mac in [macs.a, macs.b] { #expect(mac.aliases.aliases == [key: "new"]) }
        }

        @Test("E79: an app that was away during the update takes what was cleared", arguments: [true, false])
        func anAppAwayDuringTheUpdateTakesWhatWasCleared(hadSeenIt: Bool) async throws {
            let macs = try await beforeUpgrade { $0.aliases.setAlias("x", for: app) }
            try await macs.a.upgrade()
            macs.at(9)
            await macs.a.sync()
            macs.at(10)
            macs.a.aliases.setAlias("", for: app)
            await macs.a.sync()
            if hadSeenIt { await macs.b.sync() }
            #expect((macs.b.entry(.aliases, app) != nil) == hadSeenIt)
            try macs.b.removeFromDisk(app)
            try await macs.b.upgrade()
            macs.b.scan()
            macs.at(11)
            await macs.b.sync()
            #expect(macs.b.aliases.aliases == [app: "x"])
            try macs.b.install(app)
            macs.at(12)
            try await macs.settle([macs.a, macs.b])
            for mac in [macs.a, macs.b] { #expect(mac.aliases.aliases.isEmpty) }
        }

        @Test("R27, R28: a state file from before these fields opens with everything it had")
        func anOlderStateFileOpens() async throws {
            let scratch = try ScratchDirectory("folder-sync-state")
            let device = "6F1C0000-0000-4000-8000-000000000000"
            let file = """
                {"announcedConflicts":[],"deviceID":"\(device)","entries":[{"isApplied":true,\
                "isFromJoin":true,"item":{"key":"com.example.app","payload":"IngiCg==","source":"aliases",\
                "stamp":{"deviceID":"\(device)","kind":"edit","time":1798132800123}},\
                "localVersion":"v"}],"folder":"/Sync","hardwareID":"mac","isApplying":false,\
                "joined":["aliases",1798132800000]}
                """
            try Data(file.utf8).write(to: scratch.url.appending(path: "state.json"))
            let store = await FolderSyncStateStore.open(directory: scratch.url, hardwareID: "mac")
            #expect(store.state.deviceID == device)
            #expect(store.state.folder == "/Sync")
            #expect(store.state.joined == [.aliases: 1_798_132_800_000])
            let entry = try #require(store.state.entries.values.first)
            #expect(entry.localVersion == "v" && entry.isApplied && entry.isFromJoin)
        }

        // MARK: Helpers

        /// The source as the next session makes it, to act around what it reads.
        private func watch(_ id: FolderSyncSourceID, of mac: FolderSyncMac) -> Box<EditingSource> {
            let editing = Box<EditingSource>()
            mac.wrap = { source in
                guard source.id == id else { return source }
                let wrapped = EditingSource(source)
                editing.value = wrapped
                return wrapped
            }
            return editing
        }

        /// The app with an alias, a hotkey and a hidden mark on every Mac.
        private func withApp() async throws -> ThreeMacs {
            let macs = try await ThreeMacs.joined(syncsSettings: true) { macs in
                for mac in macs.all { try mac.install(app) }
                macs.a.aliases.setAlias("x", for: app)
                macs.a.bind(app: app, to: 1)
                macs.a.setHidden(true, app)
            }
            for mac in macs.all { expect(mac, alias: "x", digit: 1, isHidden: true) }
            return macs
        }

        /// A and B, joined under a version that leaves out what settings.json names, set up alike.
        private func beforeUpgrade(_ setUp: (FolderSyncMac) -> Void = { _ in }) async throws -> ThreeMacs {
            let macs = try await ThreeMacs()
            macs.at(8)
            for mac in [macs.a, macs.b] {
                for bundleID in [app, mail] { try mac.install(bundleID) }
                setUp(mac)
            }
            try await macs.settle([macs.a, macs.b])
            return macs
        }

        private func expect(
            _ mac: FolderSyncMac, alias: String?, digit: Int?, isHidden: Bool,
            sourceLocation: SourceLocation = #_sourceLocation
        ) {
            #expect(mac.aliases.alias(for: app) == alias, "\(mac.name)", sourceLocation: sourceLocation)
            #expect(
                mac.hotKey(app: app) == digit.map(FolderSyncMac.command), "\(mac.name)",
                sourceLocation: sourceLocation)
            #expect(mac.isHidden(app) == isHidden, "\(mac.name)", sourceLocation: sourceLocation)
        }

        /// Makes the library unreadable, which leaves aliases and hotkeys out of a sync.
        private func hideQuicklinks(of mac: FolderSyncMac) throws {
            try execute("ALTER TABLE quicklinks RENAME TO offline", on: mac)
            mac.quicklinks.load()
            try #require(!mac.quicklinks.isAvailable)
        }

        private func showQuicklinks(of mac: FolderSyncMac) throws {
            try execute("ALTER TABLE offline RENAME TO quicklinks", on: mac)
            mac.quicklinks.load()
            try #require(mac.quicklinks.isAvailable)
        }

        private func execute(_ sql: String, on mac: FolderSyncMac) throws {
            var database: OpaquePointer?
            defer { sqlite3_close(database) }
            try #require(sqlite3_open(mac.quicklinkDatabase.path, &database) == SQLITE_OK)
            try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
        }
    }
}
