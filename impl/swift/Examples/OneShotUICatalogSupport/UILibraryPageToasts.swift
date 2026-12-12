import StingRender
import Foundation
import OneShotUI

/// Source page-local useToast queue: bottom-end, 4.2s, newest five of at most50,
/// region hover/focus/hidden pause, finite entrance/exit, and explicit close.
/// This is host presentation state; it never creates its own scheduler.
public struct UILibraryPageToastsState: Sendable {
    public struct Action: Sendable, Equatable {
        public let id, label: String
        public init(_ id: String, label: String) {
            self.id = id
            self.label = label
        }
    }
    public let idPrefix: String
    public init(idPrefix: String = "pages.toast") {
        self.idPrefix = idPrefix.isEmpty ? "pages.toast" : idPrefix
    }
    public var count: Int { items.count }
    public var shownIDs: [Int] { visibleItems.map(\.id) }
    public private(set) var metricRevision = 0
    public var lastTime: Double { now }
    private struct Toast: Sendable {
        let id: Int, title, description: String, tone: UIControls.Tone, began: Double,
            action: Action?
        var remaining = 4.2, updatedAt: Double, exitAt: Double?
        var titleLines: [String] = [], descriptionLines: [String] = [], height = 56.0
    }
    private var actions: [String] = []
    private var items: [Toast] = [], serial = 0, now = 0.0, available = false,
        reducedMotion = false, paused = false
    private var viewport = Rect(0, 0, 0, 0), width = -1.0
    private var visibleItems: ArraySlice<Toast> { items.suffix(5) }
    public var isAnimating: Bool {
        available
            && visibleItems.contains {
                $0.exitAt.map { now < $0 + (reducedMotion ? 0.1 : 0.2) }
                    ?? (now < $0.began + (reducedMotion ? 0.15 : 0.45))
            }
    }
    public var nextDeadline: Double? {
        guard available else { return nil }
        return visibleItems.compactMap { item -> Double? in
            if let exit = item.exitAt { return exit + (reducedMotion ? 0.1 : 0.2) }
            return paused ? nil : item.updatedAt + item.remaining
        }.filter { $0 > now }.min()
    }
    public mutating func clear() {
        items = []
        actions = []
    }
    public mutating func takeActions() -> [String] {
        let result = actions
        actions.removeAll(keepingCapacity: true)
        return result
    }
    public mutating func enqueue(
        title: String, description: String, tone: UIControls.Tone = .success, action: Action? = nil,
        at time: Double
    ) {
        guard time.isFinite, time >= now else { return }
        advance(
            at: time, available: available, reducedMotion: reducedMotion, viewport: viewport,
            paused: paused)
        serial += 1
        var item = Toast(
            id: serial, title: title, description: description,
            tone: tone == .neutral ? .success : tone, began: time, action: action, updatedAt: time,
            exitAt: nil)
        measure(&item)
        metricRevision += 1
        items.append(item)
        if items.count > 50 { items.removeFirst(items.count - 50) }
    }
    public mutating func advance(
        at time: Double, available: Bool, reducedMotion: Bool, viewport: Rect, paused: Bool
    ) {
        guard time.isFinite, time >= now,
            [viewport.x, viewport.y, viewport.width, viewport.height].allSatisfy(\.isFinite),
            viewport.width >= 0, viewport.height >= 0
        else { return }
        let shown = Set(visibleItems.map(\.id))
        for i in items.indices {
            if self.available, !self.paused, shown.contains(items[i].id), items[i].exitAt == nil {
                let deadline = items[i].updatedAt + items[i].remaining
                if time >= deadline {
                    items[i].remaining = 0
                    items[i].exitAt = deadline
                } else {
                    items[i].remaining = max(
                        0, items[i].remaining - max(0, time - items[i].updatedAt))
                }
            }
            items[i].updatedAt = time
        }
        items.removeAll { $0.exitAt.map { time >= $0 + (reducedMotion ? 0.1 : 0.2) } ?? false }
        now = time
        self.available = available
        self.reducedMotion = reducedMotion
        self.paused = paused
        self.viewport = viewport
        let next =
            viewport.width < 640
            ? max(0, viewport.width - 24) : min(340, max(0, viewport.width - 32))
        if width != next {
            width = next
            if !items.isEmpty { metricRevision += 1 }
            for i in items.indices {
                var item = items[i]
                measure(&item)
                items[i] = item
            }
        }
    }
    public mutating func pause(_ paused: Bool, at time: Double) {
        advance(
            at: time, available: available, reducedMotion: reducedMotion, viewport: viewport,
            paused: paused)
    }
    private func measure(_ item: inout Toast) {
        let textWidth = max(1, width - 96)
        item.titleLines = TextTypography.chunks(
            runs: [StyledTextRun(item.title, .text, style: TextStyle(bold: true))],
            width: textWidth, size: 13, mono: false
        ).map(\.text)
        item.descriptionLines =
            item.description.isEmpty
            ? []
            : TextTypography.chunks(item.description, width: textWidth, size: 12, mono: false).map(
                \.text)
        item.height =
            max(
                56,
                24 + Double(item.titleLines.count) * 19.5 + Double(item.descriptionLines.count) * 18
            ) + (item.action == nil ? 0 : 36)
    }
    private func rects() -> [(Toast, Rect)] {
        guard available, width > 0 else { return [] }
        let margin = viewport.width < 640 ? 12.0 : 16.0
        var y = viewport.y + viewport.height - 16, result: [(Toast, Rect)] = []
        for item in visibleItems.reversed() {
            y -= item.height
            result.append(
                (item, .init(viewport.x + viewport.width - margin - width, y, width, item.height)))
            y -= 8
        }
        return Array(result.reversed())
    }
    private func presentation(_ item: Toast) -> (
        opacity: Double, scale: Double, dx: Double, dy: Double
    ) {
        let p = min(1, max(0, (now - item.began) / (reducedMotion ? 0.15 : 0.45))),
            enter = reducedMotion ? p : Self.sample(Self.spring, p),
            exit =
                item.exitAt.map {
                    Self.sample(
                        Self.exitEase, min(1, max(0, (now - $0) / (reducedMotion ? 0.1 : 0.2))))
                } ?? 0
        return (
            min(1, max(0, enter)) * (1 - exit), reducedMotion ? 1 : 0.95 + 0.05 * enter,
            reducedMotion ? 0 : 60 * exit, reducedMotion ? 0 : 20 * (1 - enter)
        )
    }
    public var bounds: [Rect] {
        rects().map { item, rect in
            let p = presentation(item)
            return Rect(
                rect.x + rect.width * (1 - p.scale) / 2 + p.dx,
                rect.y + rect.height * (1 - p.scale) / 2 + p.dy, rect.width * p.scale,
                rect.height * p.scale
            ).clipped(to: viewport)
        }
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        let actionPrefix = idPrefix + ".action."
        if value.hasPrefix(actionPrefix), let id = Int(value.dropFirst(actionPrefix.count)),
            time.isFinite, time >= now
        {
            advance(
                at: time, available: available, reducedMotion: reducedMotion, viewport: viewport,
                paused: paused)
            guard let index = items.firstIndex(where: { $0.id == id && $0.exitAt == nil }),
                let action = items[index].action
            else { return false }
            actions.append(action.id)
            items[index].exitAt = time
            paused = false
            return true
        }
        let prefix = idPrefix + ".close."
        guard value.hasPrefix(prefix), let id = Int(value.dropFirst(prefix.count)),
            items.contains(where: { $0.id == id && $0.exitAt == nil }), time.isFinite, time >= now
        else { return false }
        advance(
            at: time, available: available, reducedMotion: reducedMotion, viewport: viewport,
            paused: paused)
        guard let index = items.firstIndex(where: { $0.id == id && $0.exitAt == nil }) else {
            return true
        }
        items[index].exitAt = time
        paused = false
        return true
    }
    public func draw<L: ControlDrawing>(
        focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard available else { return }
        list.commands.append(.clip(viewport))
        defer { list.commands.append(.unclip) }
        let shown = rects()
        if items.count > 5, let top = shown.first?.1 {
            UIControls.badge(
                "+\(items.count-5) more",
                in: .init(top.x + max(0, top.width - 88), top.y - 28, min(88, top.width), 20),
                into: &list)
        }
        for (item, rect) in shown {
            let p = presentation(item)
            var part = DrawingList<L.Action>(width: viewport.width, height: viewport.height)
            part.commands.append(.backdrop(rect, 14, 1))
            part.commands.append(.rounded(rect, 14, .panel))
            part.commands.append(.roundedStroke(rect.inset(0.5), 14, 1, .line))
            let cy = rect.y + (rect.height - (item.action == nil ? 0 : 36)) / 2, tone = item.tone
            part.commands.append(
                .ellipse(.init(rect.x + 12, cy - 10, 20, 20), tone.ink.opacity(0.12)))
            part.commands.append(.icon(.init(rect.x + 16.5, cy - 5.5, 11, 11), tone.icon, tone.ink))
            var y = rect.y + 12
            for line in item.titleLines {
                part.commands.append(
                    .styledText(
                        .init(rect.x + 44, y, max(0, rect.width - 96), 19.5),
                        [StyledTextRun(line, .text, style: TextStyle(bold: true))], 13, false))
                y += 19.5
            }
            for line in item.descriptionLines {
                part.text(line, rect.x + 44, y, max(0, rect.width - 96), size: 12, ink: .muted)
                y += 18
            }
            if let action = item.action {
                let actionID = idPrefix + ".action.\(item.id)"
                UIControls.button(
                    action.label,
                    in: .init(
                        rect.x + 44, rect.y + rect.height - 36, min(100, max(0, rect.width - 60)),
                        28), variant: .ghost,
                    state: focused == actionID
                        ? .focused : (hovered == actionID ? .hovered : .normal), action: .choose,
                    value: actionID, into: &part)
            }
            let close = idPrefix + ".close.\(item.id)"
            var group = ControlRegion<L.Action>(
                rect, .choose, idPrefix + ".\(item.id)",
                accessibility: .init(
                    label: item.title
                        + (item.description.isEmpty ? "" : ". " + item.description),
                    role: .group))
            group.accessibility.only = true
            part.hits.append(group)
            UIControls.button(
                "", in: .init(rect.x + rect.width - 40, cy - 16, 32, 32), variant: .ghost,
                state: focused == close ? .focused : (hovered == close ? .hovered : .normal),
                icon: .close, action: .choose, value: close,
                accessibilityLabel: "Dismiss notification", into: &part)
            UIFeedbackDrawing.append(
                part, dx: p.dx, dy: p.dy, scale: p.scale,
                anchor: .init(rect.x + rect.width / 2, rect.y + rect.height / 2),
                opacity: p.opacity, interactive: item.exitAt == nil, clip: viewport, into: &list)
        }
    }
    private static let exitEase: [Double] = (0...32).map { i in
        let x = Double(i) / 32
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 {
            let t = (lo + hi) / 2, v = 1 - t
            if 1.2 * v * v * t + 3 * v * t * t + t * t * t < x { lo = t } else { hi = t }
        }
        let t = (lo + hi) / 2
        return i == 0 ? 0 : (i == 32 ? 1 : 3 * t * t - 2 * t * t * t)
    }
    private static let spring: [Double] = {
        let z = 0.75
        var lo = 0.5, hi = 200.0
        for _ in 0..<40 {
            let m = (lo + hi) / 2
            if exp(-z * m) / sqrt(1 - z * z) > 0.001 { lo = m } else { hi = m }
        }
        let w = hi, wd = w * sqrt(1 - z * z)
        return (0...32).map { i in
            i == 32
                ? 1
                : ((1 - exp(-z * w * Double(i) / 32)
                    * (cos(wd * Double(i) / 32) + (z * w / wd) * sin(wd * Double(i) / 32))) * 1000)
                    .rounded() / 1000
        }
    }()
    private static func sample(_ values: [Double], _ p: Double) -> Double {
        let x = min(1, max(0, p)) * 32, i = min(31, Int(x))
        return values[i] + (values[i + 1] - values[i]) * (x - Double(i))
    }
}
