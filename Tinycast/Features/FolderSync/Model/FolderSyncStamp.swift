import Foundation

/// Decides which version of an item wins; every Mac orders stamps the same way.
struct FolderSyncStamp: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// Content that was on a Mac when it joined.
        case baseline
        /// An addition, change or deletion made after joining.
        case edit
    }

    let kind: Kind
    /// Milliseconds since 1970. A baseline has the time its source joined, or just before the one whose
    /// deletion it undoes; an edit's time can be later than when it happened, to outrank the version it
    /// replaces.
    let time: Int64
    let deviceID: String

    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    /// Outranks `known`, the version the edit was made on, even when that Mac's clock runs ahead.
    static func edit(at now: Date, after known: Self?, by deviceID: String) -> Self {
        let time = max(milliseconds(now), known.map { $0.time + 1 } ?? .min)
        return Self(kind: .edit, time: time, deviceID: deviceID)
    }

    /// Deletes the copy this stamp belongs to. Not timed by the clock, so every Mac gets the same
    /// stamp and an edit this Mac hasn't seen yet still wins.
    var deletingCopy: Self {
        // A baseline's deletion stays below every edit, even one made before that Mac joined.
        kind == .baseline ? self : Self(kind: .edit, time: time + 1, deviceID: deviceID)
    }

    /// Just outranks this deletion and keeps its kind, so bringing an item back never beats an edit
    /// this Mac hasn't seen.
    func restored(by deviceID: String) -> Self {
        Self(kind: kind, time: kind == .baseline ? time - 1 : time + 1, deviceID: deviceID)
    }
}

/// The greater stamp wins; `FolderSyncItem` settles a content against a deletion at the same time.
extension FolderSyncStamp: Comparable {
    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.kind != rhs.kind { return lhs.kind == .baseline }
        if lhs.time != rhs.time {
            // The Mac that joined first keeps its content; among edits the last one counts.
            return lhs.kind == .baseline ? lhs.time > rhs.time : lhs.time < rhs.time
        }
        return lhs.deviceID > rhs.deviceID
    }
}
