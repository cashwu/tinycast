import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// Notes and snippets taking their place in the synced folder.
    @Suite("Content folders")
    @MainActor
    struct ContentFolderTests {
        private typealias Kind = ContentFolderKind

        // MARK: Place

        @Test("E84: folders already in place change nothing at all")
        func foldersInPlaceChangeNothing() async throws {
            let mac = try ContentFolderMac()
            mac.settings.folderSyncFolder = mac.synced.path
            mac.settings.notesFolder = mac.syncedFolder(.notes).path
            mac.settings.snippetsFolder = mac.syncedFolder(.snippets).path
            try mac.write("plan", to: "Plan.md", in: mac.syncedFolder(.notes))
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: mac.syncedFolder(.snippets))
            try mac.write("old", to: "Old.md", in: mac.defaultFolder(.notes))
            mac.bind(1, to: "mail.md", in: mac.syncedFolder(.snippets))
            let before = try stamps(in: mac.synced)

            await mac.relaunch()

            #expect(try stamps(in: mac.synced) == before)
            #expect(mac.files(in: mac.defaultFolder(.notes)) == ["Old.md": "old"])
            #expect(mac.settings.notesFolder == mac.syncedFolder(.notes).path)
            #expect(mac.settings.snippetsFolder == mac.syncedFolder(.snippets).path)
            #expect(mac.hotKey("mail.md", in: mac.syncedFolder(.snippets)) == FolderSyncMac.command(1))
            #expect(mac.journals.isEmpty)
            #expect(mac.messages.isEmpty)
        }

        @Test("E85: without a synced folder the stored place or the default stays", arguments: [true, false])
        func withoutASyncedFolderNothingMoves(isCustom: Bool) async throws {
            let mac = try ContentFolderMac()
            if isCustom { mac.settings.notesFolder = mac.customFolder(.notes).path }
            let folder = isCustom ? mac.customFolder(.notes) : mac.defaultFolder(.notes)
            try mac.write("plan", to: "Plan.md", in: folder)
            await mac.relaunch()
            #expect(mac.notes.notesDirectory.path == folder.path)
            #expect(mac.files(in: folder) == ["Plan.md": "plan"])
            #expect(mac.files(in: mac.synced) == [:])
        }

        // MARK: Bringing files in

        @Test("E86, E95: what is in the default folders moves in, and the originals go to the Trash")
        func theDefaultFoldersMoveIn() async throws {
            let mac = try ContentFolderMac()
            try mac.write("plan", to: "Plan.md", in: mac.defaultFolder(.notes))
            try mac.write("pixels", to: "image.png", in: mac.defaultFolder(.notes))
            try mac.write("hidden", to: ".hidden.md", in: mac.defaultFolder(.notes))
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: mac.defaultFolder(.snippets))
            let day = Date(timeIntervalSince1970: 1_700_000_000)
            try FileManager.default.setAttributes(
                [.modificationDate: day],
                ofItemAtPath: mac.defaultFolder(.notes).appending(path: "Plan.md").path)
            await mac.start()

            await mac.choose(mac.synced)

            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["Plan.md": "plan"])
            #expect(mac.files(in: mac.syncedFolder(.snippets)) == ["mail.md": mac.snippet("Mail")])
            let moved = try FileManager.default.attributesOfItem(
                atPath: mac.syncedFolder(.notes).appending(path: "Plan.md").path)
            #expect(moved[.modificationDate] as? Date == day)
            #expect(
                mac.files(in: mac.defaultFolder(.notes)) == ["image.png": "pixels", ".hidden.md": "hidden"])
            #expect(mac.files(in: mac.defaultFolder(.snippets)) == [:])
            #expect(mac.files(in: mac.trash) == ["Plan.md": "plan", "mail.md": mac.snippet("Mail")])
            #expect(mac.notes.notesDirectory.path == mac.syncedFolder(.notes).path)
            #expect(mac.snippets.snippets.map(\.snippet.name) == ["Mail"])
            #expect(mac.journals.isEmpty)
            #expect(mac.messages.isEmpty)
        }

        @Test("E87: a folder the user chose is copied and stays as it is")
        func aChosenFolderIsCopied() async throws {
            let mac = try ContentFolderMac()
            mac.settings.notesFolder = mac.customFolder(.notes).path
            try mac.write("plan", to: "Plan.md", in: mac.customFolder(.notes))
            let before = try stamps(in: mac.custom)
            await mac.relaunch()
            await mac.choose(mac.synced)
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["Plan.md": "plan"])
            #expect(try stamps(in: mac.custom) == before)
            #expect(mac.files(in: mac.trash) == [:])
        }

        @Test("E88: equal files become one, different ones both stay", arguments: Kind.allCases)
        func filesOfOneName(kind: ContentFolderKind) async throws {
            let mac = try ContentFolderMac()
            try mac.write("same", to: "A.md", in: mac.defaultFolder(kind))
            try mac.write("mine", to: "Todo.md", in: mac.defaultFolder(kind))
            try mac.write("same", to: "A.md", in: mac.syncedFolder(kind))
            try mac.write("theirs", to: "Todo.md", in: mac.syncedFolder(kind))
            let theirs = try stamps(in: mac.syncedFolder(kind))
            await mac.start()
            await mac.choose(mac.synced)

            let renamed = kind == .notes ? "Todo 2.md" : "Todo-2.md"
            #expect(
                mac.files(in: mac.syncedFolder(kind))
                    == ["A.md": "same", "Todo.md": "theirs", renamed: "mine"])
            let after = try stamps(in: mac.syncedFolder(kind))
            #expect(theirs.allSatisfy { after[$0.key] == $0.value })
            #expect(mac.files(in: mac.defaultFolder(kind)) == [:])
        }

        @Test("E88: names that differ only in case are the same name")
        func namesThatDifferInCase() async throws {
            let mac = try ContentFolderMac()
            try mac.write("mine", to: "todo.md", in: mac.defaultFolder(.notes))
            try mac.write("theirs", to: "Todo.md", in: mac.syncedFolder(.notes))
            await mac.start()
            await mac.choose(mac.synced)
            #expect(
                mac.files(in: mac.syncedFolder(.notes)) == ["Todo.md": "theirs", "todo 2.md": "mine"])
        }

        @Test("E108: two equal files each keep a file of their own")
        func equalFilesStayApart() async throws {
            let mac = try ContentFolderMac()
            mac.settings.notesFolder = mac.customFolder(.notes).path
            try mac.write("x", to: "Todo.md", in: mac.customFolder(.notes))
            try mac.write("x", to: "Todo 2.md", in: mac.customFolder(.notes))
            try mac.write("bad", to: "Unreadable.md", in: mac.customFolder(.notes))
            try mac.write("theirs", to: "Todo.md", in: mac.syncedFolder(.notes))
            let blocked = mac.customFolder(.notes).appending(path: "Unreadable.md")
            try mac.setPermissions(0, on: blocked)
            await mac.relaunch()
            await mac.choose(mac.synced)
            #expect(
                mac.files(in: mac.syncedFolder(.notes))
                    == ["Todo.md": "theirs", "Todo 2.md": "x", "Todo 3.md": "x"])

            try mac.write("y", to: "Todo.md", in: mac.customFolder(.notes))
            try mac.setPermissions(0o644, on: blocked)
            mac.coordinator.run()
            await mac.settle()
            #expect(
                mac.files(in: mac.syncedFolder(.notes))
                    == ["Todo.md": "theirs", "Todo 2.md": "x", "Todo 3.md": "y", "Unreadable.md": "bad"])
        }

        // MARK: Interruptions

        @Test("E89, E101: an interrupted move picks up where it was, without a second copy")
        func anInterruptedMovePicksUp() async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.snippets)
            for name in ["a", "b", "z"] { try mac.write(mac.snippet(name), to: "\(name).md", in: folder) }
            mac.bind(1, to: "a.md", in: folder)
            try mac.setPermissions(0, on: folder.appending(path: "z.md"))
            await mac.start()
            await mac.choose(mac.synced)

            #expect(mac.files(in: mac.syncedFolder(.snippets))?.count == 2)
            #expect(mac.snippets.snippetsDirectory.path == folder.path)
            #expect(mac.settings.snippetsFolder == nil)
            #expect(mac.files(in: mac.trash) == [:])
            #expect(mac.messages.count == 1)
            mac.coordinator.run()
            await mac.settle()
            #expect(mac.messages.count == 1)

            try mac.write(mac.snippet("edited"), to: "a.md", in: folder)
            await mac.relaunch()
            #expect(mac.hotKey("a.md", in: folder) == FolderSyncMac.command(1))

            try mac.setPermissions(0o644, on: folder.appending(path: "z.md"))
            // What the user would see happen by itself.
            try await mac.retries.next().release()
            await wait(until: { mac.settings.snippetsFolder != nil })
            await mac.settle()

            #expect(
                mac.files(in: mac.syncedFolder(.snippets))
                    == ["a.md": mac.snippet("edited"), "b.md": mac.snippet("b"), "z.md": mac.snippet("z")])
            #expect(mac.files(in: folder) == [:])
            #expect(mac.hotKey("a.md", in: mac.syncedFolder(.snippets)) == FolderSyncMac.command(1))
            #expect(mac.journals.isEmpty)
        }

        @Test("R35: a copy another Mac changed meanwhile is kept, and so is a later change here")
        func aCopyChangedOnBothSides() async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.notes)
            for name in ["Both", "Theirs", "Zed"] { try mac.write("old", to: "\(name).md", in: folder) }
            try mac.setPermissions(0, on: folder.appending(path: "Zed.md"))
            await mac.start()
            await mac.choose(mac.synced)
            for name in ["Both", "Theirs"] {
                try mac.write("theirs", to: "\(name).md", in: mac.syncedFolder(.notes))
            }
            try mac.write("mine", to: "Both.md", in: folder)
            try mac.setPermissions(0o644, on: folder.appending(path: "Zed.md"))
            mac.coordinator.run()
            await mac.settle()
            #expect(
                mac.files(in: mac.syncedFolder(.notes))
                    == ["Both.md": "theirs", "Both 2.md": "mine", "Theirs.md": "theirs", "Zed.md": "old"])
        }

        @Test("E100: a change made after the switch comes along before its original goes")
        func aLateChangeComesAlong() async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.notes)
            for name in ["Late", "Gone", "Edited"] { try mac.write("old", to: "\(name).md", in: folder) }
            await mac.start()
            mac.trashFails = true
            await mac.choose(mac.synced)
            #expect(mac.notes.notesDirectory.path == mac.syncedFolder(.notes).path)
            #expect(mac.journals.count == 1)

            try mac.write("late", to: "Late.md", in: folder)
            try mac.write("new", to: "New.md", in: folder)
            try mac.write("edited", to: "Edited.md", in: mac.syncedFolder(.notes))
            try FileManager.default.removeItem(at: mac.syncedFolder(.notes).appending(path: "Gone.md"))
            mac.trashFails = false
            await mac.relaunch()

            #expect(
                mac.files(in: mac.syncedFolder(.notes))
                    == ["Late.md": "late", "New.md": "new", "Edited.md": "edited"])
            #expect(mac.files(in: folder) == ["Gone.md": "old", "Edited.md": "old"])
            #expect(mac.files(in: mac.trash) == ["Late.md": "late", "New.md": "new"])
            #expect(mac.journals.isEmpty)
        }

        @Test("E100: a late change reaches the note that is open")
        func aLateChangeReachesTheOpenNote() async throws {
            let mac = try ContentFolderMac()
            try mac.write("old", to: "Late.md", in: mac.defaultFolder(.notes))
            await mac.start()
            #expect(await mac.notes.start())
            mac.trashFails = true
            await mac.choose(mac.synced)
            #expect(mac.notes.source == "old")
            try mac.write("late", to: "Late.md", in: mac.defaultFolder(.notes))
            mac.trashFails = false
            mac.coordinator.run()
            await mac.settle()
            #expect(mac.notes.source == "late")
        }

        @Test("R35: a file whose name changed only in case before its turn makes no second copy")
        func aNameThatChangedInCase() async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.notes)
            for name in ["A", "Z"] { try mac.write(name, to: "\(name).md", in: folder) }
            try mac.setPermissions(0, on: folder.appending(path: "Z.md"))
            await mac.start()
            await mac.choose(mac.synced)
            let file = ContentFolderMove.journalFile(of: .notes, applicationSupport: mac.support)
            var journal = try #require(ContentFolderMove.journal(at: file))
            journal.copies["A.md"]?.isDone = false
            try JSONEncoder().encode(journal).write(to: file)
            try FileManager.default.moveItem(
                at: folder.appending(path: "A.md"), to: folder.appending(path: "a.md"))
            try mac.setPermissions(0o644, on: folder.appending(path: "Z.md"))
            await mac.relaunch()
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["A.md": "A", "Z.md": "Z"])
        }

        @Test("R34: a failure is told once for a folder, and again after choosing one")
        func aFailureIsToldOnce() async throws {
            let mac = try ContentFolderMac()
            try mac.write("a", to: "A.md", in: mac.defaultFolder(.notes))
            try mac.setPermissions(0, on: mac.defaultFolder(.notes).appending(path: "A.md"))
            await mac.start()
            await mac.choose(mac.synced)
            mac.coordinator.run()
            await mac.settle()
            #expect(mac.messages.count == 1)
            await mac.choose(mac.custom)
            #expect(mac.messages.count == 2)
            await mac.choose(nil)
            await mac.choose(mac.custom)
            #expect(mac.messages.count == 3)
        }

        @Test("E109: stopping midway and choosing the folder again makes no second copy")
        func stoppingMidway() async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.notes)
            try mac.write("old", to: "A.md", in: folder)
            try mac.write("z", to: "Z.md", in: folder)
            try mac.setPermissions(0, on: folder.appending(path: "Z.md"))
            await mac.start()
            await mac.choose(mac.synced)
            await mac.choose(nil)
            #expect(mac.notes.notesDirectory.path == folder.path)
            #expect(mac.files(in: mac.trash) == [:])

            try mac.write("new", to: "A.md", in: folder)
            try mac.setPermissions(0o644, on: folder.appending(path: "Z.md"))
            await mac.choose(mac.synced)
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["A.md": "new", "Z.md": "z"])
        }

        @Test("R35: a file deleted before its turn doesn't hold up the others", arguments: [true, false])
        func aFileDeletedBeforeItsTurn(isUpdate: Bool) async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.notes)
            for name in ["A", "Z"] { try mac.write(name, to: "\(name).md", in: folder) }
            try mac.setPermissions(0, on: folder.appending(path: "Z.md"))
            await mac.start()
            await mac.choose(mac.synced)
            let file = ContentFolderMove.journalFile(of: .notes, applicationSupport: mac.support)
            var journal = try #require(ContentFolderMove.journal(at: file))
            var copy = try #require(journal.copies["A.md"])
            copy.isDone = false
            copy.replacing = isUpdate ? copy.version : nil
            copy.version = "planned"
            journal.copies["A.md"] = copy
            try JSONEncoder().encode(journal).write(to: file)
            try FileManager.default.removeItem(at: folder.appending(path: "A.md"))
            try mac.setPermissions(0o644, on: folder.appending(path: "Z.md"))
            await mac.relaunch()
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["A.md": "A", "Z.md": "Z"])
            #expect(mac.notes.notesDirectory.path == mac.syncedFolder(.notes).path)
            #expect(mac.journals.isEmpty)
        }

        @Test("E96: stopping while files are coming in leaves everything where it was")
        func stoppingWhileFilesComeIn() async throws {
            let mac = try ContentFolderMac()
            for index in 1...50 {
                try mac.write("note \(index)", to: "\(index).md", in: mac.defaultFolder(.notes))
            }
            await mac.start()
            mac.settings.folderSyncFolder = mac.synced.path
            mac.coordinator.run()
            await wait(until: { mac.journals.contains("notes-move.json") })
            mac.settings.folderSyncFolder = nil
            mac.coordinator.run()
            await mac.settle()
            #expect(mac.journals.contains("notes-move.json"))
            #expect(mac.notes.notesDirectory.path == mac.defaultFolder(.notes).path)
            #expect(mac.settings.notesFolder == nil)
            #expect(mac.files(in: mac.defaultFolder(.notes))?.count == 50)
            #expect(mac.files(in: mac.trash) == [:])
            await mac.choose(mac.synced)
            #expect(mac.files(in: mac.syncedFolder(.notes))?.count == 50)
            #expect(mac.files(in: mac.trash)?.count == 50)
        }

        // MARK: Folders that come and go

        @Test("E95: a synced folder reached through a link gets its subfolders")
        func aSyncedFolderBehindALink() async throws {
            let mac = try ContentFolderMac()
            let link = mac.root.appending(path: "Link", directoryHint: .notDirectory)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: mac.synced)
            try mac.write("plan", to: "Plan.md", in: mac.defaultFolder(.notes))
            await mac.start()
            await mac.choose(link)
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["Plan.md": "plan"])
            #expect(mac.files(in: mac.syncedFolder(.snippets)) == [:])
            #expect(mac.files(in: mac.trash) == ["Plan.md": "plan"])
            #expect(mac.notes.notesDirectory.path == mac.syncedFolder(.notes).path)
            #expect(mac.messages.isEmpty)
            #expect(mac.journals.isEmpty)
        }

        @Test("E94: a synced folder that is gone is waited for, and never created")
        func aMissingFolderIsWaitedFor() async throws {
            let mac = try ContentFolderMac()
            try mac.write("plan", to: "Plan.md", in: mac.defaultFolder(.notes))
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: mac.defaultFolder(.snippets))
            mac.bind(1, to: "mail.md", in: mac.defaultFolder(.snippets))
            try FileManager.default.removeItem(at: mac.synced)
            await mac.start()
            await mac.choose(mac.synced)
            #expect(!FileManager.default.fileExists(atPath: mac.synced.path))
            #expect(mac.notes.notesDirectory.path == mac.defaultFolder(.notes).path)
            #expect(mac.messages.isEmpty)

            try FileManager.default.createDirectory(at: mac.synced, withIntermediateDirectories: false)
            mac.coordinator.run()
            await mac.settle()
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["Plan.md": "plan"])

            let away = mac.root.appending(path: "Away")
            try FileManager.default.moveItem(at: mac.synced, to: away)
            await mac.relaunch()
            #expect(await mac.notes.create(source: "new") == false)
            #expect(!FileManager.default.fileExists(atPath: mac.synced.path))
            #expect(mac.hotKey("mail.md", in: mac.syncedFolder(.snippets)) == FolderSyncMac.command(1))

            try FileManager.default.moveItem(at: away, to: mac.synced)
            await mac.relaunch()
            #expect(mac.snippets.snippets.map(\.snippet.name) == ["Mail"])
            #expect(mac.hotKey("mail.md", in: mac.syncedFolder(.snippets)) == FolderSyncMac.command(1))
        }

        @Test("E96: after stopping, the same files stay in use")
        func stoppingKeepsTheFiles() async throws {
            let mac = try ContentFolderMac()
            try mac.write("plan", to: "Plan.md", in: mac.defaultFolder(.notes))
            await mac.start()
            await mac.choose(mac.synced)
            await mac.choose(nil)
            #expect(mac.notes.notesDirectory.path == mac.syncedFolder(.notes).path)
            await mac.relaunch()
            #expect(mac.notes.notesDirectory.path == mac.syncedFolder(.notes).path)
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["Plan.md": "plan"])
        }

        @Test("E107: stopping while the folder is gone doesn't put an empty one in its place")
        func stoppingWhileTheFolderIsGone() async throws {
            let mac = try ContentFolderMac()
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: mac.defaultFolder(.snippets))
            mac.bind(1, to: "mail.md", in: mac.defaultFolder(.snippets))
            await mac.start()
            await mac.choose(mac.synced)
            let away = mac.root.appending(path: "Away")
            try FileManager.default.moveItem(at: mac.synced, to: away)
            await mac.choose(nil)
            await mac.relaunch()
            #expect(!FileManager.default.fileExists(atPath: mac.synced.path))
            #expect(mac.hotKey("mail.md", in: mac.syncedFolder(.snippets)) == FolderSyncMac.command(1))
            try FileManager.default.moveItem(at: away, to: mac.synced)
            await mac.relaunch()
            #expect(mac.snippets.snippets.count == 1)
        }

        @Test("E97: another synced folder gets a copy of what is in the first")
        func anotherSyncedFolder() async throws {
            let mac = try ContentFolderMac()
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: mac.defaultFolder(.snippets))
            mac.bind(1, to: "mail.md", in: mac.defaultFolder(.snippets))
            await mac.start()
            await mac.choose(mac.synced)
            await mac.choose(mac.custom)
            for folder in [mac.syncedFolder(.snippets), mac.customFolder(.snippets)] {
                #expect(mac.files(in: folder) == ["mail.md": mac.snippet("Mail")])
            }
            #expect(mac.hotKey("mail.md", in: mac.customFolder(.snippets)) == FolderSyncMac.command(1))

            let renamed = mac.root.appending(path: "Renamed", directoryHint: .isDirectory)
            try FileManager.default.moveItem(at: mac.custom, to: renamed)
            await mac.choose(renamed)
            let snippets = renamed.appending(path: "Snippets")
            #expect(mac.files(in: snippets) == ["mail.md": mac.snippet("Mail")])
            #expect(mac.hotKey("mail.md", in: snippets) == FolderSyncMac.command(1))
            #expect(!FileManager.default.fileExists(atPath: mac.custom.path))
        }

        @Test("E104: a folder that is away comes along once it is back")
        func aSourceThatIsAway() async throws {
            let mac = try ContentFolderMac()
            mac.settings.notesFolder = mac.customFolder(.notes).path
            await mac.relaunch()
            await mac.choose(mac.synced)
            #expect(mac.notes.notesDirectory.path == mac.syncedFolder(.notes).path)
            #expect(mac.messages.isEmpty)
            try mac.write("plan", to: "Plan.md", in: mac.customFolder(.notes))
            await mac.relaunch()
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["Plan.md": "plan"])
            #expect(mac.files(in: mac.customFolder(.notes)) == ["Plan.md": "plan"])
            #expect(mac.journals.isEmpty)
        }

        // MARK: Links and folders in each other

        @Test("E98: one folder under two paths only changes its path")
        func oneFolderUnderTwoPaths() async throws {
            let mac = try ContentFolderMac()
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: mac.defaultFolder(.snippets))
            mac.bind(1, to: "mail.md", in: mac.defaultFolder(.snippets))
            try FileManager.default.createSymbolicLink(
                at: mac.syncedFolder(.snippets), withDestinationURL: mac.defaultFolder(.snippets))
            let before = try stamps(in: mac.defaultFolder(.snippets))
            await mac.start()
            await mac.choose(mac.synced)
            #expect(try stamps(in: mac.defaultFolder(.snippets)) == before)
            #expect(mac.files(in: mac.trash) == [:])
            #expect(mac.hotKey("mail.md", in: mac.defaultFolder(.snippets)) == FolderSyncMac.command(1))
            #expect(mac.journals.isEmpty)
            #expect(mac.messages.isEmpty)
        }

        @Test("E98: a folder that turns out to be the source itself loses nothing")
        func aFolderMovedIntoItself() throws {
            let mac = try ContentFolderMac()
            let folder = mac.syncedFolder(.notes)
            try mac.write("plan", to: "Plan.md", in: folder)
            let before = try stamps(in: mac.synced)
            let move = ContentFolderMove(
                kind: .notes, source: folder, folder: mac.synced, destination: folder, isDefaultSource: true,
                journalFile: ContentFolderMove.journalFile(of: .notes, applicationSupport: mac.support),
                trash: { _ in Issue.record("An original went to the Trash") })
            #expect(try move.bring().names == ["Plan.md": "Plan.md"])
            #expect(try move.finish() != nil)
            #expect(try stamps(in: mac.synced) == before)
        }

        @Test("E98: folders inside each other are copied, never emptied")
        func foldersInsideEachOther() async throws {
            let mac = try ContentFolderMac()
            try mac.write("plan", to: "Plan.md", in: mac.defaultFolder(.notes))
            let inner = mac.defaultFolder(.notes).appending(path: "Inner")
            try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: false)
            await mac.start()
            await mac.choose(inner)
            #expect(mac.files(in: inner.appending(path: "Notes")) == ["Plan.md": "plan"])
            #expect(mac.files(in: mac.defaultFolder(.notes))?["Plan.md"] == "plan")
            #expect(mac.files(in: mac.trash) == [:])
        }

        @Test("E99: links stay where they are, and one leading out of the synced folder isn't followed")
        func linksAreNotFollowed() async throws {
            let mac = try ContentFolderMac()
            try mac.write("outside", to: "Outside.md", in: mac.custom)
            try mac.write("plan", to: "Plan.md", in: mac.defaultFolder(.notes))
            let link = mac.defaultFolder(.notes).appending(path: "Link.md")
            try FileManager.default.createSymbolicLink(
                at: link, withDestinationURL: mac.custom.appending(path: "Outside.md"))
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: mac.defaultFolder(.snippets))
            try FileManager.default.createSymbolicLink(
                at: mac.syncedFolder(.snippets), withDestinationURL: mac.custom)
            await mac.start()
            await mac.choose(mac.synced)

            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["Plan.md": "plan"])
            #expect(mac.files(in: mac.defaultFolder(.notes)) == ["Link.md": "outside"])
            #expect(mac.files(in: mac.custom) == ["Outside.md": "outside"])
            #expect(mac.snippets.snippetsDirectory.path == mac.defaultFolder(.snippets).path)
            #expect(mac.messages.count == 1)
        }

        // MARK: What belongs to a snippet

        @Test("E90: everything attached to a snippet follows its file")
        func whatBelongsToASnippetFollows() async throws {
            let mac = try ContentFolderMac()
            let old = mac.defaultFolder(.snippets)
            let new = mac.syncedFolder(.snippets)
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: old)
            try mac.write(mac.snippet("Mine"), to: "todo.md", in: old)
            try mac.write(mac.snippet("Theirs"), to: "todo.md", in: new)
            let key = ContentFolderMac.key("todo.md", in: old)
            mac.bind(1, to: "mail.md", in: old)
            mac.bind(2, to: "todo.md", in: old)
            mac.aliases.setAlias("t", for: key)
            mac.favorites.replace(keys: ["first", key, "last"])
            mac.visibility.setItemVisible(false, forKey: key)
            mac.ranking.visit(itemKey: key, query: "to")
            await mac.start()
            await mac.choose(mac.synced)
            await mac.relaunch()

            let moved = ContentFolderMac.key("todo-2.md", in: new)
            #expect(mac.hotKey("mail.md", in: new) == FolderSyncMac.command(1))
            #expect(mac.hotKey("todo-2.md", in: new) == FolderSyncMac.command(2))
            #expect(mac.hotKeys.boundSnippetIDs.count == 2)
            #expect(mac.aliases.aliases == [moved: "t"])
            #expect(mac.favorites.keys == ["first", moved, "last"])
            #expect(mac.visibility.hiddenItemKeys == [moved])
            #expect(mac.ranking.visits.keys.sorted() == [moved])
        }

        @Test("E91: a quit between the switch and the shortcuts is made up for at launch")
        func aQuitBeforeTheShortcutsMoved() async throws {
            let mac = try ContentFolderMac()
            let old = mac.defaultFolder(.snippets)
            let new = mac.syncedFolder(.snippets)
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: old)
            await mac.start()
            mac.trashFails = true
            await mac.choose(mac.synced)
            #expect(mac.snippets.snippetsDirectory.path == new.path)
            mac.bind(1, to: "mail.md", in: old)
            mac.aliases.setAlias("m", for: ContentFolderMac.key("mail.md", in: old))
            await mac.relaunch()
            #expect(mac.hotKey("mail.md", in: new) == FolderSyncMac.command(1))
            #expect(mac.aliases.aliases == [ContentFolderMac.key("mail.md", in: new): "m"])
        }

        @Test("E105: a load running while late files arrive doesn't cost them their shortcuts")
        func aLoadWhileFilesArrive() async throws {
            let mac = try ContentFolderMac()
            let old = mac.defaultFolder(.snippets)
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: old)
            await mac.start()
            mac.trashFails = true
            await mac.choose(mac.synced)
            try mac.write(mac.snippet("Late"), to: "late.md", in: old)
            mac.bind(1, to: "late.md", in: old)
            mac.trashFails = false
            await mac.relaunch()
            #expect(mac.hotKey("late.md", in: mac.syncedFolder(.snippets)) == FolderSyncMac.command(1))
            #expect(mac.snippets.snippets.count == 2)
            #expect(!mac.coordinator.keepsSnippetShortcuts)
        }

        @Test("E106: a snippet being written holds the switch until its folder has it")
        func aSnippetBeingWritten() async throws {
            let mac = try ContentFolderMac()
            let old = mac.defaultFolder(.snippets)
            for name in ["mail", "other"] { try mac.write(mac.snippet(name), to: "\(name).md", in: old) }
            mac.bind(1, to: "other.md", in: old)
            await mac.start()
            var record = try #require(mac.snippets.snippets.first { $0.snippet.name == "mail" })
            record.snippet.text = "newest"
            let edited = record
            async let saved = mac.snippets.save(edited)
            await Task.yield()
            await mac.choose(mac.synced)
            _ = try await saved
            let created = try await mac.snippets.create(Snippet(name: "fresh", text: "new"))
            #expect(created.fileURL.deletingLastPathComponent().path == mac.syncedFolder(.snippets).path)
            #expect(await mac.snippets.refresh())
            #expect(
                Set(mac.snippets.snippets.map(\.snippet.text)) == ["newest", "text of other", "new"])
            #expect(mac.hotKey("other.md", in: mac.syncedFolder(.snippets)) == FolderSyncMac.command(1))
        }

        @Test("E106: a snippet made before the folder has listed doesn't pass for all there is")
        func aSnippetMadeBeforeTheFolderListed() async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.snippets)
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: folder)
            mac.bind(1, to: "mail.md", in: folder)
            try mac.setPermissions(0o333, on: folder)
            await mac.start()
            guard case .failed = mac.snippets.state else {
                Issue.record("The folder listed")
                return
            }
            _ = try await mac.snippets.create(Snippet(name: "New", text: "new"))
            #expect(mac.hotKey("mail.md", in: folder) == FolderSyncMac.command(1))
            try mac.setPermissions(0o755, on: folder)
            #expect(await mac.snippets.refresh())
            #expect(mac.snippets.snippets.count == 2)
            #expect(mac.hotKey("mail.md", in: folder) == FolderSyncMac.command(1))
        }

        @Test("E89: a copy finished just before a quit counts as finished")
        func aCopyTheJournalMissed() async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.notes)
            for name in ["A", "Z"] { try mac.write(name, to: "\(name).md", in: folder) }
            try mac.setPermissions(0, on: folder.appending(path: "Z.md"))
            await mac.start()
            await mac.choose(mac.synced)
            let file = ContentFolderMove.journalFile(of: .notes, applicationSupport: mac.support)
            var journal = try #require(ContentFolderMove.journal(at: file))
            journal.copies["A.md"]?.isDone = false
            try JSONEncoder().encode(journal).write(to: file)
            try mac.setPermissions(0o644, on: folder.appending(path: "Z.md"))
            await mac.relaunch()
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["A.md": "A", "Z.md": "Z"])
        }

        @Test("E103: a synced folder that is away isn't an empty library to back up")
        func aFolderThatIsAwayIsNotEmpty() throws {
            let mac = try ContentFolderMac()
            let notes = mac.syncedFolder(.notes)
            #expect(BackupComposer.canBeUnused(notes, isDefault: false, syncedFolder: mac.synced))
            #expect(!BackupComposer.canBeUnused(notes, isDefault: false, syncedFolder: nil))
            #expect(!BackupComposer.canBeUnused(mac.custom, isDefault: false, syncedFolder: mac.synced))
            #expect(BackupComposer.canBeUnused(mac.defaultFolder(.notes), isDefault: true, syncedFolder: nil))
            try FileManager.default.removeItem(at: mac.synced)
            #expect(!BackupComposer.canBeUnused(notes, isDefault: false, syncedFolder: mac.synced))
        }

        @Test("E106: a snippet made while the folder is loading doesn't pass for all there is")
        func aSnippetMadeWhileLoading() async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.snippets)
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: folder)
            mac.bind(1, to: "mail.md", in: folder)
            let snippets = mac.snippets
            async let loaded: Void = snippets.start()
            await wait(until: { snippets.state != .idle })
            _ = try await snippets.create(Snippet(name: "New", text: "new"))
            await loaded
            #expect(await snippets.refresh())
            #expect(snippets.snippets.count == 2)
            #expect(mac.hotKey("mail.md", in: folder) == FolderSyncMac.command(1))
        }

        @Test("R36: a shortcut whose snippet stayed behind is cleared once the move is done")
        func aShortcutLeftBehindIsCleared() async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.snippets)
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: folder)
            try mac.write(mac.snippet("Linked"), to: "linked.md", in: mac.custom)
            try FileManager.default.createSymbolicLink(
                at: folder.appending(path: "linked.md"),
                withDestinationURL: mac.custom.appending(path: "linked.md"))
            mac.bind(1, to: "mail.md", in: folder)
            mac.bind(2, to: "linked.md", in: folder)
            await mac.start()
            #expect(mac.hotKeys.boundSnippetIDs.count == 2)
            await mac.choose(mac.synced)
            #expect(
                mac.hotKeys.boundSnippetIDs
                    == [mac.syncedFolder(.snippets).appending(path: "mail.md").path])
        }

        @Test("E110: with snippets turned off, everything still moves in")
        func withSnippetsOff() async throws {
            let mac = try ContentFolderMac()
            try mac.write("plan", to: "Plan.md", in: mac.defaultFolder(.notes))
            try mac.write(mac.snippet("Mail"), to: "mail.md", in: mac.defaultFolder(.snippets))
            mac.coordinator.start()
            await mac.choose(mac.synced)
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["Plan.md": "plan"])
            #expect(mac.files(in: mac.syncedFolder(.snippets)) == ["mail.md": mac.snippet("Mail")])
            #expect(mac.snippets.state == .idle)
            #expect(mac.journals.isEmpty)
        }

        // MARK: Notes in use

        @Test("E92: an unsaved draft moves along, and its note stays open")
        func anUnsavedDraftMovesAlong() async throws {
            let mac = try ContentFolderMac()
            try mac.write("mine", to: "Todo.md", in: mac.defaultFolder(.notes))
            try mac.write("theirs", to: "Todo.md", in: mac.syncedFolder(.notes))
            await mac.start()
            #expect(await mac.notes.start())
            let epoch = mac.notes.editorEpoch
            mac.notes.updateSource("draft")
            mac.settings.folderSyncFolder = mac.synced.path
            mac.coordinator.run()
            // Typing goes on while the files are brought in.
            for index in 1...20 {
                await Task.yield()
                mac.notes.updateSource("draft \(index)")
            }
            await mac.settle()
            #expect(mac.notes.source == "draft 20")
            #expect(mac.notes.activeID == NoteID(rawValue: "Todo 2.md"))
            #expect(mac.notes.editorEpoch == epoch)
            mac.notes.updateSource("after")
            #expect(await mac.notes.flush())
            #expect(
                mac.files(in: mac.syncedFolder(.notes)) == ["Todo.md": "theirs", "Todo 2.md": "after"])
            #expect(mac.files(in: mac.defaultFolder(.notes)) == [:])
            #expect(mac.files(in: mac.trash) == ["Todo.md": "draft 20"])
        }

        @Test("E93: a draft its folder can't take keeps the notes where they are")
        func aDraftThatCannotBeSaved() async throws {
            let mac = try ContentFolderMac()
            let folder = mac.defaultFolder(.notes)
            try mac.write("old", to: "Todo.md", in: folder)
            await mac.start()
            #expect(await mac.notes.start())
            mac.notes.updateSource("draft")
            try mac.setPermissions(0o555, on: folder)
            defer { try? mac.setPermissions(0o755, on: folder) }
            await mac.choose(mac.synced)
            #expect(mac.notes.notesDirectory.path == folder.path)
            #expect(mac.notes.source == "draft")
            try mac.setPermissions(0o755, on: folder)
            #expect(await mac.notes.retrySave())
            mac.coordinator.run()
            await mac.settle()
            #expect(mac.files(in: mac.syncedFolder(.notes)) == ["Todo.md": "draft"])
            #expect(mac.notes.source == "draft")
        }
    }
}

/// Until something on another thread shows; the expectations after it tell when it never did.
@MainActor
private func wait(until isMet: () -> Bool) async {
    let end = ContinuousClock.now + .seconds(10)
    while !isMet(), ContinuousClock.now < end { await Task.yield() }
}

/// Every file's bytes and modification date by path, to tell a rewrite from no write at all.
private func stamps(in folder: URL) throws -> [String: [AnyHashable]] {
    var stamps: [String: [AnyHashable]] = [:]
    for name in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
        let path = folder.appending(path: name).path
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { continue }
        let modified = try #require(attributes[.modificationDate] as? Date)
        stamps[name] = [try Data(contentsOf: URL(filePath: path)), modified]
    }
    return stamps
}
