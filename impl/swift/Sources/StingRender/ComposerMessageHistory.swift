import Foundation

public struct ComposerMessageHistory: Codable, Sendable {
    public struct Entry: Codable, Sendable, Hashable {
        public let text: String
        public let attachments: [String]
        public let date: Date
    }
    public private(set) var entries: [Entry] = []
    public init() {}

    /// Combine independent window snapshots without duplicating the same
    /// stored entry or collapsing intentional repeats at different times.
    public mutating func merge(_ other: Self) {
        var seen = Set<Entry>()
        entries = (entries + other.entries).sorted { $0.date > $1.date }.filter {
            seen.insert($0).inserted
        }
    }

    public mutating func record(text: String, attachments: [String]) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
        else { return }
        guard entries.first?.text != text || entries.first?.attachments != attachments else {
            return
        }
        entries.insert(Entry(text: text, attachments: attachments, date: Date()), at: 0)
    }
}
