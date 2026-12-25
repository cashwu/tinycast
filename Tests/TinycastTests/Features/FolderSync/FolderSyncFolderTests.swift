import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// Folders and files that are missing, damaged, read-only or out of date.
    @Suite("Folder and state")
    @MainActor
    struct FolderSyncFolderTests {
        @Test("R11: a missing folder pauses, and edits keep the time they were made")
        func aMissingFolderPauses() async throws {
            let macs = try await jira()
            let id = try #require(macs.b.quicklinks.quicklinks.first).id
            let away = macs.shared.url.appendingPathExtension("away")
            try FileManager.default.moveItem(at: macs.shared.url, to: away)
            macs.at(10)
            try macs.b.addLink("Wiki")
            try macs.b.editLink(id, link: "https://b.example.com")
            #expect(await macs.b.sync() == .paused)
            #expect(macs.b.linkNames == ["Jira", "Wiki"])
            #expect(!FileManager.default.fileExists(atPath: macs.shared.url.path))
            #expect(macs.b.entry(id)?.item.stamp.time == FolderSyncStamp.milliseconds(macs.b.time))
            // The smaller identifier, which would win if both were dated when the folder came back.
            macs.a.at(9)
            try macs.a.editLink(id, link: "https://a.example.com")
            #expect(await macs.a.sync() == .paused)
            macs.at(11)
            try FileManager.default.moveItem(at: away, to: macs.shared.url)
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.links == ["Jira|https://b.example.com", "Wiki|https://example.com"])
            }
        }

        @Test("E21, E25: each Mac writes its own file again", arguments: [true, false])
        func eachMacWritesItsOwnFileAgain(isGone: Bool) async throws {
            let macs = try await jira()
            let old = try Data(contentsOf: macs.shared.file(of: macs.b))
            macs.at(10)
            try macs.b.addLink("Wiki")
            try await macs.settle()
            let expected = try macs.shared.document(of: macs.b)
            if isGone {
                for mac in macs.all { try FileManager.default.removeItem(at: macs.shared.file(of: mac)) }
            } else {
                try old.write(to: macs.shared.file(of: macs.b))
            }
            macs.at(11)
            try await macs.settle()
            for mac in macs.all { #expect(mac.linkNames == ["Jira", "Wiki"]) }
            #expect(try macs.shared.document(of: macs.b).items == expected.items)
        }

        @Test("E22: half a file changes nothing until the rest arrives")
        func halfAFileChangesNothing() async throws {
            let macs = try await jira()
            try macs.b.goOffline()
            macs.at(10)
            try macs.a.addLink("Wiki")
            await macs.a.sync()
            try macs.b.goOnline()
            let whole = try Data(contentsOf: macs.shared.file(of: macs.a))
            try whole.prefix(whole.count / 2).write(to: macs.shared.file(of: macs.a))
            await macs.b.sync()
            #expect(macs.b.linkNames == ["Jira"])
            try whole.write(to: macs.shared.file(of: macs.a))
            await macs.b.sync()
            #expect(macs.b.linkNames == ["Jira", "Wiki"])
        }

        @Test("E23: a conflict copy is passed over")
        func aConflictCopyIsPassedOver() async throws {
            let macs = try await jira()
            var document = try macs.shared.document(of: macs.a)
            document.items = [
                FolderSyncItem(
                    source: .quicklinks, key: document.items[0].key,
                    stamp: FolderSyncStamp(kind: .edit, time: 1 << 50, deviceID: document.deviceID))
            ]
            let name = document.fileName.replacingOccurrences(of: ".json", with: "_Conflict.json")
            try document.encoded().write(to: macs.shared.files.appending(path: name))
            #expect(await macs.b.sync() == .synced(at: macs.b.time, newerMacs: []))
            #expect(macs.b.linkNames == ["Jira"])
        }

        @Test("E24: a newer file is left alone, and this Mac still publishes")
        func aNewerFileIsLeftAlone() async throws {
            let macs = try await jira()
            macs.at(10)
            try macs.a.addLink("Wiki")
            // B must not hear of it from C either.
            try macs.c.goOffline()
            await macs.a.sync()
            let file = macs.shared.file(of: macs.a)
            var json = String(decoding: try Data(contentsOf: file), as: UTF8.self)
            json = json.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":2")
            try Data(json.utf8).write(to: file)
            try macs.b.addLink("Mail")
            #expect(await macs.b.sync() == .synced(at: macs.b.time, newerMacs: ["Mac A"]))
            #expect(macs.b.linkNames == ["Jira", "Mail"])
            #expect(try macs.shared.document(of: macs.b).items.count == 2)
        }

        @Test("E45: an item that can't be read doesn't hold up the rest")
        func anUnreadableItemDoesNotHoldUpTheRest() async throws {
            let macs = try await jira()
            macs.at(10)
            try macs.c.goOffline()
            try macs.a.addLink("Wiki")
            let mail = try macs.a.addLink("Mail")
            await macs.a.sync()
            let file = macs.shared.file(of: macs.a)
            var json = try #require(
                JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            var items = try #require(json["items"] as? [[String: Any]])
            let index = try #require(
                items.firstIndex { $0["key"] as? String == mail.uuidString.lowercased() })
            items[index]["payload"] = "%%%"
            var unknown = items[index]
            unknown["source"] = "someday"
            json["items"] = items + [unknown]
            try JSONSerialization.data(withJSONObject: json).write(to: file)
            await macs.b.sync()
            #expect(macs.b.linkNames == ["Jira", "Wiki"])
        }

        @Test("E28: nothing is written when nothing changed")
        func nothingIsWrittenWhenNothingChanged() async throws {
            let macs = try await jira()
            let files = try macs.shared.contents()
            let state = try modified(macs.b.stateFile)
            macs.at(12)
            #expect(await macs.b.sync() == .synced(at: macs.b.time, newerMacs: []))
            #expect(try macs.shared.contents() == files)
            #expect(try modified(macs.b.stateFile) == state)
        }

        @Test("E29: an edit saved but not published goes out after the next launch")
        func anEditSavedButNotPublishedGoesOut() async throws {
            let macs = try await jira()
            macs.at(10)
            let before = try Data(contentsOf: macs.shared.file(of: macs.b))
            try macs.b.addLink("Wiki")
            await macs.b.sync()
            // As if B had ended between the two writes.
            try before.write(to: macs.shared.file(of: macs.b))
            let stamps = macs.b.store.state.entries.mapValues(\.item.stamp)
            await macs.b.relaunch()
            macs.at(11)
            try await macs.settle()
            #expect(macs.b.store.state.entries.mapValues(\.item.stamp) == stamps)
            for mac in macs.all { #expect(mac.linkNames == ["Jira", "Wiki"]) }
        }

        @Test("E41: content applied before a crash isn't taken for an edit", arguments: [true, false])
        func contentAppliedBeforeACrashIsNotAnEdit(isOutdatedByThen: Bool) async throws {
            let macs = try await jira()
            let id = try #require(macs.a.quicklinks.quicklinks.first).id
            macs.at(10)
            try macs.a.editLink(id, link: "https://a.example.com")
            try macs.a.addLink("Wiki")
            await macs.a.sync()
            macs.at(11)
            try await macs.b.crashWhileSyncing()
            #expect(macs.b.links == macs.a.links)
            macs.a.at(10, 30)
            if isOutdatedByThen { try macs.a.editLink(id, link: "https://newer.example.com") }
            await macs.a.sync()
            let expected = try macs.shared.document(of: macs.a)
            try await macs.settle()
            #expect(try macs.shared.document(of: macs.b).items == expected.items)
            #expect(macs.b.links == macs.a.links)
        }

        @Test(
            "E41: a copy deleted before a crash isn't taken for the user's deletion", arguments: [true, false]
        )
        func aCopyDeletedBeforeACrashIsNotTheUsersDeletion(isOutdatedByThen: Bool) async throws {
            let macs = try await ThreeMacs.joined()
            macs.at(10)
            let id = try macs.a.addLink("Jira", "https://a.example.com")
            await macs.a.sync()
            await macs.c.sync()
            try macs.c.goOffline()
            macs.c.at(10, 20)
            try macs.c.editLink(id, name: "Mine")
            await macs.c.sync()
            try macs.b.goOffline()
            try FileManager.default.removeItem(
                at: macs.b.folder.resolvingSymlinksInPath().appending(path: SharedFolder.bundleID))
            macs.b.at(10, 5)
            try macs.b.addLink("Jira", "https://b.example.com")
            await macs.b.sync()
            try macs.b.goOnline()
            macs.at(11)
            try await macs.a.crashWhileSyncing()
            if !isOutdatedByThen { await macs.a.sync() }
            try macs.c.goOnline()
            try await macs.settle()
            for mac in macs.all { #expect(mac.linkNames == ["Jira", "Mine"]) }
        }

        @Test("R20: a sync that only pauses uses up the time of the quit")
        func aPausedSyncUsesUpTheTimeOfTheQuit() async throws {
            let macs = try await jira()
            macs.b.store.recordQuit(at: macs.b.time)
            await macs.b.relaunch()
            #expect(macs.b.store.state.endedAt != nil)
            try FileManager.default.removeItem(at: macs.shared.url)
            #expect(await macs.b.sync() == .paused)
            #expect(macs.b.store.state.endedAt == nil)
        }

        @Test("E42: an edit made before quitting has the time of the quit")
        func anEditMadeBeforeQuittingHasTheTimeOfTheQuit() async throws {
            let macs = try await jira()
            let id = try #require(macs.a.quicklinks.quicklinks.first).id
            macs.at(10)
            try macs.b.editLink(id, link: "https://monday.example.com")
            macs.b.store.recordQuit(at: macs.b.time)
            macs.a.at(10, day: 1)
            try macs.a.editLink(id, link: "https://tuesday.example.com")
            await macs.a.sync()
            macs.at(10, day: 2)
            await macs.b.relaunch()
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://tuesday.example.com"]) }
            #expect(macs.b.store.state.endedAt == nil)

            // Used up: what changes from here on has its own time.
            try macs.b.editLink(id, link: "https://wednesday.example.com")
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://wednesday.example.com"]) }
        }

        @Test("R20: quitting again before a sync keeps the time of the first quit")
        func quittingAgainBeforeASyncKeepsTheTimeOfTheFirstQuit() async throws {
            let macs = try await jira()
            let id = try #require(macs.a.quicklinks.quicklinks.first).id
            macs.at(10)
            try macs.b.editLink(id, link: "https://monday.example.com")
            macs.b.store.recordQuit(at: macs.b.time)
            macs.a.at(10, day: 1)
            try macs.a.editLink(id, link: "https://tuesday.example.com")
            await macs.a.sync()
            macs.at(10, day: 2)
            await macs.b.relaunch()
            macs.b.store.recordQuit(at: macs.b.time)
            await macs.b.relaunch()
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://tuesday.example.com"]) }
        }

        @Test("E43: a read-only folder keeps the edit for later")
        func aReadOnlyFolderKeepsTheEdit() async throws {
            let macs = try await jira()
            macs.at(10)
            try macs.b.addLink("Wiki")
            try setPermissions(0o500, of: macs.shared.files)
            defer { try? setPermissions(0o700, of: macs.shared.files) }
            #expect(await macs.b.sync() == .unwritable)
            #expect(macs.b.linkNames == ["Jira", "Wiki"])
            try setPermissions(0o700, of: macs.shared.files)
            try await macs.settle()
            for mac in macs.all { #expect(mac.linkNames == ["Jira", "Wiki"]) }
        }

        @Test("R19, R21: a state that can't be saved is never applied or published")
        func aStateThatCannotBeSavedIsNeverPublished() async throws {
            let macs = try await jira()
            macs.at(9)
            try macs.a.addLink("Docs")
            await macs.a.sync()
            let files = try macs.shared.contents()
            try setPermissions(0o500, of: macs.b.stateDirectory)
            defer { try? setPermissions(0o700, of: macs.b.stateDirectory) }
            macs.at(10)
            try macs.b.addLink("Wiki")
            #expect(await macs.b.sync() == .unwritable)
            #expect(macs.b.linkNames == ["Jira", "Wiki"])
            #expect(try macs.shared.contents() == files)
            try setPermissions(0o700, of: macs.b.stateDirectory)
            #expect(await macs.b.sync() == .synced(at: macs.b.time, newerMacs: []))
            #expect(macs.b.linkNames == ["Docs", "Jira", "Wiki"])
            #expect(try macs.shared.document(of: macs.b).items.count == 3)
        }

        @Test("R5: what a library can't save is tried again, and isn't taken for a deletion")
        func whatALibraryCannotSaveIsTriedAgain() async throws {
            let macs = try await jira()
            let library = macs.b.stateDirectory.deletingLastPathComponent()
            macs.at(10)
            let action = try macs.a.quickActions.add(
                CustomQuickAction(name: "Fix", instructions: "Fix it", createdAt: macs.a.time))
            await macs.a.sync()
            try setPermissions(0o500, of: library)
            defer { try? setPermissions(0o700, of: library) }
            await macs.b.sync()
            await macs.b.sync()
            #expect(macs.b.quickActions.actions.isEmpty)
            #expect(try macs.shared.document(of: macs.b).items == macs.shared.document(of: macs.a).items)
            try setPermissions(0o700, of: library)
            try await macs.settle()
            for mac in macs.all { #expect(mac.quickActions.actions.map(\.id) == [action.id]) }
        }

        @Test func aCancelledSyncChangesNothing() async throws {
            let macs = try await jira()
            macs.at(10)
            try macs.a.addLink("Wiki")
            await macs.a.sync()
            let state = macs.b.store.state
            let task = Task { await macs.b.sync() }
            task.cancel()
            #expect(await task.value == nil)
            #expect(macs.b.store.state == state)
            #expect(macs.b.linkNames == ["Jira"])
            await macs.b.sync()
            #expect(macs.b.linkNames == ["Jira", "Wiki"])
        }

        private func jira() async throws -> ThreeMacs {
            try await ThreeMacs.joined { try $0.a.addLink("Jira") }
        }

        private func modified(_ url: URL) throws -> Date {
            try #require(
                FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
        }

        private func setPermissions(_ permissions: Int, of url: URL) throws {
            try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
        }
    }
}
