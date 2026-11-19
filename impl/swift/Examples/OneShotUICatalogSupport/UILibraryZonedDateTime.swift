import StingRender
import Foundation
import OneShotUI

/// The complete pinned ZonedDemo, not a detached zone-chooser specimen. All
/// displayed instants and initial calendar seeds are deterministic host data.
public struct UILibraryZonedDateTimeState: Sendable {
    public static let initialISO = "2026-11-12T09:30:00+01:00", initialZone = "Europe/Zurich"
    public static let fixtureToday = UICalendarDate(year: 2026, month: 11, day: 12)!
    public static let fixtureInstant = UIZonedClock.instant(initialISO, timeZone: initialZone)!
    public private(set) var model: UIZonedDateTime
    public private(set) var contentHeight = 260.0, descriptionLines: [String] = [],
        valueLines: [String] = [], readouts: [String] = []
    private var preparedWidth = -1.0, outputKey = "", effects: [UIZonedDateTime.Effect] = []
    private var controlY = 0.0, outputY = 0.0
    public init(today: UICalendarDate = UILibraryZonedDateTimeState.fixtureToday) {
        model = UIZonedDateTime(
            value: Self.initialISO, controlled: true, timeZone: Self.initialZone,
            timeZoneControlled: true, today: today, referenceInstant: Self.fixtureInstant)
    }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public mutating func takeEffects() -> [UIZonedDateTime.Effect] {
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    /// Host applies source-controlled callbacks immediately; native edit/focus
    /// effects remain explicit for the genuine editor/calendar adapter.
    public mutating func perform(at now: Double, _ action: (inout UIZonedDateTime) -> Void) {
        action(&model)
        for effect in model.takeEffects() {
            switch effect {
            case .changed(let iso, _, _): model.synchronize(value: iso, at: now)
            case .timeZoneChanged(let zone):
                model.synchronize(value: model.value, timeZone: zone, at: now)
            default: effects.append(effect)
            }
        }
    }
    public mutating func prepare(
        width: Double, viewportWidth: Double, viewportHeight: Double = 800, coarse: Bool = false,
        at now: Double, referenceInstant: Date = UILibraryZonedDateTimeState.fixtureInstant,
        visible: Bool = true, reducedMotion: Bool = false
    ) {
        guard width.isFinite, width >= 0 else { return }
        model.prepare(
            width: width, viewportWidth: viewportWidth, viewportHeight: viewportHeight,
            coarse: coarse, at: now, referenceInstant: referenceInstant, visible: visible,
            reducedMotion: reducedMotion)
        if preparedWidth != width {
            preparedWidth = width
            descriptionLines = TextTypography.chunks(
                "Calendar, time and a searchable zone list. The value is ISO 8601 with the zone’s offset; a new zone keeps the wall time",
                width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        let key = (model.value ?? "null") + "|" + String(width)
        if key != outputKey {
            outputKey = key
            valueLines = TextTypography.chunks(
                model.value ?? "null", width: max(1, width - 74), size: 12, mono: true
            ).map(\.text)
            readouts = ["Europe/London", "America/New_York", "Asia/Tokyo"].map {
                UIZonedClock.elsewhere(model.instant, timeZone: $0)
            }
        }
        let labelY = 44 + Double(descriptionLines.count) * 16 + 16
        controlY = labelY + 22
        outputY = controlY + model.contentHeight + 12
        contentHeight = outputY + Double(valueLines.count) * 18 + 3 * 18 + 20
    }
    public func pickerBounds(in card: Rect) -> Rect {
        Rect(card.x, card.y + controlY, card.width, model.contentHeight)
    }
    @discardableResult public mutating func preparePopup(in card: Rect, viewport: Rect)
        -> UIZonedDateTime.Popup?
    { model.preparePopup(in: pickerBounds(in: card), viewport: viewport) }
    public func popup(in card: Rect, viewport: Rect) -> UIZonedDateTime.Popup? {
        model.popup(in: pickerBounds(in: card), viewport: viewport)
    }
    public func draw<L: ControlDrawing>(
        in card: Rect, nativeEditors: Bool = true, nativeZoneInput: Bool = true,
        focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        let x = card.x, width = card.width
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [.init("Date and time with a time zone", .text, style: .init(bold: true))], 14,
                false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, x, card.y + 44 + Double(i) * 16, width, size: 11, ink: .muted)
        }
        list.text("Kick-off call", x, card.y + controlY - 22, width, size: 13)
        model.draw(
            id: "inputs.zoned", label: "Kick-off call", in: pickerBounds(in: card),
            nativeEditors: nativeEditors, nativeZoneInput: nativeZoneInput, focused: focused,
            hovered: hovered, into: &list)
        var y = card.y + outputY
        list.text("Value", x, y, 62, size: 12, ink: .muted)
        for (i, line) in valueLines.enumerated() {
            list.text(line, x + 74, y + Double(i) * 18, max(0, width - 74), size: 12, mono: true)
        }
        y += Double(valueLines.count) * 18
        for (label, value) in zip(["London", "New York", "Tokyo"], readouts) {
            list.text(label, x, y, 62, size: 12, ink: .muted)
            list.text(value, x + 74, y, max(0, width - 74), size: 12)
            y += 18
        }
    }
    public func drawPopup<L: ControlDrawing>(
        in card: Rect, viewport: Rect, nativeTimeEditors: Bool = true,
        calendarFocused: UIDateCalendar.Control? = nil, focused: String? = nil,
        hovered: String? = nil, into list: inout L
    ) {
        model.drawPopup(
            id: "inputs.zoned", in: pickerBounds(in: card), viewport: viewport,
            nativeTimeEditors: nativeTimeEditors, calendarFocused: calendarFocused,
            focused: focused, hovered: hovered, into: &list)
    }
}

public extension UILibrary {
    static func zonedDateTimeExample(
        in card: Rect, model: UILibraryZonedDateTimeState, nativeEditors: Bool = true,
        nativeZoneInput: Bool = true, focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        model.draw(
            in: Rect(card.x + 20, card.y, max(0, card.width - 40), card.height),
            nativeEditors: nativeEditors, nativeZoneInput: nativeZoneInput, focused: focused,
            hovered: hovered, into: &list)
    }
    static func zonedDateTimeOverlay(
        in card: Rect, model: UILibraryZonedDateTimeState, viewport: Rect,
        nativeTimeEditors: Bool = true, calendarFocused: UIDateCalendar.Control? = nil,
        focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        model.drawPopup(
            in: Rect(card.x + 20, card.y, max(0, card.width - 40), card.height), viewport: viewport,
            nativeTimeEditors: nativeTimeEditors, calendarFocused: calendarFocused,
            focused: focused, hovered: hovered, into: &list)
    }
}
