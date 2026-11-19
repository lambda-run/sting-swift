import StingRender
import Foundation
import OneShotUI

/// DataSection's authored inline date picker. The source's runtime today is
/// injected by the catalog; no hard-coded surrogate date or text-only editor.
public struct UILibraryInlineDatePickerState: Sendable {
    public static let id = "dates.inline"
    public private(set) var model: UIInlineDatePicker
    public private(set) var height = 440.0, descriptionLines: [String] = []
    private var width = -1.0, controlY = 0.0
    public init(today: UICalendarDate) {
        model = .init(defaultValue: .init(today, today), today: today)
    }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public mutating func prepare(
        width: Double, coarse: Bool = false, at now: Double, visible: Bool, reducedMotion: Bool
    ) {
        guard width.isFinite, width >= 0 else { return }
        model.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                "Two modes: a single date, or a range. Type the date (in the locale’s order and digits) or pick on the calendar.",
                width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        controlY = 44 + Double(descriptionLines.count) * 16 + 12
        model.prepare(width: width, coarse: coarse)
        height = controlY + model.contentSize.height + 20
    }
    public func pickerBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + controlY, body.width, model.contentSize.height)
    }
    public func layout(in body: Rect) -> UIInlineDatePicker.Layout? {
        model.layout(in: pickerBounds(in: body))
    }
    public func nativeFields(in body: Rect) -> [UIInlineDatePicker.NativeField] {
        model.nativeFields(id: Self.id, in: pickerBounds(in: body))
    }
    public func nativeModel(_ owner: UIInlineDatePicker.Owner) -> UIDateSegments {
        model.model(owner)
    }
    public mutating func edit(
        _ owner: UIInlineDatePicker.Owner, at now: Double,
        _ action: (inout UIDateSegments) -> UIDateSegments.Event
    ) -> [UIDateSegments.Effect] { model.edit(owner, at: now, action) }
    public mutating func editCalendar(at now: Double, _ action: (inout UIDateCalendar) -> Void) {
        model.editCalendar(at: now, action)
    }
    public mutating func takeEffects() -> [UIInlineDatePicker.Effect] { model.takeEffects() }
    public mutating func activate(_ value: String, shift: Bool = false, at now: Double) -> Bool {
        model.activate(value, id: Self.id, shift: shift, at: now)
    }
    public mutating func focus(_ value: String, at now: Double) -> Bool {
        guard let control = model.calendar.control(for: value, id: Self.id + ".calendar") else {
            return false
        }
        var accepted = false
        model.editCalendar(at: now) { accepted = $0.focus(control, at: now) }
        return accepted
    }
    public mutating func key(
        _ key: UIDateCalendar.Key, from value: String, shift: Bool = false, at now: Double
    ) -> Bool {
        if let control = model.calendar.control(for: value, id: Self.id + ".calendar") {
            return model.key(key, from: control, shift: shift, at: now)
        }
        if value == Self.id + ".clear", key == .enter || key == .space {
            model.clear(at: now)
            return true
        }
        if value.hasPrefix(Self.id + ".mode.") {
            let composite: UICompositeKey
            switch key {
            case .left: composite = .left
            case .right: composite = .right
            case .up: composite = .up
            case .down: composite = .down
            case .home: composite = .home
            case .end: composite = .end
            case .enter: composite = .enter
            case .space: composite = .space
            default: return false
            }
            return model.modeKey(composite, at: now)
        }
        return false
    }
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] {
        model.navigationCandidates(hits, id: Self.id)
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, nativeEditors: Bool = false,
        into list: inout DisplayList
    ) {
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Date picker", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            id: Self.id, in: pickerBounds(in: body), focused: focused, hovered: hovered,
            nativeEditors: nativeEditors, into: &list)
    }
}
