import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// Editing, deleting and merging, on three Macs with real libraries and files.
    @Suite("Session")
    @MainActor
    struct FolderSyncSessionTests {
        @Test("E1: a new quicklink reaches every Mac under one stamp")
        func aNewQuicklinkReachesEveryMac() async throws {
            let macs = try await ThreeMacs.joined()
            macs.at(10)
            let id = try macs.a.addLink("Jira")
            try await macs.settle()
            for mac in macs.all { #expect(mac.linkNames == ["Jira"]) }
            #expect(try macs.agree())
            #expect(
                macs.c.entry(id)?.item.stamp
                    == FolderSyncStamp(
                        kind: .edit, time: FolderSyncStamp.milliseconds(macs.a.time),
                        deviceID: macs.a.store.state.deviceID))
        }

        @Test("E2: the later offline edit wins, whichever file arrives first", arguments: [true, false])
        func theLaterOfflineEditWins(aFirst: Bool) async throws {
            let (macs, id) = try await sharedJira()
            for (mac, minute) in [(macs.a, 0), (macs.b, 5)] {
                try mac.goOffline()
                mac.at(10, minute)
                try mac.editLink(id, link: "https://\(mac.name).example.com")
                await mac.sync()
            }
            macs.at(11)
            for mac in aFirst ? [macs.a, macs.b] : [macs.b, macs.a] {
                try mac.goOnline()
                await macs.c.sync()
            }
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://B.example.com"]) }
            #expect(try macs.agree())
        }

        @Test("E3: edits at the same time go to the smaller identifier")
        func editsAtTheSameTimeGoToTheSmallerIdentifier() async throws {
            let (macs, id) = try await sharedJira()
            macs.at(10)
            for mac in [macs.b, macs.a] {
                try mac.goOffline()
                try mac.editLink(id, link: "https://\(mac.name).example.com")
                await mac.sync()
                try mac.goOnline()
            }
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://A.example.com"]) }
        }

        @Test("E4: an edit made on a version from a fast clock wins")
        func anEditMadeOnAVersionFromAFastClockWins() async throws {
            let (macs, id) = try await sharedJira()
            macs.at(10)
            macs.a.at(11)
            try macs.a.editLink(id, link: "https://fast.example.com")
            await macs.a.sync()
            await macs.b.sync()
            #expect(macs.b.links == ["Jira|https://fast.example.com"])
            macs.b.at(10, 10)
            try macs.b.editLink(id, link: "https://later.example.com")
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://later.example.com"]) }
        }

        @Test("E5: a deletion reaches every Mac as a tombstone")
        func aDeletionReachesEveryMac() async throws {
            let (macs, id) = try await sharedJira()
            macs.at(10)
            try macs.b.deleteLink(id)
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.linkNames.isEmpty)
                let items = try macs.shared.document(of: mac).items
                #expect(items.map(\.key) == [id.uuidString.lowercased()])
                #expect(items.allSatisfy { $0.payload == nil })
            }
        }

        @Test("E6, E7: a deletion and an offline edit go to the later one", arguments: [0, 10])
        func aDeletionAndAnOfflineEditGoToTheLaterOne(editedAt minute: Int) async throws {
            let (macs, id) = try await sharedJira()
            try macs.b.goOffline()
            macs.b.at(10, minute)
            try macs.b.editLink(id, link: "https://b.example.com")
            await macs.b.sync()
            macs.a.at(10, 5)
            try macs.a.deleteLink(id)
            await macs.a.sync()
            macs.at(11)
            try macs.b.goOnline()
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.links == (minute == 0 ? [] : ["Jira|https://b.example.com"]))
            }
        }

        @Test("E10: of two new quicklinks with one name the later stays", arguments: [0, 1, 2])
        func theLaterOfTwoNewQuicklinksStays(arrival: Int) async throws {
            let macs = try await ThreeMacs.joined()
            for (mac, minute) in [(macs.a, 0), (macs.b, 5)] {
                try mac.goOffline()
                mac.at(10, minute)
                try mac.addLink(mac.name == "A" ? " jira" : "Jira", "https://\(mac.name).example.com")
                await mac.sync()
            }
            macs.at(11)
            for mac in arrival == 1 ? [macs.b, macs.a] : [macs.a, macs.b] {
                try mac.goOnline()
                if arrival < 2 { await macs.c.sync() }
            }
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://B.example.com"]) }
            #expect(try macs.agree())
        }

        @Test("E31: an old copy never deletes the newer edit it hasn't seen")
        func anOldCopyNeverDeletesANewerEdit() async throws {
            let macs = try await ThreeMacs.joined()
            macs.a.at(10)
            let id = try macs.a.addLink("Jira", "https://first.example.com")
            await macs.a.sync()
            try macs.a.goOffline()
            macs.a.at(10, 8)
            try macs.a.editLink(id, link: "https://second.example.com")
            await macs.a.sync()

            // B adds its own before it hears of A's, and then only gets A's file from 10:00.
            macs.b.at(10, 5)
            try macs.b.addLink("Jira", "https://b.example.com")
            await macs.b.sync()
            macs.at(10, 10)
            await macs.c.sync()
            #expect(macs.b.links == ["Jira|https://b.example.com"])
            try macs.a.goOnline()
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://second.example.com"]) }
        }

        @Test("E32: two quicklinks trade names and both stay")
        func twoQuicklinksTradeNames() async throws {
            let (macs, jira) = try await sharedJira()
            let wiki = try macs.a.addLink("Wiki", "https://wiki.example.com")
            try await macs.settle()
            macs.at(10)
            try macs.a.editLink(jira, name: "Swapping")
            try macs.a.editLink(wiki, name: "Jira")
            try macs.a.editLink(jira, name: "Wiki")
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.quicklinks.quicklink(id: jira)?.name == "Wiki")
                #expect(mac.quicklinks.quicklink(id: wiki)?.name == "Jira")
            }
        }

        @Test("E40: edits made while a sync runs are never lost", arguments: [1, 2])
        func editsMadeWhileASyncRunsAreNeverLost(moment: Int) async throws {
            let macs = try await ThreeMacs()
            let editing = Box<EditingSource>()
            macs.b.wrap = { source in
                guard source.id == .quicklinks else { return source }
                editing.value = EditingSource(source)
                return editing.value ?? source
            }
            macs.at(8)
            let id = try macs.a.addLink("Jira")
            try await macs.settle()

            try macs.b.goOffline()
            macs.a.at(10)
            try macs.a.editLink(id, link: "https://a.example.com")
            await macs.a.sync()
            try macs.b.goOnline()
            macs.b.at(10, 5)
            let source = try #require(editing.value)
            // 1: as B starts to read the folder. 2: once more, just before B looks at the source again.
            source.afterSnapshot[0] = { try macs.b.editLink(id, link: "https://reading.example.com") }
            if moment == 2 {
                source.beforeSnapshot[1] = { try macs.b.editLink(id, link: "https://last.example.com") }
            }
            source.count = 0
            await macs.b.sync()
            try await macs.settle()
            let expected = moment == 1 ? "https://reading.example.com" : "https://last.example.com"
            for mac in macs.all { #expect(mac.links == ["Jira|\(expected)"]) }
        }

        @Test("E42: an edit made while files are read survives quitting before anything is applied")
        func anEditMadeWhileFilesAreReadSurvivesQuitting() async throws {
            let macs = try await ThreeMacs()
            let editing = Box<EditingSource>()
            macs.b.wrap = { source in
                guard source.id == .quicklinks else { return source }
                editing.value = EditingSource(source)
                return editing.value ?? source
            }
            macs.at(8)
            let id = try macs.a.addLink("Jira")
            try await macs.settle()

            macs.a.at(10)
            try macs.a.editLink(id, link: "https://a.example.com")
            await macs.a.sync()
            let merged = try #require(macs.a.entry(id)?.item)
            macs.b.at(10, 5)
            let source = try #require(editing.value)
            source.afterSnapshot[0] = { try macs.b.editLink(id, link: "https://reading.example.com") }
            source.count = 0
            let published = try Data(contentsOf: macs.shared.file(of: macs.b))
            // Merging and starting to save don't suspend in between, so this first sees A's version
            // while the state is being saved.
            let quitting = Task {
                while macs.b.entry(id)?.item != merged {
                    try Task.checkCancellation()
                    await Task.yield()
                }
                macs.b.store.recordQuit(at: macs.b.time)
                return try Data(contentsOf: macs.b.stateFile)
            }
            await macs.b.sync()
            quitting.cancel()
            try await quitting.value.write(to: macs.b.stateFile)
            try published.write(to: macs.shared.file(of: macs.b))
            await macs.b.relaunch()

            macs.at(12)
            try await macs.settle()
            for mac in macs.all { #expect(mac.links == ["Jira|https://reading.example.com"]) }
        }

        @Test("R19: nothing else runs between reading a source and reading back what was applied")
        func nothingRunsBetweenReadingASourceAndReadingBack() async throws {
            let macs = try await ThreeMacs()
            let editing = Box<EditingSource>()
            macs.b.wrap = { source in
                guard source.id == .quicklinks else { return source }
                editing.value = EditingSource(source)
                return editing.value ?? source
            }
            macs.at(8)
            await macs.b.sync()
            macs.at(10)
            try macs.a.addLink("Jira")
            await macs.a.sync()
            let source = try #require(editing.value)
            source.count = 0
            let intruder = Box<Bool>()
            source.beforeSnapshot[1] = { Task { @MainActor in intruder.value = true } }
            source.beforeSnapshot[2] = { #expect(intruder.value == nil) }
            await macs.b.sync()
            #expect(source.count == 3)
            #expect(macs.b.linkNames == ["Jira"])
        }

        @Test("E15, E16: one of two equal commands stays", arguments: [true, false])
        func oneOfTwoEqualCommandsStays(isSequential: Bool) async throws {
            let macs = try await ThreeMacs()
            macs.at(8)
            await macs.a.sync()
            let joining = isSequential ? [macs.a, macs.c] : [macs.b, macs.c]
            for mac in joining {
                try mac.presets.add(ChatPreset(name: "Review", instructions: "Read it", createdAt: mac.time))
                try mac.quickActions.add(
                    CustomQuickAction(name: "Fix", instructions: "Fix it", createdAt: mac.time))
            }
            let first = try #require(joining[0].presets.presets.first).id
            if isSequential {
                try await macs.settle([macs.a, macs.b])
            } else {
                for mac in joining { try mac.goOffline() }
                macs.b.at(9)
                await macs.b.sync()
            }
            macs.c.at(9, 1)
            await macs.c.sync()
            if !isSequential { for mac in joining { try mac.goOnline() } }
            macs.at(10)
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.presets.presets.map(\.id) == [first])
                #expect(mac.quickActions.actions.count == 1)
            }
            #expect(try macs.agree())
        }

        @Test("R6: commands that share only a name both stay")
        func commandsThatShareOnlyANameBothStay() async throws {
            let macs = try await ThreeMacs.joined { macs in
                for mac in [macs.a, macs.c] {
                    let text = "From \(mac.name)"
                    try mac.presets.add(ChatPreset(name: "Review", instructions: text))
                    try mac.quickActions.add(CustomQuickAction(name: "Review", instructions: text))
                }
            }
            for mac in macs.all {
                #expect(Set(mac.presets.presets.map(\.instructions)) == ["From A", "From C"])
                #expect(Set(mac.quickActions.actions.map(\.instructions)) == ["From A", "From C"])
            }
        }

        @Test("E33: a shared address alone doesn't make copies")
        func aSharedAddressAloneDoesNotMakeCopies() async throws {
            let macs = try await ThreeMacs.joined { macs in
                try macs.a.addLink("Search", "https://google.com")
                try macs.c.addLink("Google", "https://google.com")
            }
            for mac in macs.all { #expect(mac.linkNames == ["Google", "Search"]) }
        }

        @Test("E49: a set in another order isn't a change")
        func aSetInAnotherOrderIsNotAChange() async throws {
            let macs = try await ThreeMacs.joined { macs in
                for index in 0..<20 {
                    var scope = ChatToolScope()
                    scope.excluded = ["one", "two", "three"]
                    try macs.a.presets.add(
                        ChatPreset(
                            name: "Preset \(index)", instructions: "Text", toolScope: scope,
                            createdAt: macs.a.time))
                }
            }
            let files = try macs.shared.contents()
            macs.at(10)
            await macs.b.relaunch()
            try await macs.settle([macs.b])
            #expect(try macs.shared.contents() == files)
            // Set order is fixed within a process, so the published bytes have to be sorted themselves.
            let item = try #require(macs.shared.document(of: macs.b).items.first?.payload)
            #expect(String(decoding: item, as: UTF8.self).contains(#"["one","three","two"]"#))
        }

        private func sharedJira() async throws -> (ThreeMacs, UUID) {
            let macs = try await ThreeMacs()
            macs.at(8)
            let id = try macs.a.addLink("Jira")
            try await macs.settle()
            return (macs, id)
        }
    }

    @MainActor
    final class Box<Value> {
        var value: Value?
    }

    /// The real source, with the user editing around a chosen reading of it.
    @MainActor
    final class EditingSource: FolderSyncSource {
        let source: any FolderSyncSource
        var beforeSnapshot: [Int: () throws -> Void] = [:]
        var afterSnapshot: [Int: () throws -> Void] = [:]
        var count = 0
        var id: FolderSyncSourceID { source.id }
        var clearsOtherItems: Bool { source.clearsOtherItems }
        var isAlwaysSet: Bool { source.isAlwaysSet }
        var isWidened: Bool { source.isWidened }

        init(_ source: any FolderSyncSource) { self.source = source }

        func observe() { source.observe() }
        func refreshOwners() { source.refreshOwners() }
        func canHold(_ key: String) -> Bool { source.canHold(key) }
        func ownerKind(of key: String) -> FolderSyncOwners.Kind? { source.ownerKind(of: key) }
        func merge(_ items: [FolderSyncItem]) -> [FolderSyncItem.ID: FolderSyncItem] { source.merge(items) }

        func snapshot() async -> [String: Data]? {
            defer { count += 1 }
            do {
                try beforeSnapshot.removeValue(forKey: count)?()
                let snapshot = await source.snapshot()
                try afterSnapshot.removeValue(forKey: count)?()
                return snapshot
            } catch {
                Issue.record(error)
                return nil
            }
        }

        func apply(_ winners: [FolderSyncItem], pending: Set<String>) async -> Set<String> {
            await source.apply(winners, pending: pending)
        }
    }
}
