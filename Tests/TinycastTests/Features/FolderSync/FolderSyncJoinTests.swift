import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// Joining, leaving, and which Mac this is.
    @Suite("Joining and leaving")
    @MainActor
    struct FolderSyncJoinTests {
        @Test("E11: a Mac that joins adds its own quicklinks")
        func aMacThatJoinsAddsItsOwnQuicklinks() async throws {
            let macs = try await ThreeMacs.joined { macs in
                try macs.a.addLink("Jira")
                try macs.c.addLink("Wiki")
            }
            for mac in macs.all { #expect(mac.linkNames == ["Jira", "Wiki"]) }
        }

        @Test("R7: content the folder already has keeps its stamp, even if this clock is behind")
        func contentTheFolderHasKeepsItsStamp() async throws {
            let macs = try await ThreeMacs()
            macs.at(8)
            let id = try macs.a.addLink("Jira")
            await macs.a.sync()
            let files = try macs.shared.contents()
            macs.c.at(7)
            try macs.c.addLink("Jira", id: id)
            await macs.c.sync()
            await macs.a.sync()
            #expect(try macs.shared.contents()[macs.a.fileName] == files[macs.a.fileName])
            #expect(macs.c.entry(id)?.item.stamp == macs.a.entry(id)?.item.stamp)
        }

        @Test("E12, E13: the list of the Mac that joined first stays", arguments: [true, false])
        func theListOfTheMacThatJoinedFirstStays(hasArrived: Bool) async throws {
            let macs = try await ThreeMacs()
            macs.a.favorites.replace(keys: ["one", "two"])
            macs.c.favorites.replace(keys: ["three"])
            macs.at(8)
            await macs.b.sync()
            if !hasArrived { try macs.c.goOffline() }
            macs.at(8, 1)
            await macs.a.sync()
            macs.at(8, 2)
            await macs.c.sync()
            #expect(macs.c.favorites.keys == (hasArrived ? ["one", "two"] : ["three"]))
            if !hasArrived { try macs.c.goOnline() }
            try await macs.settle()
            for mac in macs.all { #expect(mac.favorites.keys == ["one", "two"]) }
        }

        @Test("E34: an empty list never replaces a filled one")
        func anEmptyListNeverReplacesAFilledOne() async throws {
            let macs = try await ThreeMacs.joined { macs in
                macs.b.favorites.replace(keys: ["one", "two", "three"])
                macs.b.fallbacks.replace(order: ["define"], disabled: ["quickAI"])
            }
            for mac in macs.all {
                #expect(mac.favorites.keys == ["one", "two", "three"])
                #expect(mac.fallbacks.orderedIDs == ["define"])
                #expect(mac.fallbacks.disabledIDs == ["quickAI"])
            }
            // Emptied after joining, it is a deletion like any other.
            macs.at(10)
            macs.c.favorites.replace(keys: [])
            macs.c.fallbacks.replace(order: [], disabled: [])
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.favorites.keys.isEmpty)
                #expect(mac.fallbacks.orderedIDs.isEmpty && mac.fallbacks.disabledIDs.isEmpty)
            }
        }

        @Test("E14: a deletion from before joining doesn't take what is here", arguments: [true, false])
        func aDeletionFromBeforeJoiningTakesNothing(hasArrived: Bool) async throws {
            let macs = try await ThreeMacs.joined { try $0.a.addLink("Jira") }
            let id = try #require(macs.a.quicklinks.quicklinks.first).id
            await macs.c.leave()
            if !hasArrived { try macs.c.goOffline() }
            macs.at(10)
            try macs.a.deleteLink(id)
            try await macs.settle([macs.a, macs.b])
            #expect(macs.b.linkNames.isEmpty)
            macs.at(11)
            await macs.c.sync()
            if !hasArrived { try macs.c.goOnline() }
            try await macs.settle()
            for mac in macs.all { #expect(mac.linkNames == ["Jira"]) }
        }

        @Test("R7: what comes back is the same whichever file is read first", arguments: [true, false])
        func whatComesBackIsTheSameWhicheverFileIsReadFirst(isTogether: Bool) async throws {
            let macs = try await ThreeMacs.joined { try $0.a.addLink("Jira", "https://v1.example.com") }
            let id = try #require(macs.a.quicklinks.quicklinks.first).id
            await macs.c.leave()
            try macs.b.goOffline()
            macs.a.at(10)
            try macs.a.editLink(id, link: "https://v2.example.com")
            await macs.a.sync()
            macs.b.at(10, 30)
            try macs.b.deleteLink(id)
            await macs.b.sync()
            macs.at(11)
            if isTogether { try macs.b.goOnline() }
            await macs.c.sync()
            if !isTogether { try macs.b.goOnline() }
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://v2.example.com"]) }
        }

        @Test("E48: an old item back after joining doesn't replace a new one with its name")
        func anOldItemDoesNotReplaceANewOne() async throws {
            let macs = try await ThreeMacs.joined { try $0.a.addLink("Jira", "https://old.example.com") }
            let old = try #require(macs.a.quicklinks.quicklinks.first).id
            await macs.c.leave()
            macs.at(10)
            try macs.a.deleteLink(old)
            await macs.a.sync()
            await macs.b.sync()
            try macs.a.goOffline()
            macs.at(10, 5)
            try macs.a.addLink("Jira", "https://new.example.com")
            await macs.a.sync()
            macs.at(11)
            await macs.c.sync()
            #expect(macs.c.links == ["Jira|https://old.example.com"])
            try macs.a.goOnline()
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://new.example.com"]) }
        }

        @Test("E50: an item deleted as a copy comes back once, not on every sync")
        func anItemDeletedAsACopyComesBackOnce() async throws {
            let macs = try await ThreeMacs()
            macs.at(8)
            let kept = try macs.a.addLink("Jira", "https://a.example.com")
            await macs.a.sync()
            macs.at(8, 5)
            try macs.a.editLink(kept, link: "https://edited.example.com")
            await macs.a.sync()

            let copy = UUID()
            for mac in [macs.b, macs.c] { try mac.addLink("Jira", "https://c.example.com", id: copy) }
            macs.at(9)
            try await macs.settle([macs.c, macs.a])
            #expect(macs.c.links == ["Jira|https://edited.example.com"])
            macs.at(10)
            await macs.b.sync()
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://edited.example.com"]) }
        }

        @Test("R7: bringing back a copy never beats an edit made to it before")
        func bringingBackACopyNeverBeatsAnEditMadeToIt() async throws {
            let macs = try await ThreeMacs()
            let copy = UUID()
            macs.at(8)
            // B edits the copy offline, so its file shows up only after C and A have dealt with theirs.
            try macs.b.goOffline()
            let kept = try macs.a.addLink("Jira", "https://a.example.com")
            await macs.a.sync()
            try macs.b.addLink("Jira", "https://copy.example.com", id: copy)
            await macs.b.sync()
            macs.b.at(8, 30)
            try macs.b.editLink(copy, name: "Mine", link: "https://mine.example.com")
            await macs.b.sync()
            macs.at(9)
            try macs.c.addLink("Jira", "https://copy.example.com", id: copy)
            try await macs.settle([macs.c, macs.a])
            await macs.c.leave()
            try macs.c.addLink("Other", "https://copy.example.com", id: copy)
            macs.at(10)
            await macs.c.sync()
            #expect(macs.c.linkNames == ["Jira", "Other"])
            try macs.b.goOnline()
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.quicklinks.quicklink(id: copy)?.name == "Mine")
                #expect(mac.quicklinks.quicklink(id: kept) != nil)
            }
        }

        @Test("E17: leaving changes nothing here or in the folder")
        func leavingChangesNothing() async throws {
            let macs = try await ThreeMacs.joined { try $0.a.addLink("Jira") }
            let files = try macs.shared.contents()
            let device = macs.c.store.state.deviceID
            await macs.c.leave()
            #expect(try macs.shared.contents() == files)
            #expect(macs.c.linkNames == ["Jira"])
            #expect(macs.c.store.state.deviceID == device)
            await macs.c.relaunch()
            #expect(macs.c.store.state.entries.isEmpty && macs.c.store.state.joined.isEmpty)
            macs.at(10)
            try macs.a.addLink("Wiki")
            try await macs.settle([macs.a, macs.b])
            #expect(macs.b.linkNames == ["Jira", "Wiki"])
            #expect(macs.c.linkNames == ["Jira"])
        }

        @Test("R14: leaving just after AI is back deletes no command")
        func leavingJustAfterAIIsBackDeletesNoCommand() async throws {
            let macs = try await ThreeMacs.joined { macs in
                try macs.a.presets.add(ChatPreset(name: "Review", instructions: "Read it"))
            }
            macs.b.isAIEnabled = false
            await macs.b.sync()
            for preset in macs.b.presets.presets { try macs.b.presets.remove(id: preset.id) }
            macs.b.isAIEnabled = true
            macs.at(10)
            await macs.b.leave()
            #expect(try macs.shared.document(of: macs.b).items.map { $0.payload == nil } == [false])
        }

        @Test("R21: leaving publishes nothing the state on disk doesn't have")
        func leavingPublishesNothingUnsaved() async throws {
            let macs = try await ThreeMacs.joined { try $0.a.addLink("Jira") }
            let files = try macs.shared.contents()
            let permissions = FileManager.default
            try permissions.setAttributes(
                [.posixPermissions: 0o500], ofItemAtPath: macs.c.stateDirectory.path)
            defer {
                try? permissions.setAttributes(
                    [.posixPermissions: 0o700], ofItemAtPath: macs.c.stateDirectory.path)
            }
            macs.at(10)
            try macs.c.addLink("Wiki")
            await macs.c.leave()
            #expect(try macs.shared.contents() == files)
        }

        @Test("E38: an edit made just before leaving survives joining again")
        func anEditMadeJustBeforeLeavingSurvives() async throws {
            let macs = try await ThreeMacs.joined { try $0.a.addLink("Jira") }
            let id = try #require(macs.a.quicklinks.quicklinks.first).id
            for mac in [macs.a, macs.b] { try mac.goOffline() }
            macs.at(10)
            try macs.c.editLink(id, link: "https://c.example.com")
            await macs.c.leave()
            macs.at(10, 1)
            await macs.c.sync()
            for mac in [macs.a, macs.b] { try mac.goOnline() }
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://c.example.com"]) }
        }

        @Test("R9: leaving before the first sync keeps this Mac's earlier file")
        func leavingBeforeTheFirstSyncKeepsTheEarlierFile() async throws {
            let macs = try await ThreeMacs.joined { try $0.c.addLink("Jira") }
            await macs.c.leave()
            let files = try macs.shared.contents()
            await macs.c.leave()
            #expect(try macs.shared.contents() == files)
        }

        @Test("R9: another folder is joined anew")
        func anotherFolderIsJoinedAnew() async throws {
            let macs = try await ThreeMacs.joined { try $0.a.addLink("Jira") }
            let other = try ScratchDirectory("other-folder")
            let store = macs.a.store
            let device = store.state.deviceID
            _ = FolderSyncSession(
                store: store, folder: FolderSyncFolder(url: other.url, bundleID: SharedFolder.bundleID),
                sources: [], deviceName: "Mac A")
            #expect(store.state.entries.isEmpty && store.state.joined.isEmpty)
            #expect(store.state.deviceID == device)
            #expect(store.state.folder == other.url.path)
        }

        @Test("E19: state moved to another Mac gets a new identifier")
        func stateMovedToAnotherMacGetsANewIdentifier() async throws {
            let macs = try await ThreeMacs.joined { try $0.a.addLink("Jira") }
            let original = try Data(contentsOf: macs.shared.file(of: macs.a))
            let originalFile = macs.shared.file(of: macs.a)
            macs.at(10)
            await macs.a.relaunch(hardwareID: "another-mac")
            #expect(macs.shared.file(of: macs.a) != originalFile)
            await macs.a.sync()
            #expect(macs.a.linkNames == ["Jira"])
            #expect(try Data(contentsOf: originalFile) == original)
            #expect(try macs.shared.document(of: macs.a).items.count == 1)
            #expect(try macs.shared.contents().count == 4)
        }

        @Test("E44: an unreadable state joins again under a new identifier")
        func anUnreadableStateJoinsAgain() async throws {
            let macs = try await ThreeMacs.joined { try $0.a.addLink("Jira") }
            let device = macs.b.store.state.deviceID
            try Data("{\"deviceID\":".utf8).write(to: macs.b.stateFile)
            await macs.b.relaunch()
            #expect(macs.b.store.state.deviceID != device)
            macs.at(10)
            try await macs.settle()
            for mac in macs.all { #expect(mac.linkNames == ["Jira"]) }
            #expect(macs.b.store.state.joined[.quicklinks] != nil)
        }

        @Test func theHardwareIdentifierIsStable() {
            let identifier = FolderSyncStateStore.hardwareID()
            #expect(identifier != nil)
            #expect(FolderSyncStateStore.hardwareID() == identifier)
        }
    }
}
