import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    @Suite("Stamp")
    struct FolderSyncStampTests {
        @Test(arguments: [
            // An edit beats a baseline, however late the baseline joined.
            (stamp(.edit, 1, "B"), stamp(.baseline, 9, "A")),
            // Later edit.
            (stamp(.edit, 2, "B"), stamp(.edit, 1, "A")),
            // Earlier join.
            (stamp(.baseline, 1, "B"), stamp(.baseline, 2, "A")),
            // Same time: the smaller identifier.
            (stamp(.edit, 1, "A"), stamp(.edit, 1, "B")),
            (stamp(.baseline, 1, "A"), stamp(.baseline, 1, "B"))
        ])
        func theWinnerOutranksTheLoser(_ winner: FolderSyncStamp, _ loser: FolderSyncStamp) {
            #expect(winner > loser)
            #expect(!(loser > winner))
        }

        @Test func anEditTakesTheCurrentTimeInMilliseconds() {
            let now = Date(timeIntervalSince1970: 1_798_132_800.123)
            let edit = FolderSyncStamp.edit(at: now, after: nil, by: "A")
            #expect(edit == Self.stamp(.edit, 1_798_132_800_123, "A"))
            #expect(FolderSyncStamp.edit(at: now, after: Self.stamp(.edit, 5, "B"), by: "A") == edit)
        }

        @Test(arguments: [FolderSyncStamp.Kind.edit, .baseline])
        func anEditOutranksTheVersionItWasMadeOnWhenThatClockRunsAhead(_ kind: FolderSyncStamp.Kind) {
            let known = Self.stamp(kind, 3_600_000, "A")
            let edit = FolderSyncStamp.edit(at: Date(timeIntervalSince1970: 600), after: known, by: "B")
            #expect(edit == Self.stamp(.edit, 3_600_001, "B"))
            #expect(edit > known)
        }

        private static func stamp(
            _ kind: FolderSyncStamp.Kind, _ time: Int64, _ deviceID: String
        ) -> FolderSyncStamp {
            FolderSyncStamp(kind: kind, time: time, deviceID: deviceID)
        }
    }
}
