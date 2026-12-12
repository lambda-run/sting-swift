import StingRender
import Foundation
@testable import OneShotUI

/// Exact layoutEvents() floating-day fixture; today is injected rather than
/// sampled during drawing. The source Mulberry32 generator consumes every key.
public enum UILibrarySchedulerFixture {
    public static let today = UICalendarDate(year: 2026, month: 11, day: 12)!
    public static let caption =
        "Day, week, month and year views. Drag on empty time to create, drag events to move or resize (15-minute snap), drag chips between days in month view, click any date to zoom in. Phones get a 3-day view and a swipeable week; press and hold to create or move."
    public static let people = ["Alex Lee", "Bea Kim", "Chris Moe", "Dana Ng", "Eli Park"]
    private struct Random {
        var state: UInt32 = 7
        mutating func next() -> Double {
            state &+= 0x6d2b79f5
            var t = (state ^ (state >> 15)) &* (1 | state)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
    }
    public static func events(today: UICalendarDate) -> [UICalendarScheduler.Event] {
        let monday = today.addingDays(-today.weekdayMonday) ?? .minimum
        let initial: [(Int, Double, Double, String, Ink, [Int])] = [
            (0, 9, 1, "Standup", .accent, [0, 1, 2, 3]),
            (0, 13, 1.5, "Design review", .syntaxNumber, [1, 2]),
            (1, 10, 2, "Customer interviews", .success, [0, 4, 3]),
            (2, 9.5, 0.75, "1:1 with Bea", .muted, [1]),
            (2, 14, 1, "Sprint planning", .accent, [0, 1, 2, 3, 4]),
            (3, 11, 1.25, "Pricing workshop", .syntaxNumber, [2, 4]),
            (4, 15, 1, "Demo day", .success, [0, 3, 4, 1]), (5, 10, 1.5, "Hike", .success, [0, 2]),
        ]
        var
            result = initial.enumerated().compactMap { index, row -> UICalendarScheduler.Event? in
                guard let date = monday.addingDays(row.0) else { return nil }
                return .init(
                    id: "e\(index)", date: date, start: row.1, duration: row.2, title: row.3,
                    color: row.4, attendees: row.5.map { people[$0] })
            }, random = Random(), sequence = 8
        let templates: [(String, Ink, Double, Double)] = [
            ("Standup", .accent, 9, 0.5), ("Design review", .syntaxNumber, 13, 1.5),
            ("Customer call", .success, 11, 1), ("1:1", .muted, 15, 0.5),
            ("Planning", .accent, 14, 1), ("Investor update", .success, 16, 1),
            ("Workshop", .syntaxNumber, 10, 2),
        ]
        for week in -45...8 where week != 0 {
            let count = 2 + Int(floor(random.next() * 4))
            for _ in 0..<count {
                let template = templates[Int(floor(random.next() * Double(templates.count)))],
                    day = Int(floor(random.next() * 5))
                var selected: [String] = []
                for person in people { if random.next() < 0.4 { selected.append(person) } }
                if let date = monday.addingDays(week * 7 + day) {
                    result.append(
                        .init(
                            id: "e\(sequence)", date: date, start: template.2, duration: template.3,
                            title: template.0, color: template.1,
                            attendees: Array(selected.prefix(4))))
                }
                sequence += 1
            }
        }
        return result
    }
}

public struct UILibrarySchedulerState: Sendable {
    public static let id = "layout.scheduler"
    public private(set) var model: UICalendarScheduler, height = 0.0,
        descriptionLines: [String] = [], metricRevision = 0
    private var measuredWidth = -1.0, contentY = 76.0, lastBody = Rect(0, 0, 0, 0),
        viewport = Rect(0, 0, 0, 0)
    public init(
        today: UICalendarDate = UILibrarySchedulerFixture.today,
        events: [UICalendarScheduler.Event]? = nil
    ) {
        model = UICalendarScheduler(
            events: events, defaultEvents: UILibrarySchedulerFixture.events(today: today),
            today: today)
    }
    public var editor: UICalendarScheduler.Editor? { model.editor }
    public var editorID: String? { model.editor.map { Self.id + ".editor." + $0.id } }
    public var lastTime: Double { model.lastTime }
    public func id(for control: UICalendarScheduler.Control) -> String {
        model.id(for: control, id: Self.id)
    }
    public var editorFieldRect: Rect? { model.editorFieldRect }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        let candidates = hits.filter {
            $0.accessibility.hidden != true && $0.value != Self.id + ".views"
        }
        return UICompositeNavigation.collapsing(
            candidates, stops: [Self.id + ".views": id(for: .view(model.view))])
    }
    public mutating func takeEffects() -> [UICalendarScheduler.Effect] { model.takeEffects() }
    public mutating func measure(width: Double, viewportWidth: Double, coarse: Bool = false)
        -> Double
    {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, viewportWidth >= 0 else {
            return 0
        }
        if measuredWidth != width {
            measuredWidth = width
            descriptionLines = TextTypography.chunks(
                UILibrarySchedulerFixture.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        height =
            contentY
            + model.measure(
                width: width, viewportWidth: viewportWidth,
                viewportHeight: viewport.height > 0 ? max(0, viewport.y + viewport.height) : 800,
                coarse: coarse) + 20
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard
            [
                body.x, body.y, body.width, body.height, body.x + body.width, body.y + body.height,
                viewport.x, viewport.y, viewport.width, viewport.height,
                viewport.x + viewport.width, viewport.y + viewport.height, now,
            ].allSatisfy(\.isFinite), body.width >= 0, body.height >= 0, viewport.width >= 0,
            viewport.height >= 0, now >= model.lastTime
        else { return }
        self.viewport = viewport
        lastBody = body
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        model.prepare(
            id: Self.id,
            in: Rect(body.x, body.y + contentY, body.width, max(0, body.height - contentY - 20)),
            viewport: viewport, at: now, available: available, reducedMotion: reducedMotion,
            coarse: coarse)
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, body.height - contentY - 20))
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout DisplayList
    ) {
        guard body == lastBody else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Calendar scheduler", .text, style: TextStyle(bold: true))], 14,
                false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            focused: focused, hovered: hovered,
            nativeEditor: editorID.map { nativeInputs.contains($0) } ?? false, into: &list)
    }
    public func drawOverlays(viewport: Rect, into list: inout DisplayList) {
        model.drawOverlays(viewport: viewport, into: &list)
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard let control = model.control(for: value, id: Self.id) else { return false }
        return model.activate(control, at: now)
    }
    @discardableResult public mutating func key(
        _ key: UICalendarScheduler.Key, from value: String?, shift: Bool = false,
        modifiers: UICompositeModifiers = [], isEditing: Bool = false, isComposing: Bool = false,
        at now: Double
    ) -> Bool {
        let control =
            value == Self.id + ".views"
            ? UICalendarScheduler.Control.view(model.view)
            : value.flatMap { model.control(for: $0, id: Self.id) }
        return model.key(
            key, focused: control, shift: shift, modifiers: modifiers, isEditing: isEditing,
            isComposing: isComposing, at: now)
    }
    @discardableResult public mutating func pointerDown(
        _ value: String, x: Double, y: Double, in body: Rect, at now: Double, touch: Bool = false
    ) -> Bool {
        guard body == lastBody, viewport.contains(x, y) else { return false }
        let target: UICalendarScheduler.Target
        if value.hasPrefix(Self.id + ".grid."),
            let date = UICalendarDate(iso8601: String(value.dropFirst((Self.id + ".grid.").count)))
        {
            target = .grid(date)
        } else if value.hasPrefix(Self.id + ".resize.") {
            target = .resize(String(value.dropFirst((Self.id + ".resize.").count)))
        } else if case .event(let id) = model.control(for: value, id: Self.id) {
            target = model.view == .month ? .chip(id) : .event(id)
        } else {
            return false
        }
        return model.pointerDown(target, x: x, y: y, pointer: touch ? .touch : .mouse, at: now)
    }
    @discardableResult public mutating func pointerMove(
        x: Double, y: Double, in body: Rect, at now: Double
    ) -> Bool {
        guard body == lastBody else { return false }
        return model.pointerMove(x: x, y: y, at: now)
    }
    public mutating func pointerUp(
        x: Double, y: Double, in body: Rect, at now: Double, cancelled: Bool = false
    ) {
        guard body == lastBody else { return }
        model.pointerUp(x: x, y: y, at: now, cancelled: cancelled)
    }
    public mutating func cancelPointer(at now: Double) { model.cancelPointer(at: now) }
    public mutating func scrollResult(
        by delta: Double, horizontal: Double = 0, x: Double, y: Double, at now: Double
    ) -> UICalendarScheduler.ScrollResult {
        guard viewport.contains(x, y), model.layout?.card.contains(x, y) == true else {
            return .init(
                consumedVertical: 0, consumedHorizontal: 0,
                remainderVertical: delta.isFinite ? delta : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        }
        return model.scrollResult(by: delta, horizontal: horizontal, at: now)
    }
    public mutating func finishHorizontalSwipe(at now: Double) {
        model.finishHorizontalSwipe(at: now)
    }
    public mutating func update(_ events: [UICalendarScheduler.Event], at now: Double) {
        model.synchronize(events: events, at: now)
    }
    public mutating func setNow(_ date: Date, timeZone: TimeZone, at now: Double) {
        model.setNow(date, timeZone: timeZone, at: now)
    }
    public mutating func setToday(_ date: UICalendarDate, at now: Double) {
        model.setToday(date, at: now)
    }
    @discardableResult public mutating func begin(eventID: String, at now: Double) -> Bool {
        model.begin(eventID: eventID, at: now)
    }
    @discardableResult public mutating func editTitle(_ value: String, at now: Double) -> Bool {
        model.editTitle(value, at: now)
    }
    public mutating func commit(at now: Double) { model.commit(at: now) }
    public mutating func cancel(at now: Double) { model.cancel(at: now) }
    public mutating func delete(at now: Double) { model.delete(at: now) }
}
