import OneShotUI
import Foundation

/// Geometry is relative to the plot, so resizing never leaves marks behind
/// their pane. Identity follows a named series and X occurrence, not its value.
public struct ChartMark: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case line, dot, square, bar }
    public var id: String
    public var kind: Kind
    public var x, y, x2, y2: Double
    public var ink: Ink
    public var thickness: Double
    public init(
        _ id: String, _ kind: Kind, x: Double, y: Double, x2: Double = 0, y2: Double = 0, ink: Ink,
        thickness: Double = 2
    ) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
        self.x2 = x2
        self.y2 = y2
        self.ink = ink
        self.thickness = thickness
    }
    public func command(in rect: Rect) -> DrawCommand {
        let px = rect.x + x * rect.width, py = rect.y + y * rect.height
        switch kind {
        case .line:
            return .line(
                px, py, rect.x + x2 * rect.width, rect.y + y2 * rect.height, thickness, ink)
        case .dot: return .ellipse(Rect(px - 2.5, py - 2.5, 5, 5), ink)
        case .square: return .fill(Rect(px - 2.5, py - 2.5, 5, 5), ink)
        case .bar:
            let width = max(0, x2 * rect.width), baseline = rect.y + y2 * rect.height,
                height = abs(baseline - py)
            if height < 0.01 { return .line(px, baseline, px + width, baseline, 2, ink) }
            return .rounded(Rect(px, min(py, baseline), width, height), min(2, width / 4), ink)
        }
    }
    fileprivate func blending(from old: ChartMark, at progress: Double) -> ChartMark {
        guard old.kind == kind else { return self }
        var next = self
        next.x = old.x + (x - old.x) * progress
        next.y = old.y + (y - old.y) * progress
        next.x2 = old.x2 + (x2 - old.x2) * progress
        next.y2 = old.y2 + (y2 - old.y2) * progress
        next.ink.a = old.ink.a + (ink.a - old.ink.a) * progress
        return next
    }
    fileprivate func matches(_ other: ChartMark) -> Bool {
        id == other.id && kind == other.kind && ink == other.ink && thickness == other.thickness
            && abs(x - other.x) < 1e-9 && abs(y - other.y) < 1e-9 && abs(x2 - other.x2) < 1e-9
            && abs(y2 - other.y2) < 1e-9
    }
}

/// Consumed before other painters insert commands. Controls and accessibility
/// always describe the authored target data, independent of presentation.
public struct ChartRegion: Codable, Sendable {
    public var id: String
    public var plot: Rect
    public var lower, upper: Int
    public var marks: [ChartMark]
    public init(id: String, plot: Rect, lower: Int, upper: Int, marks: [ChartMark]) {
        self.id = id
        self.plot = plot
        self.lower = lower
        self.upper = upper
        self.marks = marks
    }
}

/// One scalar spring drives each chart. Retargeting samples the displayed
/// geometry first, preserving position even through repeated interruptions.
/// No per-point springs or idle timer are needed for dense datasets.
public struct UIChartMotion: Sendable {
    private struct Entry: Sendable {
        var target: [ChartMark]
        var from: [String: ChartMark] = [:]
        var exits: [ChartMark] = []
        var spring: ControlSpring
        var width, height: Double
        mutating func sample(at time: Double) -> [ChartMark] {
            spring.advance(to: time)
            guard spring.isAnimating else {
                from.removeAll()
                exits.removeAll()
                return target
            }
            let progress = min(1, max(0, spring.value))
            var marks = target.map { mark -> ChartMark in
                if let old = from[mark.id] { return mark.blending(from: old, at: progress) }
                var entering = mark
                entering.ink.a *= progress
                return entering
            }
            for old in exits {
                var exiting = old
                exiting.ink.a *= 1 - progress
                marks.append(exiting)
            }
            return marks
        }
    }
    private var entries: [String: Entry] = [:]
    public private(set) var isAnimating = false
    public var trackedCount: Int { entries.count }
    public init() {}
    public mutating func reset() {
        entries.removeAll()
        isAnimating = false
    }
    public mutating func apply(
        to frame: inout DisplayList, at time: Double, reduceMotion: Bool = false,
        active: Bool = true
    ) {
        let regions = frame.chartRegions ?? []
        frame.chartRegions = nil
        guard active, time.isFinite, !regions.isEmpty else {
            reset()
            return
        }
        var clips = [Rect(0, 0, frame.width, frame.height)], visible: [Int: Rect] = [:]
        let starts = Set(regions.map(\.lower))
        for (index, command) in frame.commands.enumerated() {
            if starts.contains(index) { visible[index] = clips.last }
            switch command {
            case .clip(let rect), .clipRounded(let rect, _):
                clips.append(rect.clipped(to: clips.last!))
            case .unclip: if clips.count > 1 { clips.removeLast() }
            default: break
            }
        }
        var next: [String: Entry] = [:], replacements: [(Int, Int, [DrawCommand])] = [],
            occurrences: [String: Int] = [:]
        isAnimating = false
        for region in regions {
            let viewport = region.plot.clipped(to: visible[region.lower] ?? Rect(0, 0, 0, 0))
            guard viewport.width > 0, viewport.height > 0, region.lower >= 0,
                region.upper <= frame.commands.count, region.lower < region.upper
            else { continue }
            let occurrence = occurrences[region.id, default: 0]
            occurrences[region.id] = occurrence + 1
            let key = region.id + "#\(occurrence)"
            var entry =
                entries[key]
                ?? Entry(
                    target: region.marks, spring: ControlSpring(1, time: time),
                    width: region.plot.width, height: region.plot.height)
            let resized = entry.width != region.plot.width || entry.height != region.plot.height
            if reduceMotion || resized {
                entry = Entry(
                    target: region.marks, spring: ControlSpring(1, time: time),
                    width: region.plot.width, height: region.plot.height)
            } else if entry.target.count != region.marks.count
                || !zip(entry.target, region.marks).allSatisfy({ $0.matches($1) })
            {
                let displayed = entry.sample(at: time), keys = Set(region.marks.map(\.id))
                entry.from = Dictionary(
                    displayed.filter { keys.contains($0.id) }.map { ($0.id, $0) },
                    uniquingKeysWith: { _, last in last })
                // Rapid disjoint updates cannot accumulate an unbounded trail.
                let limit = max(512, min(40_000, region.marks.count * 2))
                entry.exits = Array(
                    displayed.filter { !keys.contains($0.id) && $0.ink.a > 0.01 }.sorted {
                        $0.ink.a > $1.ink.a
                    }.prefix(limit))
                entry.target = region.marks
                entry.spring = ControlSpring(
                    0, time: time, style: .init(response: 0.45, damping: 0.99))
                entry.spring.retarget(1, at: time)
            }
            let marks = entry.sample(at: time)
            if entry.spring.isAnimating {
                isAnimating = true
                replacements.append(
                    (region.lower, region.upper, marks.map { $0.command(in: region.plot) }))
            }
            next[key] = entry
        }
        entries = next
        for (lower, upper, commands) in replacements.sorted(by: { $0.0 > $1.0 }) {
            frame.commands.replaceSubrange(lower..<upper, with: commands)
        }
    }
}
