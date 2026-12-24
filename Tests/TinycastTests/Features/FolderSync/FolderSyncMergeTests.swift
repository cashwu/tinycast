import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    /// Payloads here read "name|content", and items sharing a name are copies.
    @Suite("Merge")
    struct FolderSyncMergeTests {
        private static let ten: Int64 = 36_000_000
        private static let minute: Int64 = 60_000

        @Test("E2: the later offline edit wins")
        func theLaterEditWins() {
            let edits = [
                item("jira", "Jira|A", .edit, Self.ten, "A"),
                item("jira", "Jira|B", .edit, Self.ten + 5 * Self.minute, "B")
            ]
            #expect(results(of: edits) == [[edits[1]]])
        }

        @Test("E3: equal times go to the smaller identifier")
        func equalTimesGoToTheSmallerIdentifier() {
            let edits = [
                item("jira", "Jira|A", .edit, Self.ten, "A"), item("jira", "Jira|B", .edit, Self.ten, "B")
            ]
            #expect(results(of: edits) == [[edits[0]]])
        }

        @Test("E4: an edit made on a version from a fast clock wins")
        func anEditMadeOnAVersionFromAFastClockWins() {
            let fast = item("jira", "Jira|A", .edit, Self.ten + 60 * Self.minute, "A")
            var edited = fast
            edited.payload = Data("Jira|B".utf8)
            edited.stamp = .edit(
                at: Date(timeIntervalSince1970: Double(Self.ten + 10 * Self.minute) / 1000),
                after: fast.stamp, by: "B")
            #expect(results(of: [fast, edited]) == [[edited]])
        }

        @Test func aDeletionAndAnEditCompareLikeTwoEdits() {
            let edit = item("jira", "Jira|B", .edit, Self.ten, "B")
            let earlier = item("jira", nil, .edit, Self.ten - 1, "A")
            let later = item("jira", nil, .edit, Self.ten + 1, "A")
            #expect(results(of: [edit, earlier]) == [[edit]])
            #expect(results(of: [edit, later]) == [[later]])
        }

        @Test func oneStampOnTwoContentsStillHasOneWinner() {
            let first = item("jira", "Jira|1", .edit, Self.ten, "A")
            let second = item("jira", "Jira|2", .edit, Self.ten, "A")
            let deletion = item("jira", nil, .edit, Self.ten, "A")
            #expect(results(of: [first, second, deletion]) == [[second]])
        }

        @Test("E10: of two new items with one name, the later stays")
        func theLaterOfTwoCopiesStays() {
            let older = item("a", "Jira|A", .edit, Self.ten, "A")
            let newer = item("b", "Jira|B", .edit, Self.ten + 5 * Self.minute, "B")
            let deletion = item("a", nil, .edit, Self.ten + 1, "A")
            #expect(results(of: [older, newer]) == [[deletion, newer]])

            // C may hear of one before the other.
            for first in [older, newer] {
                let known = Array(merge([first]).values)
                #expect(sorted(merge(known + [older, newer])) == [deletion, newer])
            }
        }

        @Test func aDeletedBaselineCopyKeepsItsStampAndStaysDeleted() {
            let first = item("b", "Search|same", .baseline, 100, "B")
            let second = item("c", "Search|same", .baseline, 200, "C")
            let merged = [first, item("c", nil, .baseline, 200, "C")]
            #expect(results(of: [first, second]) == [merged])
            #expect(results(of: merged + [first, second]) == [merged])
        }

        @Test func aStaleFileNeverBringsBackADeletedBaselineCopy() {
            // The copy it was deleted for has a new name, so nothing would delete it a second time.
            let renamed = item("b", "Find|same", .edit, 300, "B")
            let deleted = item("c", nil, .baseline, 200, "C")
            let stale = item("c", "Search|same", .baseline, 200, "C")
            #expect(results(of: [renamed, deleted, stale]) == [[renamed, deleted]])
        }

        @Test func aDeletionAndAnotherMacsBaselineAtOneTimeGoToTheSmallerIdentifier() {
            let deleted = item("a", nil, .baseline, 5, "A")
            #expect(results(of: [deleted, item("a", "Jira|B", .baseline, 5, "B")]) == [[deleted]])
        }

        @Test(arguments: [
            (FolderSyncStamp.Kind.edit, Int64(150)), (.baseline, 100)
        ])
        func deletingABaselineCopySparesAnyVersionThatOutranksIt(
            _ kind: FolderSyncStamp.Kind, _ time: Int64
        ) {
            // C joined and deleted its copy before the file with B's version had arrived.
            let joined = item("a", "Jira|C", .baseline, 200, "C")
            let other = item("c", "Jira|A", .edit, 120, "A")
            let late = item("a", "Wiki|B", kind, time, "B")
            let fileOfC = sorted(merge([joined, other]))
            #expect(fileOfC == [item("a", nil, .baseline, 200, "C"), other])
            #expect(results(of: fileOfC + [late]) == [[late, other]])
            #expect(results(of: [joined, other, late]) == [[late, other]])
        }

        @Test func copiesWithOneStampKeepTheSmallerKey() {
            let first = item("a", "Search|same", .baseline, 100, "A")
            let second = item("b", "Search|same", .baseline, 100, "A")
            #expect(results(of: [first, second]) == [[first, item("b", nil, .baseline, 100, "A")]])
        }

        @Test func onlyOneOfSeveralCopiesStays() {
            let copies = (1...4).map { item("\($0)", "Jira|\($0)", .edit, Int64($0), "A") }
            let deletions = (1...3).map { item("\($0)", nil, .edit, Int64($0) + 1, "A") }
            #expect(results(of: copies) == [deletions + [copies[3]]])
        }

        @Test func aDeletedCopyLeavesTheOtherAlone() {
            let kept = item("a", "Jira|A", .edit, 1, "A")
            let deleted = item("b", nil, .edit, 2, "B")
            #expect(results(of: [kept, deleted]) == [[kept, deleted]])
        }

        @Test("E31: a copy deleted on an old reading comes back with its later edit")
        func aLaterEditOutlivesTheDeletionOfAnOldCopy() {
            let created = item("a", "Jira|10:00", .edit, Self.ten, "A")
            let edited = item("a", "Jira|10:08", .edit, Self.ten + 8 * Self.minute, "A")
            let other = item("b", "Jira|B", .edit, Self.ten + 5 * Self.minute, "B")
            let expected = [edited, item("b", nil, .edit, Self.ten + 5 * Self.minute + 1, "B")]

            let fileOfA = sorted(merge([edited, other]))
            let staleFileOfB = sorted(merge([other, created]))
            #expect(fileOfA == expected)
            #expect(staleFileOfB == [item("a", nil, .edit, Self.ten + 1, "A"), other])
            #expect(results(of: fileOfA + staleFileOfB) == [expected])
        }

        @Test func anEditMadeTheMillisecondACopyWasDeletedStillWins() {
            // B renamed what A's fast clock had stamped; C deleted the old copy before hearing of it.
            let created = item("a", "Jira|A", .edit, Self.ten, "A")
            let renamed = item("a", "Wiki|A", .edit, Self.ten + 1, "B")
            let other = item("c", "Jira|C", .edit, Self.ten + 5, "C")
            let fileOfC = sorted(merge([created, other]))
            #expect(fileOfC == [item("a", nil, .edit, Self.ten + 1, "A"), other])
            #expect(results(of: fileOfC + [renamed]) == [[renamed, other]])
        }

        @Test("E32: two items that swapped names both stay")
        func swappedNamesAreNotCopies() {
            let old = [item("a", "Jira|1", .edit, 1, "A"), item("b", "Wiki|2", .edit, 2, "A")]
            let new = [item("a", "Wiki|1", .edit, 3, "A"), item("b", "Jira|2", .edit, 4, "A")]
            #expect(results(of: old + new) == [new])
        }

        @Test("E33: items the source doesn't call copies both stay")
        func itemsThatAreNotCopiesBothStay() {
            let items = [
                item("a", "Search|google.com", .baseline, 1, "A"),
                item("c", "Google|google.com", .baseline, 2, "C")
            ]
            #expect(results(of: items) == [items])
        }

        @Test func onlyItemsOfOneSourceAreCopies() {
            let items = [
                item("a", "Fix|same", .edit, 1, "A", source: .chatPresets),
                item("a", "Fix|same", .edit, 2, "A", source: .quickActions)
            ]
            #expect(results(of: items) == [items])
        }

        @Test func anItemItsSourceCannotDecodeIsNeverACopy() {
            let items = [item("a", "?", .edit, 1, "A"), item("b", "?", .edit, 2, "A")]
            #expect(results(of: items) == [items])
        }

        private func merge(_ items: [FolderSyncItem]) -> [FolderSyncItem.ID: FolderSyncItem] {
            FolderSyncItem.merge(
                items,
                decode: { item -> [Substring]? in
                    let parts = item.payload.map { String(decoding: $0, as: UTF8.self) }?
                        .split(separator: "|").map { $0 }
                    return parts?.count == 2 ? parts : nil
                },
                isCopy: { $0[0] == $1[0] })
        }

        /// The distinct outcomes over every order the items could arrive in: one, when order is moot.
        private func results(of items: [FolderSyncItem]) -> [[FolderSyncItem]] {
            Self.permutations(items).map { sorted(merge($0)) }.reduce(into: []) { outcomes, outcome in
                if !outcomes.contains(outcome) { outcomes.append(outcome) }
            }
        }

        private func sorted(_ items: [FolderSyncItem.ID: FolderSyncItem]) -> [FolderSyncItem] {
            items.values.sorted { ($0.key, $0.source.rawValue) < ($1.key, $1.source.rawValue) }
        }

        private static func permutations(_ items: [FolderSyncItem]) -> [[FolderSyncItem]] {
            guard !items.isEmpty else { return [[]] }
            return items.indices.flatMap { index in
                var rest = items
                let first = rest.remove(at: index)
                return permutations(rest).map { [first] + $0 }
            }
        }

        private func item(
            _ key: String, _ payload: String?, _ kind: FolderSyncStamp.Kind, _ time: Int64,
            _ deviceID: String, source: FolderSyncSourceID = .quicklinks
        ) -> FolderSyncItem {
            FolderSyncItem(
                source: source, key: key,
                stamp: FolderSyncStamp(kind: kind, time: time, deviceID: deviceID),
                payload: payload.map { Data($0.utf8) })
        }
    }
}
