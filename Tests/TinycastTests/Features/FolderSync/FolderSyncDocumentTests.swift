import Foundation
import Testing

@testable import Tinycast

extension FolderSyncSuite {
    @Suite("Document")
    struct FolderSyncDocumentTests {
        private static let deviceID = "6F1C0D5E-3B0A-4C57-9C39-0D6B5B1E7A11"
        private static let otherID = "A20D0D5E-3B0A-4C57-9C39-0D6B5B1E7A22"
        private static let fileName = deviceID + ".json"
        private static let good = """
            {"source":"quicklinks","key":"good","stamp":\(stamp),"payload":"e30="}
            """
        private static let stamp = #"{"kind":"edit","time":5,"deviceID":"A"}"#

        private let document = FolderSyncDocument(
            deviceID: deviceID, deviceName: "MacBook Pro",
            items: [
                FolderSyncItem(
                    source: .quicklinks, key: "b",
                    stamp: FolderSyncStamp(kind: .edit, time: 1_798_132_900_456, deviceID: otherID)),
                FolderSyncItem(
                    source: .aliases, key: "c",
                    stamp: FolderSyncStamp(kind: .baseline, time: 7, deviceID: deviceID),
                    payload: Data(#"{ "b": 1, "a": "/?" }"#.utf8)),
                FolderSyncItem(
                    source: .quicklinks, key: "a",
                    stamp: FolderSyncStamp(kind: .edit, time: 1_798_132_800_123, deviceID: deviceID),
                    payload: Data("{}".utf8))
            ])

        @Test func theFileHoldsTheDocumentedFormatSortedBySourceAndKey() throws {
            let expected = """
                {"deviceID":"\(Self.deviceID)","deviceName":"MacBook Pro","items":[\
                {"key":"c","payload":"eyAiYiI6IDEsICJhIjogIi8/IiB9","source":"aliases",\
                "stamp":{"deviceID":"\(Self.deviceID)","kind":"baseline","time":7}},\
                {"key":"a","payload":"e30=","source":"quicklinks",\
                "stamp":{"deviceID":"\(Self.deviceID)","kind":"edit","time":1798132800123}},\
                {"key":"b","source":"quicklinks",\
                "stamp":{"deviceID":"\(Self.otherID)","kind":"edit","time":1798132900456}}\
                ],"schemaVersion":1}
                """
            #expect(String(decoding: try document.encoded(), as: UTF8.self) == expected)
        }

        @Test func theOrderOfItemsDoesNotChangeTheFile() throws {
            var reversed = document
            reversed.items.reverse()
            #expect(try reversed.encoded() == document.encoded())
        }

        @Test func aFileReadsBackAsWritten() throws {
            var expected = document
            expected.items = [document.items[1], document.items[2], document.items[0]]
            let reading = FolderSyncDocument.read(try document.encoded(), fileName: document.fileName)
            #expect(reading == .document(expected))
        }

        @Test func everySourceKeepsItsNameInTheFile() {
            #expect(
                FolderSyncSourceID.allCases.map(\.rawValue) == [
                    "quicklinks", "chatPresets", "quickActions", "favorites", "fallbacks", "settings",
                    "aliases", "hiddenItems", "hotKeys"
                ])
        }

        @Test("E22: a file still downloading is skipped", arguments: [0, 1, 40, 200])
        func aPartialFileIsUnreadable(_ length: Int) throws {
            let partial = try document.encoded().prefix(length)
            #expect(FolderSyncDocument.read(Data(partial), fileName: document.fileName) == .unreadable)
        }

        @Test(
            "E23: only the file named for its own Mac counts",
            arguments: [
                "\(deviceID) (Conflict).json", "\(deviceID)_Conflict.json", "\(otherID).json",
                "\(deviceID)", "\(deviceID).json.tmp"
            ])
        func aFileUnderAnotherNameIsUnreadable(_ fileName: String) throws {
            #expect(FolderSyncDocument.read(try document.encoded(), fileName: fileName) == .unreadable)
        }

        @Test func aDeviceIDThatIsNoUUIDIsUnreadable() {
            let data = Self.file(deviceID: "notes")
            #expect(FolderSyncDocument.read(data, fileName: "notes.json") == .unreadable)
        }

        @Test("E24: a newer format is left alone and names its Mac")
        func aNewerFormatNeedsAnUpdate() {
            let newer = Self.file(schemaVersion: 2, items: #"{"reshaped":true}"#)
            #expect(
                FolderSyncDocument.read(newer, fileName: Self.fileName)
                    == .needsUpdate(deviceName: "MacBook Pro"))
            #expect(FolderSyncDocument.read(newer, fileName: "\(Self.otherID).json") == .unreadable)
        }

        @Test func aFileWithoutAListOfItemsIsUnreadable() {
            let data = Self.file(items: #"{"reshaped":true}"#)
            #expect(FolderSyncDocument.read(data, fileName: Self.fileName) == .unreadable)
        }

        @Test func aFormatThatNeverExistedIsUnreadable() {
            let data = Self.file(schemaVersion: 0)
            #expect(FolderSyncDocument.read(data, fileName: Self.fileName) == .unreadable)
        }

        @Test(
            "E45: a bad item costs only itself",
            arguments: [
                #"{"source":"quicklinks","key":"x","stamp":\#(stamp),"payload":"%%%"}"#,
                #"{"source":"later","key":"x","stamp":\#(stamp),"payload":"e30="}"#,
                #"{"source":"quicklinks","key":"x","stamp":\#(stamp),"payload":null}"#,
                #"{"source":"quicklinks","key":"x","payload":"e30="}"#,
                #"{"source":"quicklinks","stamp":\#(stamp),"payload":"e30="}"#,
                #"{"source":"quicklinks","key":"x","stamp":{"kind":"later","time":5,"deviceID":"A"}}"#,
                #"{"source":"quicklinks","key":"x","stamp":{"kind":"edit","time":-1,"deviceID":"A"}}"#,
                #"{"source":"quicklinks","key":"x","stamp":{"kind":"edit","time":9007199254740992,"deviceID":"A"}}"#,
                "null", "7", "[]"
            ])
        func aBadItemCostsOnlyItself(_ bad: String) throws {
            let data = Self.file(items: "[\(bad),\(Self.good)]")
            let reading = FolderSyncDocument.read(data, fileName: Self.fileName)
            guard case .document(let document) = reading else {
                Issue.record("\(reading)")
                return
            }
            #expect(document.items.map(\.key) == ["good"])
        }

        @Test(arguments: [0, 9_007_199_254_740_991])
        func aTimeAtTheEdgeOfTheRangeIsRead(_ time: Int64) {
            let stamp = FolderSyncStamp(kind: .edit, time: time, deviceID: "A")
            let data = Self.file(
                items: """
                    [{"source":"quicklinks","key":"x",\
                    "stamp":{"kind":"edit","time":\(time),"deviceID":"A"}}]
                    """)
            let item = FolderSyncItem(source: .quicklinks, key: "x", stamp: stamp)
            let expected = FolderSyncDocument(
                deviceID: Self.deviceID, deviceName: "MacBook Pro", items: [item])
            #expect(FolderSyncDocument.read(data, fileName: Self.fileName) == .document(expected))
        }

        private static func file(
            schemaVersion: Int = 1, deviceID: String = deviceID, items: String = "[]"
        ) -> Data {
            Data(
                """
                {"schemaVersion":\(schemaVersion),"deviceID":"\(deviceID)",\
                "deviceName":"MacBook Pro","items":\(items)}
                """.utf8)
        }
    }
}
