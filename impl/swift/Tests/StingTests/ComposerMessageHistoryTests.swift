import Foundation
import Testing
import StingRender

struct ComposerMessageHistoryTests {
    @Test func mergingIndependentWindowsPreservesDatesAndIntentionalRepeats() throws {
        func history(_ rows: [(String, Double)]) throws -> ComposerMessageHistory {
            let entries = rows.map {
                ["text": $0.0, "date": $0.1, "attachments": [String]()] as [String: Any]
            }
            return try JSONDecoder().decode(
                ComposerMessageHistory.self,
                from: JSONSerialization.data(withJSONObject: ["entries": entries]))
        }
        let remote = try history([("second", 2), ("first", 1)])
        var local = try history([("third", 3), ("first", 1)])
        local.merge(remote)
        local.merge(remote)
        #expect(local.entries.map(\.text) == ["third", "second", "first"])
        var repeated = try history([("first", 4)])
        repeated.merge(local)
        #expect(repeated.entries.map(\.text) == ["first", "third", "second", "first"])
        #expect(repeated.entries.map { $0.date.timeIntervalSinceReferenceDate } == [4, 3, 2, 1])
    }

    @Test func historyPreservesMessagesAndAttachmentsAcrossReloads() throws {
        var history = ComposerMessageHistory()
        history.record(text: "first", attachments: ["resource-1"])
        history.record(text: "second\nmessage", attachments: [])
        let loaded = try JSONDecoder().decode(
            ComposerMessageHistory.self, from: JSONEncoder().encode(history))
        #expect(loaded.entries.map(\.text) == ["second\nmessage", "first"])
        #expect(loaded.entries[1].attachments == ["resource-1"])
    }

    @Test func historySkipsEmptyAndConsecutiveDuplicateDrafts() {
        var history = ComposerMessageHistory()
        history.record(text: " \n", attachments: [])
        #expect(history.entries.isEmpty)
        history.record(text: "hello", attachments: [])
        history.record(text: "hello", attachments: [])
        #expect(history.entries.count == 1)
        history.record(text: "hello", attachments: ["resource-1"])
        #expect(history.entries.count == 2)
        history.record(text: "", attachments: ["resource-2"])
        #expect(history.entries.count == 3)
    }
}
