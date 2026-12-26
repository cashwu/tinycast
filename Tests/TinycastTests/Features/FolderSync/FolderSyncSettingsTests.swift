import Carbon.HIToolbox
import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// Preferences and the hotkeys, aliases and hidden items settings.json names, over the real stores.
    @Suite("Settings")
    @MainActor
    struct FolderSyncSettingsTests {
        private let safari = "com.example.safari"
        private let mail = "com.example.mail"
        private let notes = "com.example.notes"

        // MARK: Preferences

        @Test("E51: preferences reach every Mac, feature switches included")
        func preferencesReachEveryMac() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true)
            macs.at(10)
            macs.a.settings.appearance = .dark
            macs.a.settings.language = .chineseTraditional
            macs.a.settings.emojiEnabled = false
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.settings.appearance == .dark)
                #expect(mac.settings.language == .chineseTraditional)
                #expect(!mac.settings.emojiEnabled)
            }
            #expect(try macs.agree())
        }

        @Test("E102: each Mac keeps its own places for notes and snippets")
        func placesStayOnTheirMac() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true)
            for mac in macs.all {
                mac.settings.notesFolder = "~/\(mac.name)/Notes"
                mac.settings.snippetsFolder = "~/\(mac.name)/Snippets"
            }
            macs.at(10)
            macs.a.settings.appearance = .dark
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.settings.appearance == .dark)
                #expect(mac.settings.notesFolder == "~/\(mac.name)/Notes")
                #expect(mac.settings.snippetsFolder == "~/\(mac.name)/Snippets")
            }
        }

        @Test("R23: every settings.json key syncs once, apart from what the shortcut sources carry")
        func everyKeySyncsOnce() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true)
            let keys = Set(
                try macs.shared.document(of: macs.a).items.filter { $0.source == .settings }.map(\.key))
            let left = Set(SettingsFileKey.allCases.map(\.rawValue)).subtracting(keys)
            #expect(
                left == [
                    "general.launcherShortcut", "applications.apps", "systemSettings.panes",
                    "systemActions.actions", "commands.builtIn", "quicklinks.commands", "ai.commands",
                    "quickActions.commands", "dictation.shortcut", "fileSearch.commands", "notes.commands",
                    "snippets.commands", "navigation.commands", "windowManagement.shortcuts",
                    "windowManagement.aliases", "windowManagement.commands", "clipboard.commands",
                    "emoji.commands", "calendar.commands", "notes.folder", "snippets.folder"
                ])
        }

        @Test("E52: offline changes to two settings both stay")
        func changesToTwoSettingsBothStay() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true)
            try await editOffline(macs, a: { $0.settings.appearance = .dark }) {
                $0.settings.clipboardRetention = .week
            }
            for mac in macs.all {
                #expect(mac.settings.appearance == .dark)
                #expect(mac.settings.clipboardRetention == .week)
            }
        }

        @Test("E53: of two offline changes to one setting the later stays")
        func theLaterChangeToASettingStays() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true)
            try await editOffline(macs, a: { $0.settings.appearance = .dark }) {
                $0.settings.appearance = .light
            }
            for mac in macs.all { #expect(mac.settings.appearance == .light) }
        }

        @Test("E54: a Mac that joins takes the settings, and adds its hotkeys to the others'")
        func aJoiningMacTakesTheSettings() async throws {
            let macs = try await ThreeMacs(syncsSettings: true)
            for mac in macs.all { for app in [safari, mail] { try mac.install(app) } }
            let retention = macs.a.settings.clipboardRetention
            macs.a.bind(app: safari, to: 1)
            macs.at(8)
            try await macs.settle([macs.a, macs.b])
            macs.c.settings.clipboardRetention = retention == .day ? .week : .day
            macs.c.bind(app: mail, to: 2)
            macs.at(9)
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.settings.clipboardRetention == retention)
                #expect(mac.hotKey(app: safari) == FolderSyncMac.command(1))
                #expect(mac.hotKey(app: mail) == FolderSyncMac.command(2))
            }
        }

        @Test(
            "E55: a setting new to a later version takes the value changed elsewhere",
            arguments: [true, false])
        func aNewSettingTakesTheChangedValue(hasSeenIt: Bool) async throws {
            let macs = try await ThreeMacs(syncsSettings: true)
            for mac in macs.all { mac.unknownSettings = [.windowGap] }
            macs.at(8)
            try await macs.settle()
            if !hasSeenIt { try macs.b.goOffline() }
            macs.a.unknownSettings = []
            await macs.a.relaunch()
            macs.at(9)
            await macs.a.sync()
            macs.at(10)
            macs.a.settings.windowGap = 12
            await macs.a.sync()
            await macs.b.sync()
            #expect((macs.b.entry(.settings, "windowManagement.gap") != nil) == hasSeenIt)
            #expect(macs.b.settings.windowGap != 12)

            for mac in [macs.b, macs.c] {
                mac.unknownSettings = []
                await mac.relaunch()
            }
            macs.at(11)
            if !hasSeenIt { try macs.b.goOnline() }
            try await macs.settle()
            for mac in macs.all { #expect(mac.settings.windowGap == 12) }
        }

        @Test("E56: a setting new to both is changed by whoever changes it first")
        func aNewSettingNobodyChangedCanStillBeChanged() async throws {
            let macs = try await ThreeMacs(syncsSettings: true)
            for mac in macs.all { mac.unknownSettings = [.windowGap] }
            macs.at(8)
            try await macs.settle()
            for (hour, mac) in [(9, macs.a), (10, macs.b), (11, macs.c)] {
                mac.unknownSettings = []
                await mac.relaunch()
                macs.at(hour)
                await mac.sync()
                #expect(mac.entry(.settings, "windowManagement.gap")?.item.stamp.kind == .baseline)
            }
            try await macs.settle()
            macs.at(12)
            macs.b.settings.windowGap = 12
            try await macs.settle()
            for mac in macs.all { #expect(mac.settings.windowGap == 12) }
        }

        @Test("E57: a setting this version doesn't have stays in its file as it came")
        func anUnknownSettingStaysInTheFile() async throws {
            let macs = try await ThreeMacs(syncsSettings: true)
            macs.b.unknownSettings = [.windowGap]
            macs.at(8)
            try await macs.settle()
            macs.at(9)
            macs.a.settings.windowGap = 12
            try await macs.settle()
            macs.at(10)
            macs.b.settings.appearance = .dark
            try await macs.settle()
            #expect(macs.a.settings.windowGap == 12)
            #expect(macs.a.settings.appearance == .dark)
            #expect(try macs.agree())
            let item = try macs.shared.document(of: macs.b).items.first {
                $0.key == "windowManagement.gap"
            }
            #expect(item?.stamp.time == FolderSyncStamp.milliseconds(FolderSyncMac.day) + 9 * 3_600_000)
            #expect(item?.payload != nil)
        }

        @Test("E62: a value this Mac can't use is passed over, kept in its file and not tried again")
        func aValueThisMacCannotUseIsPassedOver() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true)
            let language = macs.b.settings.language
            macs.a.at(10)
            macs.a.settings.appearance = .dark
            await macs.a.sync()
            // As a version that still has the language would have written it.
            var document = try macs.shared.document(of: macs.a)
            let index = try #require(document.items.firstIndex { $0.key == "general.language" })
            document.items[index].stamp = .edit(at: macs.a.time, after: nil, by: document.deviceID)
            document.items[index].payload = Data(#"{"general":{"language":"de"}}"#.utf8)
            try document.encoded().write(to: macs.shared.file(of: macs.a))
            macs.b.at(11)
            await macs.b.sync()
            #expect(macs.b.settings.language == language)
            #expect(macs.b.settings.appearance == .dark)
            #expect(try macs.shared.document(of: macs.b).items.contains(document.items[index]))
            #expect(macs.b.entry(.settings, "general.language")?.isApplied == true)

            let files = try macs.shared.contents()
            await macs.b.relaunch()
            await macs.b.sync()
            #expect(try macs.shared.contents() == files)
            #expect(macs.b.settings.language == language)
        }

        @Test("E67: AI switched on elsewhere comes with its commands, and none is deleted")
        func aiSwitchedOnElsewhereComesWithItsCommands() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true) { macs in
                for mac in macs.all { mac.settings.aiEnabled = false }
            }
            macs.at(10)
            macs.a.settings.aiEnabled = true
            try macs.a.presets.add(ChatPreset(name: "Review", instructions: "Read it"))
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.settings.aiEnabled)
                #expect(mac.presets.presets.map(\.name) == ["Review"])
                let commands = try macs.shared.document(of: mac).items.filter { $0.source == .chatPresets }
                #expect(commands.count == 1)
                #expect(commands.allSatisfy { $0.payload != nil })
            }
        }

        @Test("E68: a relaunch with nothing changed writes nothing")
        func aRelaunchWithNothingChangedWritesNothing() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true) { macs in
                try macs.a.layouts.add(self.layout("Desk"))
                for mac in macs.all { try mac.install(self.safari) }
                macs.a.bind(app: self.safari, to: 1)
                macs.a.setHidden(true, self.safari)
            }
            let files = try macs.shared.contents()
            for mac in macs.all { await mac.relaunch() }
            let state = try Data(contentsOf: macs.b.stateFile)
            macs.at(10)
            let revisions = [
                macs.b.hotKeys.revision, macs.b.aliases.revision, macs.b.visibility.revision
            ]
            for mac in macs.all { await mac.sync() }
            #expect(try macs.shared.contents() == files)
            #expect(try Data(contentsOf: macs.b.stateFile) == state)
            #expect(
                revisions == [
                    macs.b.hotKeys.revision, macs.b.aliases.revision, macs.b.visibility.revision
                ])
        }

        // MARK: Hotkeys, aliases and hidden items

        @Test("E58: offline changes to different apps all stay")
        func changesToDifferentAppsAllStay() async throws {
            let macs = try await withApps()
            try await editOffline(macs, a: { $0.aliases.setAlias("s", for: self.safari) }) {
                $0.bind(app: self.mail, to: 2)
                $0.setHidden(true, self.notes)
            }
            for mac in macs.all {
                #expect(mac.aliases.aliases == [safari: "s"])
                #expect(mac.hotKey(app: mail) == FolderSyncMac.command(2))
                #expect(mac.visibility.hiddenItemKeys == [notes])
            }
            macs.at(12)
            macs.b.setHidden(false, notes)
            try await macs.settle()
            for mac in macs.all { #expect(!mac.isHidden(notes)) }
        }

        @Test("R23: everything settings.json gives a hotkey, alias or hidden mark syncs, and nothing else")
        func everythingSettingsNamesSyncs() async throws {
            let pane = "com.example.pane"
            let macs = try await withApps()
            for mac in macs.all {
                mac.list(pane, at: URL(filePath: "/System/pane.appex"), kind: .systemSettings)
            }
            let room = Room(
                name: "Work", windows: [RoomWindow(bundleID: safari, appName: "Safari", title: "Home")])
            let size = CustomWindowSize(
                name: "Small", width: .init(50, .percent), height: .init(50, .percent))
            macs.at(10)
            try macs.a.rooms.add(room)
            try macs.a.sizes.add(size)
            let action = SystemActionCatalog.all[0]
            let command = WindowCommandCatalog.all[0]
            let chords: [HotKeyAction: HotKeyBinding] = [
                .togglePalette: key(0), .dictation: key(1), .command(.clipboardHistory): key(2),
                .settingsPane(bundleID: pane): key(3), .systemAction(id: action.id): key(4),
                .windowCommand(id: command.id): key(5), .windowRoom(id: room.id): key(6),
                .customWindowSize(id: size.id): key(7)
            ]
            let quit = CommandID.quit.rawValue
            let aliased = [
                pane, quit, action.entryID, command.entryID, room.entryID, size.entryID
            ]
            let hidden: Set = [pane, quit, action.entryID]
            for (action, chord) in chords { macs.a.hotKeys.setBinding(chord, for: action) }
            for key in aliased { macs.a.aliases.setAlias("x", for: key) }
            for key in hidden { macs.a.setHidden(true, key) }
            // Stay here: things not every Mac has.
            let own = HotKeyAction.snippet(id: "/Snippets/hello.md")
            let ownKey = try #require(own.entryID)
            macs.a.hotKeys.setBinding(key(8), for: own)
            macs.a.aliases.setAlias("x", for: ownKey)
            macs.a.setHidden(true, ownKey)
            try await macs.settle()
            for mac in [macs.b, macs.c] {
                for (action, chord) in chords { #expect(mac.hotKeys.binding(for: action) == chord) }
                #expect(mac.hotKeys.binding(for: own) == nil)
                #expect(Set(mac.aliases.aliases.keys) == Set(aliased))
                #expect(mac.visibility.hiddenItemKeys == hidden)
            }
        }

        @Test("E74: a hidden window layout stays hidden on its own Mac only")
        func aHiddenLayoutStaysHiddenHereOnly() async throws {
            let layout = layout("Desk")
            let macs = try await ThreeMacs.joined(syncsSettings: true) { try $0.a.layouts.add(layout) }
            macs.at(10)
            macs.a.setHidden(true, layout.entryID)
            try await macs.settle()
            #expect(macs.a.isHidden(layout.entryID))
            #expect(!macs.b.isHidden(layout.entryID))
            #expect(macs.b.layouts.layouts.map(\.id) == [layout.id])
        }

        @Test("E70: a window layout comes and goes with its alias and hotkey")
        func aLayoutComesAndGoesWithItsShortcuts() async throws {
            let macs = try await ThreeMacs.joined(syncsSettings: true)
            let layout = layout("Desk")
            macs.at(10)
            try macs.a.layouts.add(layout)
            macs.a.aliases.setAlias("d", for: layout.entryID)
            macs.a.hotKeys.setBinding(FolderSyncMac.command(1), for: .windowLayout(id: layout.id))
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.layouts.layouts.map(\.name) == ["Desk"])
                #expect(mac.aliases.alias(for: layout.entryID) == "d")
                #expect(
                    mac.hotKeys.binding(for: .windowLayout(id: layout.id)) == FolderSyncMac.command(1))
            }
            let payload = try #require(macs.a.entry(.settings, "windowManagement.layouts")?.item.payload)
            let text = String(decoding: payload, as: UTF8.self)
            #expect(text.contains("Desk") && !text.contains("shortcut") && !text.contains("alias"))

            macs.at(11)
            deleteLayout(layout, on: macs.a)
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.layouts.layouts.isEmpty)
                #expect(mac.aliases.aliases.isEmpty)
                #expect(mac.hotKeys.binding(for: .windowLayout(id: layout.id)) == nil)
            }
        }

        @Test("E71: Include Shift changes with every Hyper Key hotkey, then nothing is written")
        func includeShiftChangesWithEveryHyperHotkey() async throws {
            let macs = try await withApps { macs in
                macs.a.settings.hyperKey = .capsLock
                macs.a.settings.hyperKeyIncludesShift = false
                macs.a.hotKeys.setBinding(self.hyper(includesShift: false), for: .app(bundleID: self.safari))
            }
            for includesShift in [true, false] {
                macs.at(includesShift ? 10 : 11)
                macs.a.settings.hyperKeyIncludesShift = includesShift
                while macs.a.hotKey(app: safari) != hyper(includesShift: includesShift) { await Task.yield() }
                try await macs.settle()
                for mac in macs.all {
                    #expect(mac.settings.hyperKeyIncludesShift == includesShift)
                    #expect(mac.hotKey(app: safari) == hyper(includesShift: includesShift))
                    #expect(
                        mac.entry(.hotKeys, "hotkey.app." + safari)?.item.stamp.deviceID
                            == macs.a.store.state.deviceID)
                }
            }
        }

        // MARK: Conflicts

        @Test(
            "E59: a hotkey that moves or swaps between an app and a quicklink is no conflict",
            arguments: ["to the quicklink", "back", "swap"])
        func aHotkeyThatMovesIsNoConflict(kind: String) async throws {
            let jira = UUID()
            let macs = try await withApps { macs in
                try macs.a.addLink("Jira", id: jira)
                if kind == "back" {
                    macs.a.bind(jira, to: 1)
                } else {
                    macs.a.bind(app: self.safari, to: 1)
                    if kind == "swap" { macs.a.bind(jira, to: 2) }
                }
            }
            try macs.b.goOffline()
            macs.at(10)
            macs.a.bind(jira, to: kind == "back" ? nil : 1)
            macs.a.bind(app: safari, to: ["back": 1, "swap": 2][kind])
            await macs.a.sync()
            try macs.b.goOnline()
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.hotKey(jira) == (kind == "back" ? nil : FolderSyncMac.command(1)))
                #expect(mac.hotKey(app: safari) == ["back": 1, "swap": 2][kind].map(FolderSyncMac.command))
                #expect(mac.hotKeySource?.conflicts == [])
            }
        }

        @Test("E60, E61: an app and a quicklink with one hotkey: the later has it, until one is changed")
        func theLaterOfAnAppAndAQuicklinkGetsTheHotkey() async throws {
            let jira = UUID()
            let macs = try await withApps { try $0.a.addLink("Jira", id: jira) }
            try await editOffline(macs, a: { $0.bind(app: self.safari, to: 1) }) { $0.bind(jira, to: 1) }
            let conflict = HotKeyConflict(
                action: .app(bundleID: safari), binding: FolderSyncMac.command(1), owner: .quicklink(id: jira)
            )
            for mac in macs.all {
                #expect(mac.hotKey(jira) == FolderSyncMac.command(1))
                #expect(mac.hotKey(app: safari) == nil)
                #expect(mac.hotKeySource?.conflicts == [conflict])
            }
            let revision = macs.b.hotKeys.revision
            let state = try Data(contentsOf: macs.b.stateFile)
            await macs.b.sync()
            #expect(macs.b.hotKeys.revision == revision)
            #expect(try Data(contentsOf: macs.b.stateFile) == state)

            macs.at(12)
            macs.a.bind(app: safari, to: 2)
            try await macs.settle()
            for mac in macs.all {
                #expect(mac.hotKey(jira) == FolderSyncMac.command(1))
                #expect(mac.hotKey(app: safari) == FolderSyncMac.command(2))
                #expect(mac.hotKeySource?.conflicts == [])
            }
        }

        @Test("R30: an app that isn't on this Mac still holds the hotkey it has here")
        func anAbsentAppHoldsItsHotkey() async throws {
            let jira = UUID()
            let macs = try await withApps { macs in
                try macs.a.addLink("Jira", id: jira)
                macs.a.bind(app: self.safari, to: 1)
            }
            try macs.b.removeFromDisk(safari)
            macs.at(10)
            macs.a.bind(app: safari, to: nil)
            macs.a.bind(jira, to: 1)
            try await macs.settle()
            #expect(macs.c.hotKey(jira) == FolderSyncMac.command(1))
            #expect(macs.b.hotKey(jira) == nil)
            #expect(macs.b.hotKeySource?.conflicts?.map(\.owner) == [.app(bundleID: safari)])
        }

        @Test("E73: a held dictation key and a double tap of it conflict", arguments: [true, false])
        func aHeldDictationKeyConflictsWithADoubleTap(appIsLater: Bool) async throws {
            let macs = try await withApps { macs in macs.a.settings.dictationMode = .toggle }
            let app = HotKeyAction.app(bundleID: safari)
            let hold = HotKeyBinding.modifier(.rightCommand)
            let tap = HotKeyBinding.doubleTap(.command)
            for mac in [macs.a, macs.b] { try mac.goOffline() }
            macs.a.at(10, appIsLater ? 0 : 10)
            macs.a.settings.dictationMode = .pushToTalk
            macs.a.hotKeys.setBinding(hold, for: .dictation)
            await macs.a.sync()
            macs.b.at(10, 5)
            macs.b.hotKeys.setBinding(tap, for: app)
            await macs.b.sync()
            macs.at(11)
            for mac in [macs.a, macs.b] { try mac.goOnline() }
            try await macs.settle()
            let conflict =
                appIsLater
                ? HotKeyConflict(action: .dictation, binding: hold, owner: app)
                : HotKeyConflict(action: app, binding: tap, owner: .dictation)
            for mac in macs.all {
                #expect(mac.hotKeys.dictationHoldToTalk)
                #expect(mac.hotKeys.binding(for: app) == (appIsLater ? tap : nil))
                #expect(mac.hotKeys.binding(for: .dictation) == (appIsLater ? nil : hold))
                #expect(mac.hotKeySource?.conflicts == [conflict])
            }
        }

        // MARK: Helpers

        /// Safari, Mail and Notes on every Mac.
        private func withApps(_ prepare: (ThreeMacs) throws -> Void = { _ in }) async throws -> ThreeMacs {
            try await ThreeMacs.joined(syncsSettings: true) { macs in
                for mac in macs.all { for app in [safari, mail, notes] { try mac.install(app) } }
                try prepare(macs)
            }
        }

        /// A changes something at 10:00 and B at 10:05, neither seeing the other's until 11:00.
        private func editOffline(
            _ macs: ThreeMacs, a editA: (FolderSyncMac) -> Void, b editB: (FolderSyncMac) -> Void
        ) async throws {
            for (mac, minute) in [(macs.a, 0), (macs.b, 5)] {
                try mac.goOffline()
                mac.at(10, minute)
                if minute == 0 { editA(mac) } else { editB(mac) }
                await mac.sync()
            }
            macs.at(11)
            for mac in [macs.a, macs.b] { try mac.goOnline() }
            try await macs.settle()
        }

        private func layout(_ name: String) -> WindowLayout {
            WindowLayout(
                name: name,
                entries: [
                    WindowLayoutEntry(
                        bundleID: safari, display: WindowLayoutDisplay(uuid: "1", name: "Built-in"),
                        widthFraction: 1 / 3)
                ])
        }

        /// Removes a layout with everything that points at it, as its coordinator does.
        private func deleteLayout(_ layout: WindowLayout, on mac: FolderSyncMac) {
            mac.layouts.remove(id: layout.id)
            mac.hotKeys.setBinding(nil, for: .windowLayout(id: layout.id))
            mac.aliases.removeKeys([layout.entryID])
        }

        private func key(_ code: Int) -> HotKeyBinding {
            .combo(KeyShortcut(carbonKeyCode: code, carbonModifiers: cmdKey | optionKey))
        }

        private func hyper(includesShift: Bool) -> HotKeyBinding {
            .combo(
                KeyShortcut(
                    carbonKeyCode: kVK_ANSI_S,
                    carbonModifiers: controlKey | optionKey | cmdKey | (includesShift ? shiftKey : 0)))
        }
    }
}
