import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// Aliases, hotkeys and lists: what depends on items, or on what else this Mac has.
    @Suite("Shortcuts and lists")
    @MainActor
    struct FolderSyncShortcutTests {
        /// Doesn't sync here, as these Macs leave out what settings.json names.
        private let app = HotKeyAction.app(bundleID: "com.example.app")
        private let snippet = HotKeyAction.snippet(id: "/Snippets/hello.md")

        @Test("E8: a hotkey taken by an item that never syncs waits, and the old one stays")
        func aHotkeyTakenHereWaits() async throws {
            let (macs, jira, _) = try await twoLinks { macs, jira, _ in macs.a.bind(jira, to: 1) }
            #expect(macs.b.hotKey(jira) == FolderSyncMac.command(1))
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: snippet)
            macs.at(10)
            macs.a.bind(jira, to: 2)
            try await macs.settle()
            #expect(macs.b.hotKey(jira) == FolderSyncMac.command(1))
            #expect(macs.c.hotKey(jira) == FolderSyncMac.command(2))
            #expect(
                macs.b.hotKeySource?.conflicts == [
                    HotKeyConflict(
                        action: .quicklink(id: jira), binding: FolderSyncMac.command(2), owner: snippet)
                ])
            #expect(macs.c.hotKeySource?.conflicts == [])
            #expect(try macs.agree())

            macs.b.hotKeys.setBinding(nil, for: snippet)
            try await macs.settle()
            #expect(macs.b.hotKey(jira) == FolderSyncMac.command(2))
            #expect(macs.b.hotKeySource?.conflicts == [])
        }

        @Test("E8: a blocked item gives up its old hotkey to the synced item that now has it")
        func aBlockedItemGivesUpItsOldHotkey() async throws {
            let (macs, jira, wiki) = try await twoLinks { macs, jira, _ in macs.a.bind(jira, to: 1) }
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: snippet)
            macs.at(10)
            macs.a.bind(jira, to: 2)
            macs.a.bind(wiki, to: 1)
            try await macs.settle()
            #expect(macs.b.hotKey(wiki) == FolderSyncMac.command(1))
            #expect(macs.b.hotKey(jira) == nil)
            #expect(macs.b.hotKeySource?.conflicts?.map(\.owner) == [snippet])
            #expect(try macs.agree())
            macs.b.hotKeys.setBinding(nil, for: snippet)
            try await macs.settle()
            #expect(macs.b.hotKey(jira) == FolderSyncMac.command(2))
        }

        @Test(
            "E9: a hotkey that moves or swaps between synced items is no conflict", arguments: [true, false])
        func aHotkeyThatMovesIsNoConflict(isSwap: Bool) async throws {
            let (macs, jira, wiki) = try await twoLinks { macs, jira, wiki in
                macs.a.bind(jira, to: 1)
                if isSwap { macs.a.bind(wiki, to: 2) }
            }
            try macs.b.goOffline()
            macs.at(10)
            macs.a.bind(jira, to: isSwap ? 2 : nil)
            macs.a.bind(wiki, to: 1)
            await macs.a.sync()
            try macs.b.goOnline()
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.hotKey(jira) == (isSwap ? FolderSyncMac.command(2) : nil))
                #expect(mac.hotKey(wiki) == FolderSyncMac.command(1))
                #expect(mac.hotKeySource?.conflicts == [])
            }
        }

        @Test("E46: the later of two items with one hotkey gets it", arguments: [true, false])
        func theLaterOfTwoItemsWithOneHotkeyGetsIt(isResolvedByRebinding: Bool) async throws {
            let (macs, jira, wiki) = try await twoLinks()
            for mac in [macs.a, macs.b] { try mac.goOffline() }
            macs.a.at(10)
            macs.a.bind(jira, to: 1)
            await macs.a.sync()
            macs.b.at(10, 5)
            macs.b.bind(wiki, to: 1)
            await macs.b.sync()
            macs.at(11)
            for mac in [macs.a, macs.b] { try mac.goOnline() }
            try await macs.settle()
            let conflict = HotKeyConflict(
                action: .quicklink(id: jira), binding: FolderSyncMac.command(1), owner: .quicklink(id: wiki))
            for mac in macs.all {
                #expect(mac.hotKey(wiki) == FolderSyncMac.command(1))
                #expect(mac.hotKey(jira) == nil)
                #expect(mac.hotKeySource?.conflicts == [conflict])
            }

            macs.at(12)
            if isResolvedByRebinding { macs.c.bind(jira, to: 3) } else { try macs.c.deleteLink(wiki) }
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.hotKey(jira) == FolderSyncMac.command(isResolvedByRebinding ? 3 : 1))
                #expect(mac.hotKey(wiki) == (isResolvedByRebinding ? FolderSyncMac.command(1) : nil))
                #expect(mac.hotKeySource?.conflicts == [])
            }
        }

        @Test("R17: the earlier of two items stays without the hotkey where an app has it too")
        func theEarlierItemStaysWithoutAHotkeyAnAppHasToo() async throws {
            let (macs, jira, wiki) = try await twoLinks { macs, jira, _ in macs.a.bind(jira, to: 1) }
            macs.b.bind(jira, to: nil)
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: app)
            macs.at(10)
            macs.a.bind(jira, to: 2)
            await macs.a.sync()
            macs.c.at(10, 5)
            macs.c.bind(wiki, to: 2)
            try await macs.settle()
            for mac in macs.all { #expect(mac.hotKey(jira) == nil) }
            #expect(macs.b.hotKey(wiki) == nil)
            #expect(macs.b.hotKeySource?.conflicts?.map(\.owner) == [app, .quicklink(id: wiki)])
            #expect(macs.c.hotKeySource?.conflicts?.map(\.owner) == [.quicklink(id: wiki)])
        }

        @Test("E41, E46: a hotkey cleared before a crash still waits", arguments: [true, false])
        func aHotkeyClearedBeforeACrashStillWaits(isBlockedByApp: Bool) async throws {
            let (macs, jira, wiki) = try await twoLinks { macs, jira, _ in macs.a.bind(jira, to: 1) }
            macs.at(10)
            if isBlockedByApp {
                macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: app)
                macs.a.bind(jira, to: 2)
            }
            macs.a.bind(wiki, to: 1)
            await macs.a.sync()
            macs.at(11)
            try await macs.b.crashWhileSyncing()
            try await macs.settle()
            #expect(macs.b.hotKey(jira) == nil)
            #expect(macs.b.hotKeySource?.conflicts?.map(\.action) == [.quicklink(id: jira)])
            #expect(macs.b.entry(.hotKeys, FolderSyncMac.entryID(jira))?.item.payload != nil)
            try macs.a.deleteLink(wiki)
            macs.b.hotKeys.setBinding(nil, for: app)
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.hotKey(jira) == FolderSyncMac.command(isBlockedByApp ? 2 : 1))
            }
        }

        @Test("E41, R17: a hotkey cleared for a conflicting one before a crash still waits")
        func aHotkeyClearedForAConflictingOneStillWaits() async throws {
            let (macs, jira, wiki) = try await twoLinks { macs, jira, _ in
                macs.a.hotKeys.setBinding(.doubleModifier(.leftOption), for: .quicklink(id: jira))
            }
            macs.at(10)
            macs.a.hotKeys.setBinding(.doubleTap(.option), for: .quicklink(id: wiki))
            await macs.a.sync()
            macs.at(11)
            try await macs.b.crashWhileSyncing()
            try await macs.settle()
            #expect(macs.b.hotKey(jira) == nil)
            try macs.a.deleteLink(wiki)
            try await macs.settle()
            for mac in macs.all { #expect(mac.hotKey(jira) == .doubleModifier(.leftOption)) }
        }

        @Test("E40: a hotkey cleared while files are read stays cleared", arguments: [true, false])
        func aHotkeyClearedWhileFilesAreReadStaysCleared(isMoved: Bool) async throws {
            let macs = try await ThreeMacs()
            let editing = FolderSyncSuite.Box<FolderSyncSuite.EditingSource>()
            macs.b.wrap = { source in
                guard source.id == .hotKeys else { return source }
                editing.value = FolderSyncSuite.EditingSource(source)
                return editing.value ?? source
            }
            macs.at(8)
            let jira = try macs.a.addLink("Jira")
            let wiki = try macs.a.addLink("Wiki")
            macs.a.bind(jira, to: 1)
            try await macs.settle()
            macs.at(10)
            macs.a.bind(jira, to: isMoved ? 2 : 1)
            macs.a.bind(wiki, to: 1)
            await macs.a.sync()
            macs.at(10, 5)
            let source = try #require(editing.value)
            source.count = 0
            source.afterSnapshot[0] = { macs.b.bind(jira, to: nil) }
            try await macs.settle()
            try macs.a.deleteLink(wiki)
            try await macs.settle()
            for mac in macs.all { #expect(mac.hotKey(jira) == nil) }
        }

        @Test("E41: a list that reads back differently isn't an edit after a crash")
        func aListThatReadsBackDifferentlyIsNotAnEditAfterACrash() async throws {
            let shell = Fallback.builtin(.runShellCommand).id
            let macs = try await ThreeMacs.joined { macs in
                macs.b.fallbacks.replace(order: [], disabled: [shell])
                macs.a.fallbacks.replace(order: ["define"], disabled: [])
            }
            macs.at(10)
            macs.a.fallbacks.replace(order: ["define", "quickAI"], disabled: [])
            await macs.a.sync()
            macs.at(11)
            try await macs.b.crashWhileSyncing()
            try await macs.settle()
            #expect(macs.b.fallbacks.disabledIDs == [shell])
            for mac in macs.all { #expect(mac.fallbacks.orderedIDs == ["define", "quickAI"]) }
            #expect(macs.a.fallbacks.disabledIDs.isEmpty && macs.c.fallbacks.disabledIDs.isEmpty)
        }

        @Test("E47: a conflict that stays writes nothing")
        func aConflictThatStaysWritesNothing() async throws {
            let (macs, jira, _) = try await twoLinks { macs, jira, _ in macs.a.bind(jira, to: 1) }
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: app)
            macs.at(10)
            macs.a.bind(jira, to: 2)
            try await macs.settle()
            let files = try macs.shared.contents()
            let revision = macs.b.hotKeys.revision
            let conflicts = macs.b.hotKeySource?.conflicts
            macs.at(11)
            await macs.b.sync()
            #expect(conflicts?.count == 1)
            #expect(macs.b.hotKeySource?.conflicts == conflicts)
            #expect(macs.b.hotKeys.revision == revision)
            #expect(try macs.shared.contents() == files)
        }

        @Test("R5: an edit made while a hotkey waits counts as one")
        func anEditMadeWhileAHotkeyWaitsCounts() async throws {
            let (macs, jira, _) = try await twoLinks { macs, jira, _ in macs.a.bind(jira, to: 1) }
            macs.b.hotKeys.setBinding(FolderSyncMac.command(2), for: app)
            macs.at(10)
            macs.a.bind(jira, to: 2)
            try await macs.settle()
            macs.b.bind(jira, to: 3)
            try await macs.settle()
            for mac in macs.all { #expect(mac.hotKey(jira) == FolderSyncMac.command(3)) }
            #expect(macs.b.hotKeySource?.conflicts == [])
        }

        @Test("E35: an edit that brings an item back brings its alias and hotkey")
        func anItemComesBackWithItsAliasAndHotkey() async throws {
            let (macs, jira, _) = try await twoLinks { macs, jira, _ in
                macs.a.bind(jira, to: 1)
                macs.a.aliases.setAlias("j", for: FolderSyncMac.entryID(jira))
            }
            try macs.b.goOffline()
            macs.a.at(10, 5)
            try macs.a.deleteLink(jira)
            try await macs.settle([macs.a, macs.c])
            #expect(macs.c.hotKey(jira) == nil)
            #expect(macs.c.aliases.aliases.isEmpty)
            macs.b.at(10, 10)
            try macs.b.editLink(jira, link: "https://b.example.com")
            macs.at(11)
            try macs.b.goOnline()
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.quicklinks.quicklink(id: jira)?.link == "https://b.example.com")
                #expect(mac.hotKey(jira) == FolderSyncMac.command(1))
                #expect(mac.aliases.alias(for: FolderSyncMac.entryID(jira)) == "j")
            }
        }

        @Test("E36: a deleted item's hotkey is free again")
        func aDeletedItemsHotkeyIsFreeAgain() async throws {
            let (macs, jira, wiki) = try await twoLinks { macs, jira, _ in macs.a.bind(jira, to: 1) }
            macs.at(10)
            try macs.a.deleteLink(jira)
            try await macs.settle()
            #expect(macs.b.hotKey(jira) == nil)
            macs.b.bind(wiki, to: 1)
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.hotKey(wiki) == FolderSyncMac.command(1))
                #expect(mac.hotKeySource?.conflicts == [])
            }
        }

        @Test func aliasesAndHotkeysOfQuickActionsSync() async throws {
            let macs = try await ThreeMacs.joined()
            macs.at(10)
            let action = try macs.a.quickActions.add(
                CustomQuickAction(name: "Fix", instructions: "Fix it", createdAt: macs.a.time))
            macs.a.aliases.setAlias("f", for: action.entryID)
            macs.a.hotKeys.setBinding(FolderSyncMac.command(1), for: .quickAction(id: action.id))
            try await macs.settle()
            #expect(macs.c.aliases.alias(for: action.entryID) == "f")
            #expect(macs.c.hotKeys.binding(for: .quickAction(id: action.id)) == FolderSyncMac.command(1))
            // Cleared on an item that stays, they are deletions.
            macs.c.aliases.setAlias("", for: action.entryID)
            macs.c.hotKeys.setBinding(nil, for: .quickAction(id: action.id))
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.quickActions.actions.count == 1)
                #expect(mac.aliases.aliases.isEmpty)
                #expect(mac.hotKeys.binding(for: .quickAction(id: action.id)) == nil)
            }
        }

        @Test("E37: rows only this Mac has stay here, after the ones that sync")
        func rowsOnlyThisMacHasStayHere() async throws {
            let greet = ExtensionCommandID(extensionID: "hello", command: "greet").entryID
            let shortcut = AppleShortcut.entryID(for: UUID())
            let snippet = StoredSnippet.entryIDPrefix + "/Snippets/hello.md"
            let macs = try await ThreeMacs.joined { macs in
                macs.a.favorites.replace(keys: ["com.example.app", shortcut, greet, snippet])
                macs.b.favorites.replace(keys: ["com.example.app", greet])
            }
            #expect(macs.c.favorites.keys == ["com.example.app"])
            let files = try macs.shared.contents()
            macs.at(10)
            macs.b.favorites.remove(keys: [greet])
            try await macs.settle()
            #expect(try macs.shared.contents() == files)
            let jira = FolderSyncMac.entryID(try macs.b.addLink("Jira"))
            macs.b.favorites.replace(keys: ["com.example.app", jira])
            try await macs.settle()
            #expect(macs.a.favorites.keys == ["com.example.app", jira, shortcut, greet, snippet])
            #expect(macs.b.favorites.keys == ["com.example.app", jira])
        }

        @Test("R5: a list taken with a change of its own isn't sent back or taken again")
        func aListTakenWithAChangeIsNotSentBack() async throws {
            let shell = Fallback.builtin(.runShellCommand).id
            let macs = try await ThreeMacs.joined { macs in
                macs.b.fallbacks.replace(order: [], disabled: [shell])
                macs.a.fallbacks.replace(order: ["define"], disabled: [])
            }
            #expect(macs.a.fallbacks.disabledIDs.isEmpty)
            #expect(macs.b.fallbacks.orderedIDs == ["define"])
            #expect(macs.b.fallbacks.disabledIDs == [shell])
            #expect(macs.b.entry(.fallbacks, "fallbacks")?.isApplied == true)
            #expect(try macs.agree())
        }

        @Test("E26: commands aren't deleted while AI is off, and catch up a second after it is on")
        func commandsAreNotDeletedWhileAIIsOff() async throws {
            let macs = try await ThreeMacs.joined { macs in
                try macs.a.presets.add(ChatPreset(name: "Review", instructions: "Read it"))
            }
            macs.b.isAIEnabled = false
            macs.at(10)
            try macs.a.presets.add(ChatPreset(name: "Plan", instructions: "Plan it"))
            try await macs.settle()
            #expect(macs.b.presets.presets.map(\.name) == ["Review"])
            #expect(try macs.shared.document(of: macs.b).items.count == 2)
            #expect(try macs.shared.document(of: macs.b).items.allSatisfy { $0.payload != nil })
            #expect(macs.b.waits.isEmpty)
            macs.b.isAIEnabled = true
            try await macs.settle()
            #expect(macs.b.waits == [.seconds(1)])
            #expect(Set(macs.b.presets.presets.map(\.name)) == ["Plan", "Review"])
        }

        @Test("R14: commands that load late aren't read as deleted")
        func commandsThatLoadLateAreNotReadAsDeleted() async throws {
            let macs = try await ThreeMacs.joined { macs in
                try macs.a.presets.add(ChatPreset(name: "Review", instructions: "Read it"))
            }
            macs.b.isAIEnabled = false
            await macs.b.sync()
            macs.b.isAIEnabled = true
            // Reading the file again starts from an empty list; the wait is what lets it finish.
            let presets = macs.b.presets.presets
            for preset in presets { try macs.b.presets.remove(id: preset.id) }
            macs.b.onWait = { for preset in presets { try macs.b.presets.add(preset) } }
            macs.at(10)
            try await macs.settle()
            for mac in macs.all { #expect(mac.presets.presets.map(\.name) == ["Review"]) }
        }

        @Test("E39: a source that joins late still loses to a later edit")
        func aSourceThatJoinsLateLosesToALaterEdit() async throws {
            let macs = try await ThreeMacs()
            let id = UUID()
            for mac in [macs.a, macs.b] {
                try mac.presets.add(
                    ChatPreset(id: id, name: "Review", instructions: "Old", createdAt: mac.time))
            }
            macs.at(8)
            await macs.a.sync()
            macs.at(8, 1)
            var preset = try #require(macs.a.presets.presets.first)
            preset.instructions = "New"
            try macs.a.presets.update(preset)
            macs.b.isAIEnabled = false
            try await macs.settle()
            #expect(macs.b.store.state.joined[.chatPresets] == nil)
            #expect(macs.b.presets.presets.map(\.instructions) == ["Old"])
            macs.at(10)
            macs.b.isAIEnabled = true
            try await macs.settle()
            for mac in macs.all { #expect(mac.presets.presets.map(\.instructions) == ["New"]) }
        }

        /// Jira and Wiki on every Mac.
        private func twoLinks(
            _ prepare: (ThreeMacs, UUID, UUID) throws -> Void = { _, _, _ in }
        ) async throws -> (ThreeMacs, jira: UUID, wiki: UUID) {
            let macs = try await ThreeMacs()
            macs.at(8)
            let jira = try macs.a.addLink("Jira")
            let wiki = try macs.a.addLink("Wiki")
            try prepare(macs, jira, wiki)
            try await macs.settle()
            return (macs, jira, wiki)
        }
    }
}
