import Foundation
import OneShotUI
import StingProtocol

/// Compact rows above the editor. All actions use the same queue IDs as the runtime.
public enum ComposerQueue {
    public static func pending(_ entries: [QueuedMessage]) -> [QueuedMessage] {
        entries.filter { $0.status.isPending }
    }
    public static let rowHeight = 34.0
    public static func height(count: Int) -> Double { count > 0 ? 28 + Double(min(3, count)) * rowHeight + 8 : 0 }
    public static func draw(
        _ entries: [QueuedMessage], in frame: Rect, progress: [String: Double] = [:],
        into list: inout DisplayList
    ) {
        guard !entries.isEmpty else { return }
        list.text("Queue · \(entries.count)", frame.x, frame.y + 4, frame.width - 140,
            size: 11, ink: .muted)
        let all = Rect(frame.x + max(0, frame.width - 120), frame.y, min(80, frame.width), 24)
        list.commands.append(.centerText(all, "View all", 11, .accent, false))
        list.hits.append(.init(all, .queueList, accessibility: .init(label: "View message queue")))
        list.commands.append(.clip(frame))
        for (index, entry) in entries.prefix(3).enumerated() {
            let t = min(1, max(0, progress[entry.id] ?? 1))
            let row = Rect(frame.x, frame.y + 28 + Double(index) * rowHeight + 7 * (1 - t),
                frame.width, rowHeight - 4)
            var fill = Ink.raised; fill.a *= t
            list.commands.append(.rounded(row, 7, fill))
            let actionWidth = min(150.0, frame.width * 0.43)
            var textInk = Ink.text; textInk.a *= t
            var statusInk = entry.status == .failed ? Ink.text : Ink.accent; statusInk.a *= t
            list.text(entry.text.replacingOccurrences(of: "\n", with: " "), row.x + 9, row.y + 8,
                max(0, row.width - actionWidth - 26), size: 11, ink: textInk)
            list.text(entry.label + " ›", row.x + row.width - actionWidth, row.y + 8,
                actionWidth - 8, size: 10, ink: statusInk)
            list.hits.append(.init(row, .queueMessage, entry.id,
                accessibility: .init(label: entry.text + ", " + entry.label)))
        }
        list.commands.append(.unclip)
    }
}
