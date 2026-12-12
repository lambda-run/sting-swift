import StingRender
import Foundation
import CoreText
import OneShotUI

/// Exact TypedDatesDemo: source-controlled 8 Nov 2026, 21:05, Monday calendar,
/// 24/12-hour switch. Calendar selection and valid typed values share ownership.
public struct UILibraryTypedDatesState: Sendable {
    public enum Owner: String, Sendable { case date, time }
    public private(set) var date: UITypedDateField, time: UITypedTimeField, calendar: UIDateCalendar
    public private(set) var hourCycle = 24, lastTime = 0.0, height = 360.0
    public private(set) var descriptionLines: [String] = []
    private var calendarEffects: [UIDateCalendar.Effect] = []
    private var width = -1.0, viewportWidth = -1.0, coarse = false, geometry: Geometry?
    private var pill = ControlSpring(0, style: .init(response: 0.45, damping: 0.8)),
        pillAt: Double?, visible = false, reducedMotion = false
    public struct Geometry: Sendable {
        public let clock, dateLabel, dateField, timeLabel, timeField, value, week, clockValue,
            calendar: Rect
        public let height: Double
    }
    public init(today: UICalendarDate) {
        let initial = UICalendarDate(year: 2026, month: 11, day: 8)!
        date = .init(value: initial, seed: today)
        time = .init(value: "21:05", seed: today)
        calendar = .init(selected: initial, month: initial, today: today)
    }
    private static let clockWidth: Double = {
        let line = CTLineCreateWithAttributedString(
            TextTypography.attributed([StyledTextRun("24-hour", .text)], size: 12))
        return 8 + 2 * (ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + 24)
    }()
    public var clockNavigationStop: String { "dates.typed.clock." + String(hourCycle) }
    /// Source useRadioGroup: both axes wrap, Home/End select endpoints.
    /// Return the requested native button focus ID; Tab remains unhandled.
    public mutating func clockKey(
        _ key: UICompositeKey, at now: Double, modifiers: UICompositeModifiers = []
    ) -> String? {
        guard accepts(now), !modifiers.reservesNavigation else { return nil }
        switch key {
        case .left, .right, .up, .down: setClock(hourCycle == 12 ? 24 : 12, at: now)
        case .home: setClock(24, at: now)
        case .end: setClock(12, at: now)
        case .enter, .space: setClock(hourCycle, at: now)
        default: return nil
        }
        return clockNavigationStop
    }
    public var isAnimating: Bool {
        date.segments.isAnimating || time.segments.isAnimating || calendar.isAnimating
            || pillAt != nil
    }
    public var nextDeadline: Double? { calendar.nextDeadline }
    public var serializedValue: String {
        (date.value?.id ?? "\"\"") + " " + (time.value.isEmpty ? "\"\"" : time.value)
    }
    public func model(_ owner: Owner) -> UIDateSegments {
        owner == .date ? date.segments : time.segments
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public mutating func edit(
        _ owner: Owner, at now: Double, _ action: (inout UIDateSegments) -> UIDateSegments.Event
    ) -> [UIDateSegments.Effect] {
        guard accepts(now) else { return [] }
        lastTime = now
        var native: [UIDateSegments.Effect] = []
        if owner == .date {
            for effect in date.edit(at: now, action) {
                switch effect {
                case .segment(let e): native.append(e)
                case .change(let selected):
                    calendar.synchronize(selected: selected, at: now)
                    if let selected { calendar.show(month: selected.startOfMonth, at: now) }
                }
            }
        } else {
            for effect in time.edit(at: now, action) {
                if case .segment(let e) = effect { native.append(e) }
            }
        }
        return native
    }
    public mutating func setClock(_ cycle: Int, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        let next = cycle == 12 ? 12 : 24
        guard next != hourCycle else { return }
        hourCycle = next
        time.setClock(hourCycle: next, at: now)
        pill.retarget(next == 12 ? 1 : 0, at: now, reducedMotion: reducedMotion || !visible)
        pillAt = visible && !reducedMotion ? now : nil
    }
    @discardableResult public mutating func activate(
        _ value: String, at now: Double, shift: Bool = false
    ) -> Bool {
        guard accepts(now) else { return false }
        if value == "dates.typed.clock.24" || value == "dates.typed.clock.12" {
            setClock(value.hasSuffix(".12") ? 12 : 24, at: now)
            return true
        }
        guard let control = calendar.control(for: value, id: "dates.typed.calendar") else {
            return false
        }
        lastTime = now
        let result = calendar.activate(control, shift: shift, at: now)
        consumeCalendar(at: now)
        return result
    }
    @discardableResult public mutating func calendarKey(
        _ key: UIDateCalendar.Key, from: UIDateCalendar.Control? = nil, shift: Bool = false,
        at now: Double
    ) -> Bool {
        guard accepts(now) else { return false }
        lastTime = now
        let result = calendar.key(key, from: from, shift: shift, at: now)
        consumeCalendar(at: now)
        return result
    }
    private mutating func consumeCalendar(at now: Double) {
        for effect in calendar.takeEffects() {
            if case .selected(let selected) = effect {
                date.synchronize(selected, at: now)
                calendar.synchronize(selected: selected, at: now)
                calendar.show(month: selected.startOfMonth, at: now)
            } else {
                calendarEffects.append(effect)
            }
        }
    }
    public mutating func takeCalendarEffects() -> [UIDateCalendar.Effect] {
        defer { calendarEffects.removeAll(keepingCapacity: true) }
        return calendarEffects
    }
    /// Host may use calendar directly for pointer drag/hover, then consume effects.
    public mutating func editCalendar(at now: Double, _ action: (inout UIDateCalendar) -> Void) {
        guard accepts(now) else { return }
        lastTime = now
        action(&calendar)
        consumeCalendar(at: now)
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        date.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        time.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        calendar.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if !visible || reducedMotion || pillAt.map({ now - $0 >= 0.45 }) == true {
            pill.retarget(hourCycle == 12 ? 1 : 0, at: now, reducedMotion: true)
            pillAt = nil
        } else {
            pill.advance(to: now)
        }
    }
    public mutating func prepare(
        width: Double, viewportWidth: Double, coarse: Bool = false, at now: Double, visible: Bool,
        reducedMotion: Bool
    ) {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if self.width != width || self.viewportWidth != viewportWidth || self.coarse != coarse {
            self.width = width
            self.viewportWidth = viewportWidth
            self.coarse = coarse
            descriptionLines = TextTypography.chunks(
                "Type a date or time segment by segment, step it with the arrows, or paste an ISO date; 12- or 24-hour clock",
                width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        let top = 44 + Double(descriptionLines.count) * 16 + 12,
            wide = viewportWidth >= 768 && width >= 360, calWidth = min(width, coarse ? 280 : 252),
            left = wide ? max(0, width - calWidth - 16) : width, fieldH = coarse ? 40.0 : 36.0
        date.prepare(width: left, coarse: coarse)
        time.prepare(width: left, coarse: coarse)
        calendar.prepare(width: calWidth, coarse: coarse)
        let clockHeight = coarse ? 40.0 : 30.0
        let dateY = top + clockHeight + 12, timeY = dateY + 22 + fieldH + 12,
            valueY = timeY + 22 + fieldH + 12, calY = wide ? dateY : valueY + 3 * 20 + 16,
            calX = wide ? left + 16 : (width - calWidth) / 2,
            bottom = max(valueY + 60, calY + calendar.contentSize.height)
        geometry = .init(
            clock: Rect(0, top, min(width, Self.clockWidth), clockHeight),
            dateLabel: Rect(0, dateY, left, 18), dateField: Rect(0, dateY + 22, left, fieldH),
            timeLabel: Rect(0, timeY, left, 18), timeField: Rect(0, timeY + 22, left, fieldH),
            value: Rect(0, valueY, left, 20), week: Rect(0, valueY + 20, left, 20),
            clockValue: Rect(0, valueY + 40, left, 20),
            calendar: Rect(calX, calY, calendar.contentSize.width, calendar.contentSize.height),
            height: bottom + 20)
        height = bottom + 20
    }
    public func layout(in rect: Rect) -> Geometry? {
        guard let g = geometry, rect.width == width else { return nil }
        func r(_ a: Rect) -> Rect { Rect(rect.x + a.x, rect.y + a.y, a.width, a.height) }
        return .init(
            clock: r(g.clock), dateLabel: r(g.dateLabel), dateField: r(g.dateField),
            timeLabel: r(g.timeLabel), timeField: r(g.timeField), value: r(g.value),
            week: r(g.week), clockValue: r(g.clockValue), calendar: r(g.calendar), height: g.height)
    }
    public func draw<L: ControlDrawing>(
        in rect: Rect, focused: String? = nil, hovered: String? = nil, nativeEditors: Bool = false,
        into list: inout L
    ) {
        guard let g = layout(in: rect) else { return }
        list.commands.append(
            .styledText(
                Rect(rect.x, rect.y + 18, rect.width, 23),
                [StyledTextRun("Typed dates", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, rect.x, rect.y + 44 + Double(i) * 16, rect.width, size: 11, ink: .muted)
        }
        var clockGroup = ControlRegion<L.Action>(
            g.clock, .choose, "dates.typed.clock",
            accessibility: .init(
                label: "Clock",
                role: .radioGroup))
        clockGroup.accessibility.only = true
        list.hits.append(clockGroup)
        let firstClockHit = list.hits.count
        UIControls.segments(
            ["24-hour", "12-hour"], selected: hourCycle == 12 ? 1 : 0, in: g.clock,
            values: ["dates.typed.clock.24", "dates.typed.clock.12"],
            focused: focused == "dates.typed.clock.24"
                ? 0 : focused == "dates.typed.clock.12" ? 1 : nil, position: pill.value, into: &list
        )
        for index in firstClockHit..<list.hits.count {
            list.hits[index].accessibility.role = .radio
            list.hits[index].accessibility.checked = list.hits[index].value == clockNavigationStop
            list.hits[index].accessibility.parentID = "dates.typed.clock"
        }
        list.text("Date", g.dateLabel.x, g.dateLabel.y, g.dateLabel.width, size: 12)
        list.text("Time", g.timeLabel.x, g.timeLabel.y, g.timeLabel.width, size: 12)
        date.segments.draw(
            id: "dates.typed.date", label: "Date", in: g.dateField, nativeEditors: nativeEditors,
            into: &list)
        time.segments.draw(
            id: "dates.typed.time", label: "Time", in: g.timeField, nativeEditors: nativeEditors,
            into: &list)
        for (label, value, r, mono) in [
            ("Value", serializedValue, g.value, true), ("Week starts", "Monday", g.week, false),
            ("Clock", hourCycle == 12 ? "12-hour" : "24-hour", g.clockValue, false),
        ] {
            list.text(label, r.x, r.y, 78, size: 12, ink: .muted)
            list.text(value, r.x + 90, r.y, max(0, r.width - 90), size: 12, mono: mono)
        }
        calendar.draw(
            id: "dates.typed.calendar", in: g.calendar,
            focused: focused.flatMap { calendar.control(for: $0, id: "dates.typed.calendar") },
            hovered: hovered, into: &list)
    }
}
