import AppKit
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// Syncing by itself, over a real folder that is really watched. B runs a coordinator; A and C sync
    /// when told to.
    @Suite("Coordinator")
    @MainActor
    struct FolderSyncCoordinatorTests {
        // MARK: When it syncs

        @Test("E27, R15: the first sync waits for the app scan, and a local change is published")
        func aLocalChangeIsPublished() async throws {
            let macs = try await jira()
            let b = macs.b
            let syncs = b.syncs
            b.settings.folderSyncFolder = b.folder.path
            let coordinator = b.makeCoordinator()
            coordinator.applyFolder()
            try await Task.sleep(for: .milliseconds(200))
            #expect(b.syncs == syncs)
            #expect(coordinator.status == nil)
            coordinator.appIndexDidScan()
            try await eventually { coordinator.status != nil }
            #expect(b.syncs == syncs + 1)
            try await quiet(b)

            let waits = b.waits.count
            for name in ["One", "Two", "Three"] {
                try b.addLink(name)
                try await Task.sleep(for: .milliseconds(20))
            }
            try await eventually { try macs.shared.document(of: b).items.count == 4 }
            #expect(b.waits.dropFirst(waits).filter { $0 == .seconds(1) }.count == 1)
            try await macs.settle([macs.a, macs.c])
            #expect(macs.a.linkNames == ["Jira", "One", "Three", "Two"])

            // Still observed.
            try await quiet(b)
            try b.addLink("Four")
            try await eventually { try macs.shared.document(of: b).items.count == 5 }
        }

        @Test("E27, R15: a change in the folder arrives, one sync for several at once")
        func aChangeInTheFolderArrives() async throws {
            let macs = try await jira()
            macs.b.start()
            try await quiet(macs.b)
            let settled = macs.b.endedWaits.filter { $0 == .milliseconds(500) }.count
            // However slowly the three arrive, none of them has been quiet for long enough yet.
            let settling = ControlledWaits()
            macs.b.settling = settling
            for name in ["One", "Two", "Three"] {
                let waits = macs.b.waits.count
                try macs.a.addLink(name)
                await macs.a.sync()
                try await eventually { macs.b.waits.count > waits }
            }
            try await quiet(macs.b)
            #expect(macs.b.linkNames == ["Jira"])
            settling.releaseAll()
            macs.b.settling = nil
            try await eventually { macs.b.linkNames == ["Jira", "One", "Three", "Two"] }
            try await quiet(macs.b)
            // Once for A's changes, and once for the file B then wrote.
            #expect(macs.b.endedWaits.filter { $0 == .milliseconds(500) }.count == settled + 2)
        }

        @Test("E22, R15: a file that grows in place is read once it is whole")
        func aFileThatGrowsInPlaceIsRead() async throws {
            let macs = try await jira()
            macs.b.start()
            try await quiet(macs.b)
            try macs.a.addLink("Wiki")
            await macs.a.sync()
            let file = macs.shared.file(of: macs.a)
            let whole = try Data(contentsOf: file)
            try whole.prefix(whole.count / 2).write(to: file)
            try await quiet(macs.b)
            let handle = try FileHandle(forWritingTo: file)
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: whole)
            try handle.close()
            try await eventually { macs.b.linkNames == ["Jira", "Wiki"] }
        }

        @Test("E27, R15: waking and every 15 minutes sync without any change")
        func wakingAndTheIntervalSync() async throws {
            let macs = try await jira()
            macs.b.start()
            try await quiet(macs.b)
            var syncs = macs.b.syncs
            macs.b.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await eventually { macs.b.syncs == syncs + 1 }
            for _ in 0..<2 {
                syncs = macs.b.syncs
                let wait = try await macs.b.refresh.next()
                #expect(wait.duration == .seconds(15 * 60))
                wait.release()
                try await eventually { macs.b.syncs == syncs + 1 }
            }
        }

        @Test("R15: triggers during a sync lead to one more, after it")
        func triggersDuringASyncLeadToOneMore() async throws {
            let macs = try await jira()
            let b = macs.b
            let editing = watchQuicklinks(of: b)
            b.start()
            try await quiet(b)
            let source = try #require(editing.value)
            let syncs = b.syncs
            var applied = 0
            b.beforeApply = {
                #expect(b.coordinator?.isSyncing == true)
                applied += 1
                // The last source: whatever reads quicklinks next is another sync.
                guard applied == b.sourceCount else { return }
                for _ in 0..<3 { b.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil) }
                source.beforeSnapshot[source.count] = { () throws in
                    #expect(try macs.shared.document(of: b).items.count == 2)
                }
            }
            try b.addLink("Wiki")
            b.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await eventually { b.syncs >= syncs + 2 }
            #expect(source.beforeSnapshot.isEmpty)
            try await quiet(b)
            #expect(b.coordinator?.isSyncing == false)
        }

        // MARK: The folder

        @Test("E20, R11: a folder that is renamed pauses, and picks up again under its old name")
        func aRenamedFolderPauses() async throws {
            let macs = try await jira()
            macs.b.start()
            try await quiet(macs.b)
            let away = macs.shared.url.appendingPathExtension("away")
            try FileManager.default.moveItem(at: macs.shared.url, to: away)
            try await eventually { macs.b.coordinator?.status == .paused }
            try macs.b.addLink("Wiki")
            try await quiet(macs.b)
            #expect(macs.b.linkNames == ["Jira", "Wiki"])
            #expect(macs.b.coordinator?.status == .paused)
            #expect(!FileManager.default.fileExists(atPath: macs.shared.url.path))

            try FileManager.default.moveItem(at: away, to: macs.shared.url)
            try await eventually { try macs.shared.document(of: macs.b).items.count == 2 }
            try await macs.settle([macs.a, macs.c])
            for mac in macs.all { #expect(mac.linkNames == ["Jira", "Wiki"]) }

            // Still watched.
            try macs.a.addLink("Docs")
            await macs.a.sync()
            try await eventually { macs.b.linkNames == ["Docs", "Jira", "Wiki"] }
        }

        @Test("R11, R15: another folder put in the old one's place is watched")
        func aReplacedFolderIsWatched() async throws {
            let macs = try await jira()
            macs.b.start()
            try await quiet(macs.b)
            let copy = macs.shared.url.appendingPathExtension("copy")
            try FileManager.default.copyItem(at: macs.shared.url, to: copy)
            try FileManager.default.removeItem(at: macs.shared.url)
            try FileManager.default.moveItem(at: copy, to: macs.shared.url)
            try await quiet(macs.b)
            try macs.a.addLink("Wiki")
            await macs.a.sync()
            try await eventually { macs.b.linkNames == ["Jira", "Wiki"] }
        }

        @Test("R11: a folder that went missing with its parent, which sends no event, is found again")
        func aFolderMissingWithItsParentIsFoundAgain() async throws {
            let shared = try SharedFolder()
            let mac = try await FolderSyncMac("A", in: shared)
            let folder = shared.url.appending(path: "Inner", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            mac.start(folder: folder)
            try await quiet(mac)
            let away = shared.url.appendingPathExtension("away")
            try FileManager.default.moveItem(at: shared.url, to: away)
            mac.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await eventually { mac.coordinator?.status == .paused }
            let syncs = mac.syncs
            try FileManager.default.moveItem(at: away, to: shared.url)
            try await eventually { mac.syncs > syncs && mac.coordinator?.status != .paused }
        }

        @Test(
            "R11: a folder that comes back right after a sync missed it doesn't stay paused",
            arguments: [true, false])
        func aFolderThatComesBackAtOnceDoesNotStayPaused(movesParent: Bool) async throws {
            let shared = try SharedFolder()
            let mac = try await FolderSyncMac("A", in: shared)
            let folder = shared.url.appending(path: "Inner", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            mac.start(folder: folder)
            try await quiet(mac)
            let coordinator = try #require(mac.coordinator)
            let moved = movesParent ? shared.url : folder
            let away = moved.appendingPathExtension("away")
            try FileManager.default.moveItem(at: moved, to: away)
            // Runs as the sync says so, before anything looks at the folder again.
            withObservationTracking {
                _ = coordinator.status
            } onChange: {
                try? FileManager.default.moveItem(at: away, to: moved)
            }
            mac.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await eventually { FileManager.default.fileExists(atPath: folder.path) }
            try await quiet(mac)
            #expect(coordinator.status != .paused)
        }

        @Test("R11, R15: a folder replaced with its parent, which sends no event, is watched after a sync")
        func aFolderReplacedWithItsParentIsWatched() async throws {
            let shared = try SharedFolder()
            let mac = try await FolderSyncMac("A", in: shared)
            let folder = shared.url.appending(path: "Inner", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            mac.start(folder: folder)
            try await quiet(mac)
            let copy = shared.url.appendingPathExtension("copy")
            try FileManager.default.copyItem(at: shared.url, to: copy)
            try FileManager.default.moveItem(at: shared.url, to: shared.url.appendingPathExtension("away"))
            try FileManager.default.moveItem(at: copy, to: shared.url)
            mac.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await quiet(mac)
            let syncs = mac.syncs
            try Data().write(to: folder.appending(path: SharedFolder.bundleID).appending(path: "new"))
            try await eventually { mac.syncs > syncs }
        }

        @Test("E17, R9: stopping publishes the last edit, then leaves everything where it is")
        func stoppingLeavesEverythingWhereItIs() async throws {
            let macs = try await jira()
            macs.b.start()
            try await quiet(macs.b)
            try macs.b.addLink("Wiki")
            macs.b.choose(nil)
            // Forgotten only once the last edit is published.
            try await eventually { macs.b.store.state.joined.isEmpty }
            #expect(macs.b.coordinator?.status == nil)
            #expect(try macs.shared.document(of: macs.b).items.count == 2)
            #expect(try FileManager.default.contentsOfDirectory(atPath: macs.shared.files.path).count == 3)
            let file = try Data(contentsOf: macs.shared.file(of: macs.b))
            let waits = macs.b.waits.count

            try macs.b.addLink("Mine")
            try await macs.settle([macs.a, macs.c])
            try macs.a.addLink("Docs")
            try await macs.settle([macs.a, macs.c])
            macs.b.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await Task.sleep(for: .seconds(2))
            #expect(macs.b.waits.count == waits)
            #expect(macs.b.linkNames == ["Jira", "Mine", "Wiki"])
            #expect(macs.c.linkNames == ["Docs", "Jira", "Wiki"])
            #expect(try Data(contentsOf: macs.shared.file(of: macs.b)) == file)
        }

        @Test("E18, R9: another folder gets this Mac's content, and the old one keeps its files")
        func anotherFolderGetsThisMacsContent() async throws {
            let macs = try await jira()
            macs.a.start()
            try await quiet(macs.a)
            let files = try macs.shared.contents()
            let other = try SharedFolder()
            macs.a.choose(other.url)
            try await eventually { (try? other.document(of: macs.a).items.count) == 1 }
            #expect(macs.a.linkNames == ["Jira"])
            #expect(try macs.shared.contents() == files)
            try macs.a.addLink("Wiki")
            try await eventually { try other.document(of: macs.a).items.count == 2 }
            #expect(try macs.shared.contents() == files)
        }

        @Test("R9: a folder switched off while the app was closed is left at the next launch")
        func aFolderSwitchedOffWhileClosedIsLeft() async throws {
            let macs = try await jira()
            try macs.b.addLink("Wiki")
            let syncs = macs.b.syncs
            macs.b.launch()
            try await eventually { try macs.shared.document(of: macs.b).items.count == 2 }
            try await eventually { macs.b.store.state.entries.isEmpty }
            #expect(macs.b.syncs == syncs)
        }

        @Test("R9: once another folder is chosen, nothing about the old one is shown while it is left")
        func theOldFoldersStatusIsNotShown() async throws {
            let macs = try await jira()
            let id = try #require(macs.b.quicklinks.quicklinks.first).id
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: .app(bundleID: "com.example.app"))
            macs.a.bind(id, to: 2)
            await macs.a.sync()
            let editing = watchQuicklinks(of: macs.b)
            macs.b.start()
            try await quiet(macs.b)
            let coordinator = try #require(macs.b.coordinator)
            #expect(coordinator.status != nil)
            #expect(coordinator.conflicts.count == 1)

            // Chosen in the middle of a sync of the old folder; what follows is that sync, then leaving.
            let other = try SharedFolder()
            let source = try #require(editing.value)
            var stale = 0
            var snapshots = 0
            for index in source.count + 1...source.count + 9 {
                source.beforeSnapshot[index] = {
                    snapshots += 1
                    if coordinator.status != nil || !coordinator.conflicts.isEmpty { stale += 1 }
                }
            }
            source.beforeSnapshot[source.count] = { macs.b.choose(other.url) }
            macs.b.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await eventually { macs.b.store.state.folder == other.url.path }
            #expect(snapshots >= 2)
            #expect(stale == 0)
            try await quiet(macs.b)
            #expect(coordinator.status != nil)
        }

        @Test("Another folder chosen while a relaunch joins does not bring the old conflicts back")
        func theOldFoldersConflictsStayAwayWhileJoining() async throws {
            let macs = try await jira()
            let id = try #require(macs.b.quicklinks.quicklinks.first).id
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: .app(bundleID: "com.example.app"))
            macs.a.bind(id, to: 2)
            await macs.a.sync()
            macs.b.start()
            try await eventually { macs.b.messages.count == 1 }
            try await quiet(macs.b)
            await macs.b.relaunch()
            let other = try SharedFolder()
            // How many conflicts were listed at each look at the old folder after the choice.
            var seen: [Int] = []
            var chosen = false
            macs.b.wrap = { source in
                guard source.id == .quicklinks else { return source }
                let wrapped = EditingSource(source)
                for index in 0...9 {
                    wrapped.beforeSnapshot[index] = {
                        if chosen, macs.b.store.state.folder != other.url.path {
                            seen.append(macs.b.coordinator?.conflicts.count ?? -1)
                        }
                    }
                }
                if !chosen {
                    Task { @MainActor in
                        guard !chosen else { return }
                        chosen = true
                        macs.b.choose(other.url)
                    }
                }
                return wrapped
            }
            macs.b.launch()
            try await eventually { macs.b.store.state.folder == other.url.path }
            try await quiet(macs.b)
            #expect(!seen.isEmpty)
            #expect(seen.allSatisfy { $0 == 0 })
        }

        @Test("R9: a folder chosen and dropped again while leaving another is never written to")
        func aFolderDroppedWhileLeavingIsNeverWrittenTo() async throws {
            let macs = try await jira()
            let editing = watchQuicklinks(of: macs.a)
            macs.a.start()
            try await quiet(macs.a)
            let other = try SharedFolder()
            let source = try #require(editing.value)
            source.beforeSnapshot[source.count] = { macs.a.choose(nil) }
            macs.a.choose(other.url)
            try await eventually { macs.a.store.state.folder == nil }
            try await quiet(macs.a)
            #expect(!FileManager.default.fileExists(atPath: other.files.path))
            #expect(macs.a.coordinator?.status == nil)
        }

        @Test(
            "R9: without a folder nothing is written, and a relative path is none", arguments: [nil, "Sync"])
        func withoutAFolderNothingIsWritten(setting: String?) async throws {
            let shared = try SharedFolder()
            let mac = try await FolderSyncMac("A", in: shared)
            try mac.addLink("Jira")
            mac.settings.folderSyncFolder = setting
            mac.launch()
            try await Task.sleep(for: .milliseconds(300))
            mac.coordinator?.prepareForTermination()
            #expect(mac.syncs == 0)
            #expect(mac.coordinator?.status == nil)
            #expect(!FileManager.default.fileExists(atPath: mac.stateFile.path))
            #expect(!FileManager.default.fileExists(atPath: shared.files.path))
        }

        // MARK: Quitting and conflicts

        @Test("E42, R20: an edit made just before quitting has the time of the quit")
        func anEditMadeJustBeforeQuittingHasTheTimeOfTheQuit() async throws {
            let macs = try await jira()
            let id = try #require(macs.b.quicklinks.quicklinks.first).id
            macs.b.start()
            try await quiet(macs.b)
            macs.b.at(10)
            try macs.b.editLink(id, link: "https://b.example.com")
            macs.b.coordinator?.prepareForTermination()
            await macs.b.relaunch()

            macs.a.at(10, day: 1)
            try macs.a.editLink(id, link: "https://a.example.com")
            await macs.a.sync()
            macs.b.at(10, day: 2)
            macs.b.launch()
            try await quiet(macs.b)
            try await macs.settle([macs.a, macs.c])
            for mac in macs.all { #expect(mac.links == ["Jira|https://a.example.com"]) }
        }

        @Test("E8, E47, R17: a conflict is announced once, a relaunch included, and settles by itself")
        func aConflictIsAnnouncedOnce() async throws {
            let macs = try await jira()
            let id = try #require(macs.b.quicklinks.quicklinks.first).id
            // A snippet, as its hotkey never syncs.
            let owner = HotKeyAction.snippet(id: "/Snippets/mail.md")
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: owner)
            macs.b.hotKeys.displayName = { $0 == owner ? "Mail" : "Jira" }
            macs.b.start()
            try await quiet(macs.b)
            #expect(macs.b.messages.isEmpty)
            macs.at(10)
            macs.a.bind(id, to: 2)
            await macs.a.sync()
            try await eventually { !macs.b.messages.isEmpty }
            let conflict = HotKeyConflict(
                action: .quicklink(id: id), binding: FolderSyncMac.command(2), owner: owner)
            #expect(macs.b.coordinator?.conflicts == [conflict])
            #expect(macs.b.messages.count == 1)
            let message = try #require(macs.b.messages.first)
            #expect(message == "“Jira” can't use ⌘2: it conflicts with Mail")
            // Settings lists the same.
            #expect(macs.b.coordinator?.conflictMessages == [message])

            try await quiet(macs.b)
            let state = try Data(contentsOf: macs.b.stateFile)
            let files = try macs.shared.contents()
            let syncs = macs.b.syncs
            macs.b.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await quiet(macs.b)
            #expect(macs.b.syncs == syncs + 1)
            #expect(try Data(contentsOf: macs.b.stateFile) == state)
            #expect(try macs.shared.contents() == files)

            await macs.b.relaunch()
            macs.b.launch()
            try await eventually { macs.b.coordinator?.conflicts == [conflict] }
            try await quiet(macs.b)
            #expect(macs.b.messages.count == 1)

            macs.b.hotKeys.setBinding(nil, for: owner)
            try await eventually { macs.b.hotKey(id) == FolderSyncMac.command(2) }
            try await eventually { macs.b.coordinator?.conflicts == [] }
        }

        @Test("E60: an app that loses its hotkey to a quicklink is announced once, and listed")
        func anAppThatLosesItsHotkeyIsAnnounced() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true) { macs in
                try macs.a.addLink("Jira")
                for mac in macs.all { try mac.install("com.example.app") }
            }
            let jira = try #require(macs.a.quicklinks.quicklinks.first).id
            macs.b.hotKeys.displayName = { $0 == .quicklink(id: jira) ? "Jira" : "Safari" }
            macs.b.start()
            try await quiet(macs.b)
            macs.at(10)
            macs.b.bind(app: "com.example.app", to: 1)
            try await quiet(macs.b)
            macs.a.at(10, 5)
            macs.a.bind(jira, to: 1)
            await macs.a.sync()
            try await eventually { !macs.b.messages.isEmpty }
            try await quiet(macs.b)
            #expect(macs.b.messages == ["“Safari” can't use ⌘1: it conflicts with Jira"])
            #expect(macs.b.coordinator?.conflictMessages == macs.b.messages)
            #expect(macs.b.hotKey(app: "com.example.app") == nil)
        }

        // MARK: Apps that go

        @Test("R28: a change to the launcher's index syncs")
        func aChangeToTheIndexSyncs() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true) { macs in
                try macs.a.install("com.example.app")
                macs.a.aliases.setAlias("x", for: "com.example.app")
            }
            macs.b.start()
            try await quiet(macs.b)
            #expect(macs.b.aliases.aliases.isEmpty)
            try macs.b.install("com.example.app")
            try await eventually { macs.b.aliases.aliases == ["com.example.app": "x"] }
        }

        @Test(
            "E80: a hotkey Tinycast clears while its app is briefly gone comes back, and stays elsewhere",
            arguments: ["before the state opens", "between syncs", "during a sync"])
        func aHotkeyClearedWhileItsAppIsGoneComesBack(moment: String) async throws {
            let app = "com.example.app"
            let macs = try await ThreeMacs.joined(syncsSettings: true) { macs in
                for mac in macs.all { try mac.install(app) }
                macs.a.bind(app: app, to: 1)
            }
            let b = macs.b
            #expect(b.hotKey(app: app) == FolderSyncMac.command(1))
            var cleared = false
            func update() throws {
                try b.removeFromDisk(app)
                b.scan()
                cleared = b.hotKey(app: app) == nil
                try b.install(app)
            }
            macs.at(10)
            b.settings.folderSyncFolder = b.folder.path
            if moment == "before the state opens" {
                await b.relaunch()
                try b.launch(beforeScanEnds: update)
            } else {
                b.launch()
                try await quiet(b)
                if moment == "during a sync" {
                    b.beforeApply = {
                        b.beforeApply = {}
                        do { try update() } catch { Issue.record(error) }
                    }
                    b.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
                } else {
                    try update()
                }
            }
            try await eventually { cleared && b.hotKey(app: app) == FolderSyncMac.command(1) }
            try await quiet(b)
            try await macs.settle([macs.a, macs.c])
            for mac in macs.all { #expect(mac.hotKey(app: app) == FolderSyncMac.command(1)) }
        }

        @Test("R17: conflicts that appear together share one message")
        func conflictsThatAppearTogetherShareOneMessage() async throws {
            let macs = try await jira()
            let jira = try #require(macs.a.quicklinks.quicklinks.first).id
            let wiki = try macs.a.addLink("Wiki")
            macs.a.bind(jira, to: 1)
            macs.a.bind(wiki, to: 2)
            await macs.a.sync()
            macs.b.hotKeys.setBinding(FolderSyncMac.command(1), for: .app(bundleID: "com.example.one"))
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: .app(bundleID: "com.example.two"))
            macs.b.start()
            try await eventually { macs.b.coordinator?.conflicts.count == 2 }
            #expect(macs.b.messages.count == 1)
            let message = try #require(macs.b.messages.first)
            let listed = try #require(macs.b.coordinator?.conflictMessages)
            #expect(listed.count == 2)
            for name in ["com.example.one", "com.example.two"] {
                #expect(!message.contains(name))
                #expect(listed.contains { $0.contains(name) })
            }

            macs.b.choose(nil)
            try await eventually { macs.b.coordinator?.status == nil }
            #expect(macs.b.coordinator?.conflicts == [])
        }

        @Test("R17: a conflict with an item that has no hotkey here either isn't called a use of it")
        func aConflictWithABlockedItemIsNotCalledAUse() async throws {
            let macs = try await jira()
            let jira = try #require(macs.a.quicklinks.quicklinks.first).id
            let wiki = try macs.a.addLink("Wiki")
            macs.b.hotKeys.setBinding(FolderSyncMac.command(1), for: .app(bundleID: "com.example.app"))
            macs.a.at(10, 5)
            macs.a.bind(wiki, to: 1)
            await macs.a.sync()
            macs.b.start()
            try await eventually { macs.b.messages.count == 1 }
            macs.c.at(10)
            macs.c.bind(jira, to: 1)
            await macs.c.sync()
            try await eventually { macs.b.messages.count == 2 }
            #expect(macs.b.hotKey(wiki) == nil)
            for message in macs.b.messages {
                #expect(message.contains("conflicts with"))
                #expect(!message.contains("used by"))
            }
        }

        @Test("R10, R17: a told conflict this version can't read doesn't cost the rest of the state")
        func anUnreadableConflictKeepsTheState() async throws {
            let macs = try await jira()
            var state = try #require(
                try JSONSerialization.jsonObject(with: Data(contentsOf: macs.b.stateFile)) as? [String: Any])
            state["announcedConflicts"] = [["action": ["command": ["_0": "removed"]], "owner": [:]]]
            try JSONSerialization.data(withJSONObject: state).write(to: macs.b.stateFile)
            let known = macs.b.store.state.deviceID
            await macs.b.relaunch()
            #expect(macs.b.store.state.deviceID == known)
            #expect(macs.b.store.state.entries.count == 1)
        }

        @Test("R17: a launch that finds the folder missing doesn't announce a known conflict again")
        func aPausedLaunchKeepsWhatWasAnnounced() async throws {
            let macs = try await jira()
            let id = try #require(macs.b.quicklinks.quicklinks.first).id
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: .app(bundleID: "com.example.app"))
            macs.a.bind(id, to: 2)
            await macs.a.sync()
            macs.b.start()
            try await eventually { macs.b.messages.count == 1 }
            try await quiet(macs.b)
            await macs.b.relaunch()
            let away = macs.shared.url.appendingPathExtension("away")
            try FileManager.default.moveItem(at: macs.shared.url, to: away)
            let editing = watchQuicklinks(of: macs.b)
            macs.b.launch()
            try await eventually { macs.b.coordinator?.status == .paused }
            // It still holds, so Settings goes on listing it.
            #expect(macs.b.coordinator?.conflicts.map(\.action) == [.quicklink(id: id)])
            // Also after another folder was chosen and dropped again during a sync.
            try await quiet(macs.b)
            let source = try #require(editing.value)
            source.beforeSnapshot[source.count] = {
                macs.b.choose(macs.shared.url)
                macs.b.choose(macs.b.folder)
            }
            macs.b.wakeCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await eventually { source.beforeSnapshot.isEmpty }
            try await eventually { macs.b.coordinator?.status == .paused }
            try await quiet(macs.b)
            #expect(macs.b.coordinator?.conflicts.map(\.action) == [.quicklink(id: id)])
            try FileManager.default.moveItem(at: away, to: macs.shared.url)
            try await eventually { macs.b.coordinator?.status != .paused }
            try await quiet(macs.b)
            #expect(macs.b.coordinator?.conflicts.count == 1)
            try await quiet(macs.b)
            #expect(macs.b.messages.count == 1)
        }

        // MARK: The setting

        @Test("E30, R22: the folder is remembered, but not in backups or settings.json")
        func theFolderStaysOnThisMac() throws {
            let preferences = try ScratchDefaults("folder-sync-setting")
            func settings() -> AppSettings {
                AppSettings(defaults: preferences.defaults, domain: preferences.name)
            }
            #expect(settings().folderSyncFolder == nil)
            settings().folderSyncFolder = "~/Sync"
            #expect(settings().folderSyncFolder == "~/Sync")
            settings().folderSyncFolder = nil
            #expect(settings().folderSyncFolder == nil)
            let key = AppSettingsKey.folderSyncFolder
            #expect(SettingsBackupCoverage.deliberatelyExcluded[key.rawValue] != nil)
            // The fields a backup really has, not only the tables that describe them.
            let backup = try JSONDecoder().decode(SettingsBackup.SettingsData.self, from: Data("{}".utf8))
            let fields = Mirror(reflecting: backup).children.compactMap(\.label)
            #expect(fields.contains("clipboardEnabled"))
            let covered = Set(SettingsBackupCoverage.mirrored.keys)
                .union(SettingsBackupCoverage.externallySourced.keys)
            #expect(Set(fields) == covered)
            #expect(!SettingsBackupCoverage.mirrored.values.contains(key))
            #expect(!SettingsFileKey.allCases.contains { $0.rawValue.lowercased().contains("sync") })
        }

        // MARK: Helpers

        private func jira() async throws -> ThreeMacs {
            try await ThreeMacs.joined { try $0.a.addLink("Jira") }
        }

        private func watchQuicklinks(of mac: FolderSyncMac) -> Box<EditingSource> {
            let editing = Box<EditingSource>()
            mac.wrap = { source in
                guard source.id == .quicklinks else { return source }
                let wrapped = EditingSource(source)
                editing.value = wrapped
                return wrapped
            }
            return editing
        }

        private func eventually(
            _ condition: () throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            let deadline = ContinuousClock.now + .seconds(60)
            while ContinuousClock.now < deadline {
                if try condition() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            Issue.record("It never happened", sourceLocation: sourceLocation)
        }

        /// Until this Mac has synced and has had no reason to for longer than any change waits.
        private func quiet(
            _ mac: FolderSyncMac, sourceLocation: SourceLocation = #_sourceLocation
        ) async throws {
            func isBusy() -> Bool {
                guard let coordinator = mac.coordinator else { return false }
                return coordinator.isSyncing
                    || (coordinator.status == nil && mac.settings.folderSyncFolder != nil)
            }
            let deadline = ContinuousClock.now + .seconds(60)
            while ContinuousClock.now < deadline {
                let syncs = mac.syncs
                try await Task.sleep(for: .milliseconds(1500))
                if syncs == mac.syncs, !isBusy() { return }
            }
            Issue.record("It never settled", sourceLocation: sourceLocation)
        }
    }
}
