import StingRender
import Foundation
@testable import OneShotUI

/// The exact InputsSection ConstraintsDemo; its two selected values are
/// independent. Native hosts inject today, frame clock and actual focus.
public struct UILibraryCalendarConstraintsState: Sendable {
    public enum Focus: Sendable, Equatable {
        case inline(UIDateCalendar.Control)
        case delivery(UIDatePicker.Focus)
    }
    public enum Effect: Sendable, Equatable {
        case focus(Focus)
        case capturePointer(Bool)
    }
    public struct Geometry: Sendable {
        public let inline, readout, label, field: Rect
        public let height: Double
    }
    public static let minimum = UICalendarDate(year: 2026, month: 11, day: 9)!,
        maximum = UICalendarDate(year: 2027, month: 2, day: 26)!
    public static let inlineID = "dates.constraints.inline",
        deliveryID = "dates.constraints.delivery"
    public private(set) var calendar: UIDateCalendar, delivery: UIDatePicker
    public private(set) var height = 0.0, metricRevision = 0, descriptionLines: [String] = [],
        readoutLines: [String] = [], lastTime = 0.0
    public private(set) var announcement = ""
    private var effects: [Effect] = [], geometry: Geometry?, preparedWidth = -1.0, readoutKey = "",
        coarse = false
    public init(today: UICalendarDate) {
        calendar = UIDateCalendar(
            selected: UICalendarDate(year: 2026, month: 11, day: 12),
            month: UICalendarDate(year: 2026, month: 11, day: 1), today: today,
            minimum: Self.minimum, maximum: Self.maximum, isDateUnavailable: Self.weekend)
        delivery = UIDatePicker(
            value: UICalendarDate(year: 2026, month: 11, day: 16), today: today,
            minimum: Self.minimum, maximum: Self.maximum, isDateUnavailable: Self.weekend)
    }
    private static func weekend(_ day: UICalendarDate) -> Bool {
        day.weekday == 0 || day.weekday == 6
    }
    public var isAnimating: Bool { calendar.isAnimating || delivery.isAnimating }
    public var nextDeadline: Double? {
        [calendar.nextDeadline, delivery.nextDeadline].compactMap { $0 }.min()
    }
    public var readout: String {
        let text =
            calendar.selected.map { date in
                let full = UIDateCalendar.dayLabel(date)
                return "Delivery on " + String(full.dropLast(" \(date.year)".count))
            } ?? "Pick a weekday"
        return text + " · 9 Nov 2026 to 26 Feb 2027"
    }
    public mutating func takeEffects() -> [Effect] {
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    private mutating func consume(at now: Double) {
        let inline = calendar.takeEffects()
        for effect in inline {
            switch effect {
            case .selected(let date):
                calendar.synchronize(selected: date, at: now)
                announcement = readout
            case .focus(let focus): effects.append(.focus(.inline(focus)))
            case .capturePointer(let capture): effects.append(.capturePointer(capture))
            default: break
            }
        }
        for effect in delivery.takeEffects() {
            switch effect {
            case .focus(let focus): effects.append(.focus(.delivery(focus)))
            case .capturePointer(let capture): effects.append(.capturePointer(capture))
            default: break
            }
        }
    }
    public mutating func setToday(_ date: UICalendarDate) {
        calendar.setToday(date)
        delivery.setToday(date)
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        calendar.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        delivery.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        consume(at: now)
    }
    public mutating func unmount(at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        calendar.blur()
        delivery.unmount(at: now)
        advance(at: now, visible: false, reducedMotion: delivery.reducedMotion)
    }
    public mutating func dismissPopup(at now: Double, returnFocus: Bool = false) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        delivery.setOpen(false, at: now, returnFocus: returnFocus)
        consume(at: now)
    }
    public mutating func acknowledgePageReveal() { delivery.acknowledgePageReveal() }
    @discardableResult public mutating func focus(_ value: String, at now: Double) -> Bool {
        guard now.isFinite, now >= lastTime else { return false }
        lastTime = now
        let accepted: Bool
        if let control = calendar.control(for: value, id: Self.inlineID) {
            accepted = calendar.focus(control, at: now)
        } else if let control = delivery.calendar.control(
            for: value, id: Self.deliveryID + ".calendar")
        {
            accepted = delivery.focus(control, at: now)
        } else {
            return false
        }
        consume(at: now)
        return accepted
    }
    /// `body` has the card's horizontal20pt inset, but retains cardTop y.
    @discardableResult public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, visible: Bool, reducedMotion: Bool,
        coarse: Bool = false, placePopup: Bool = true
    ) -> UIDatePicker.Popup? {
        guard body.width.isFinite, body.width >= 0, viewport.width.isFinite, now.isFinite,
            now >= lastTime
        else { return nil }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.coarse = coarse
        calendar.prepare(width: body.width, coarse: coarse)
        delivery.prepare(availableWidth: max(0, viewport.width - 16), coarse: coarse)
        if preparedWidth != body.width {
            preparedWidth = body.width
            descriptionLines = TextTypography.chunks(
                "min and max, weekends unavailable (struck through, still focusable and announced), today marked",
                width: max(1, body.width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        let key = readout + ":\(body.width)"
        if readoutKey != key {
            readoutKey = key
            readoutLines = TextTypography.chunks(
                readout, width: max(1, body.width), size: 12, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        let top = 44 + Double(max(1, descriptionLines.count)) * 16 + 16,
            cal = Rect(
                (body.width - calendar.contentSize.width) / 2, top, calendar.contentSize.width,
                calendar.contentSize.height),
            readout = Rect(
                0, cal.y + cal.height + 12, body.width, Double(max(1, readoutLines.count)) * 18),
            label = Rect(0, readout.y + readout.height + 12, body.width, 18),
            field = Rect(0, label.y + 24, body.width, 36)
        height = field.y + field.height + 20
        geometry = Geometry(
            inline: cal, readout: readout, label: label, field: field, height: height)
        return placePopup
            ? delivery.preparePopup(
                anchor: Rect(body.x + field.x, body.y + field.y, field.width, field.height),
                viewport: viewport) : nil
    }
    public func geometry(in body: Rect) -> Geometry? {
        guard let g = geometry, body.width == preparedWidth else { return nil }
        func r(_ a: Rect) -> Rect { Rect(body.x + a.x, body.y + a.y, a.width, a.height) }
        return Geometry(
            inline: r(g.inline), readout: r(g.readout), label: r(g.label), field: r(g.field),
            height: g.height)
    }
    @discardableResult public mutating func activate(
        _ value: String, shift: Bool = false, at now: Double
    ) -> Bool {
        guard now.isFinite, now >= lastTime else { return false }
        lastTime = now
        let accepted: Bool
        if let control = calendar.control(for: value, id: Self.inlineID) {
            accepted = calendar.activate(control, shift: shift, at: now)
        } else if value == Self.deliveryID {
            delivery.setOpen(!delivery.isOpen, at: now)
            accepted = true
        } else if value == Self.deliveryID + ".today" {
            delivery.selectToday(at: now)
            accepted = true
        } else if value == Self.deliveryID + ".clear" {
            delivery.clear(at: now)
            accepted = true
        } else if let control = delivery.calendar.control(
            for: value, id: Self.deliveryID + ".calendar")
        {
            accepted = delivery.activate(control, shift: shift, at: now)
        } else {
            return false
        }
        consume(at: now)
        return accepted
    }
    @discardableResult public mutating func key(
        _ key: UIDateCalendar.Key, from value: String, shift: Bool = false, at now: Double
    ) -> Bool {
        guard now.isFinite, now >= lastTime else { return false }
        lastTime = now
        let accepted: Bool
        if let control = calendar.control(for: value, id: Self.inlineID) {
            accepted = calendar.key(key, from: control, shift: shift, at: now)
        } else if value == Self.deliveryID {
            if key == .enter || key == .space {
                delivery.setOpen(!delivery.isOpen, at: now)
                accepted = true
            } else {
                accepted = false
            }
        } else if value == Self.deliveryID + ".today" || value == Self.deliveryID + ".clear" {
            if key == .enter || key == .space {
                return activate(value, at: now)
            } else if key == .escape {
                delivery.setOpen(false, at: now, returnFocus: true)
                accepted = true
            } else {
                accepted = false
            }
        } else if let control = delivery.calendar.control(
            for: value, id: Self.deliveryID + ".calendar")
        {
            accepted = delivery.key(key, from: control, shift: shift, at: now)
        } else {
            accepted = false
        }
        consume(at: now)
        return accepted
    }
    public mutating func hover(_ value: String?) {
        if let value, case .day(let day)? = calendar.control(for: value, id: Self.inlineID) {
            calendar.hover(day)
        } else {
            calendar.hover(nil)
        }
        if let value,
            case .day(let day)? = delivery.calendar.control(
                for: value, id: Self.deliveryID + ".calendar")
        {
            delivery.hover(day)
        } else {
            delivery.hover(nil)
        }
    }
    public func focusID(_ focus: Focus) -> String {
        switch focus {
        case .inline(let control): return calendar.id(for: control, id: Self.inlineID)
        case .delivery(.trigger): return Self.deliveryID
        case .delivery(.today): return Self.deliveryID + ".today"
        case .delivery(.clear): return Self.deliveryID + ".clear"
        case .delivery(.calendar(let control)):
            return delivery.calendar.id(for: control, id: Self.deliveryID + ".calendar")
        }
    }
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] {
        delivery.navigationCandidates(
            calendar.navigationCandidates(hits, id: Self.inlineID), id: Self.deliveryID)
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard let g = geometry(in: body) else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Calendar constraints", .text, style: TextStyle(bold: true))], 14,
                false))
        for (index, line) in descriptionLines.enumerated() {
            list.text(
                line, body.x, body.y + 44 + Double(index) * 16, body.width, size: 11, ink: .muted)
        }
        calendar.draw(
            id: Self.inlineID, in: g.inline,
            focused: focused.flatMap { calendar.control(for: $0, id: Self.inlineID) },
            hovered: hovered, into: &list)
        for (index, line) in readoutLines.enumerated() {
            list.text(
                line, g.readout.x, g.readout.y + Double(index) * 18, g.readout.width, size: 12,
                ink: .muted)
        }
        var status = HitRegion(
            g.readout, .choose, "dates.constraints.value",
            accessibility: .init(
                label: readout,
                role: .staticText))
        status.accessibility.only = true
        list.hits.append(status)
        list.text("Delivery (same rules)", g.label.x, g.label.y, g.label.width, size: 13)
        delivery.drawTrigger(
            id: Self.deliveryID, in: g.field, label: "Delivery (same rules)",
            focused: focused == Self.deliveryID, hovered: hovered == Self.deliveryID, into: &list)
    }
    public func drawPopup(
        in body: Rect, viewport: Rect, focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        guard let g = geometry(in: body) else { return }
        let focus: UIDatePicker.Focus?
        if focused == Self.deliveryID + ".today" {
            focus = .today
        } else if focused == Self.deliveryID + ".clear" {
            focus = .clear
        } else {
            focus = focused.flatMap {
                delivery.calendar.control(for: $0, id: Self.deliveryID + ".calendar")
            }.map(UIDatePicker.Focus.calendar)
        }
        delivery.drawPopup(
            id: Self.deliveryID, anchor: g.field, viewport: viewport, focused: focus,
            hovered: hovered, into: &list)
    }
}
