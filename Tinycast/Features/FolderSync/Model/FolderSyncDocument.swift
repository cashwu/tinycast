import Foundation

/// Names a source inside the synced files, so a raw value never changes. Cases follow sync order.
enum FolderSyncSourceID: String, CaseIterable, Codable, Sendable {
    case quicklinks, chatPresets, quickActions, favorites, fallbacks, settings, aliases, hiddenItems, hotKeys
}

struct FolderSyncItem: Codable, Equatable, Identifiable, Sendable {
    struct ID: Hashable, Sendable {
        let source: FolderSyncSourceID
        let key: String
    }

    let source: FolderSyncSourceID
    let key: String
    var stamp: FolderSyncStamp
    /// The source's own bytes, kept as they came; nil marks a deletion.
    var payload: Data?

    var id: ID { ID(source: source, key: key) }

    /// Each item's winning version, whatever the order of `items`.
    static func latest(_ items: [FolderSyncItem]) -> [ID: FolderSyncItem] {
        Dictionary(items.map { ($0.id, $0) }) { $0.isOutranked(by: $1) ? $1 : $0 }
    }

    /// Picks each item's winning version, then keeps one of every set of copies within a source.
    /// The order of `items` never matters. `decode` returns nil for an item that can't be a copy.
    static func merge<Content>(
        _ items: [FolderSyncItem], decode: (FolderSyncItem) -> Content?,
        isCopy: (Content, Content) -> Bool
    ) -> [ID: FolderSyncItem] {
        var winners = latest(items)
        let candidates = winners.values.filter { $0.payload != nil }
            .sorted { $0.stamp == $1.stamp ? $0.key < $1.key : $0.stamp > $1.stamp }
        var kept: [FolderSyncSourceID: [Content]] = [:]
        for item in candidates {
            guard let content = decode(item) else { continue }
            if kept[item.source, default: []].contains(where: { isCopy($0, content) }) {
                winners[item.id]?.stamp = item.stamp.deletingCopy
                winners[item.id]?.payload = nil
            } else {
                kept[item.source, default: []].append(content)
            }
        }
        return winners
    }

    /// Among edits at one time content beats a deletion: deleting a copy can land on the very
    /// millisecond of an edit made elsewhere. One stamp on two contents still has one winner.
    private func isOutranked(by other: Self) -> Bool {
        if stamp.kind == .edit, other.stamp.kind == .edit, stamp.time == other.stamp.time,
            (payload == nil) != (other.payload == nil)
        {
            return payload == nil
        }
        guard stamp == other.stamp else { return stamp < other.stamp }
        // A baseline's deletion has the stamp of the copy it deletes.
        guard let payload, let otherPayload = other.payload else { return payload != nil }
        return payload.lexicographicallyPrecedes(otherPayload)
    }
}

extension FolderSyncItem {
    /// Times past this can't be right, and adding to them could overflow.
    private static let timeLimit: Int64 = 1 << 53

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decode(FolderSyncSourceID.self, forKey: .source)
        key = try container.decode(String.self, forKey: .key)
        stamp = try container.decode(FolderSyncStamp.self, forKey: .stamp)
        guard (0..<Self.timeLimit).contains(stamp.time) else {
            throw DecodingError.dataCorruptedError(
                forKey: .stamp, in: container, debugDescription: "Time out of range")
        }
        // Only a missing payload is a deletion; a null one is damage.
        payload = container.contains(.payload) ? try container.decode(Data.self, forKey: .payload) : nil
    }
}

/// The file one Mac publishes: every item it knows, deletions included.
struct FolderSyncDocument: Equatable, Sendable {
    enum Reading: Equatable, Sendable {
        case document(FolderSyncDocument)
        /// Written by a newer Tinycast; the name tells the user which Mac that is.
        case needsUpdate(deviceName: String)
        /// Not a Mac's file, or not all there yet.
        case unreadable
    }

    static let schemaVersion = 1

    let deviceID: String
    var deviceName: String
    var items: [FolderSyncItem]

    var fileName: String { Self.fileName(for: deviceID) }

    static func fileName(for deviceID: String) -> String { deviceID + ".json" }

    static func isFileName(_ name: String) -> Bool {
        name.hasSuffix(".json") && UUID(uuidString: String(name.dropLast(5))) != nil
    }

    /// Equal content is equal bytes, so an unchanged document never has to be written again.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let sorted = items.sorted { ($0.source.rawValue, $0.key) < ($1.source.rawValue, $1.key) }
        return try encoder.encode(
            File(
                schemaVersion: Self.schemaVersion, deviceID: deviceID, deviceName: deviceName,
                items: sorted))
    }

    static func read(_ data: Data, fileName: String) -> Reading {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data),
            isFileName(fileName), fileName == Self.fileName(for: header.deviceID),
            header.schemaVersion >= 1
        else { return .unreadable }
        guard header.schemaVersion <= schemaVersion else {
            return .needsUpdate(deviceName: header.deviceName)
        }
        guard let body = try? decoder.decode(Body.self, from: data) else { return .unreadable }
        return .document(
            Self(
                deviceID: header.deviceID, deviceName: header.deviceName,
                items: body.items.compactMap(\.item)))
    }

    private struct File: Encodable {
        let schemaVersion: Int
        let deviceID: String
        let deviceName: String
        let items: [FolderSyncItem]
    }

    /// What every version of the format keeps, so a newer file can still name its Mac.
    private struct Header: Decodable {
        let schemaVersion: Int
        let deviceID: String
        let deviceName: String
    }

    private struct Body: Decodable {
        let items: [Readable]
    }

    private struct Readable: Decodable {
        let item: FolderSyncItem?

        init(from decoder: any Decoder) throws { item = try? FolderSyncItem(from: decoder) }
    }
}
