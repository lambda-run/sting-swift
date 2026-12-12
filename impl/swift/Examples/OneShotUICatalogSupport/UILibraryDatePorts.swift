import StingRender
import Foundation
import OneShotUI

public extension UILibrary {
    static func datePortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: [121, 122, 123, 155].map { index in
                let card = card(index, width: width, scroll: scroll)
                return (index, Rect(card.x + 20, card.y, max(0, card.width - 40), card.height))
            })
    }
}

/// Per-catalog ownership for the date specimens. Their reusable controls
/// live in OneShotUI; this groups only authored showcase data and presentation.
public struct UILibraryDatePortsState: GalleryOwner {
    public var constraints: UILibraryCalendarConstraintsState
    public var typed: UILibraryTypedDatesState
    public var zoned: UILibraryZonedDateTimeState
    // Keep the large calendar/field value off deeply nested gallery stacks.
    // Copy-on-write preserves independent catalog windows and draw snapshots.
    private final class InlineStorage: @unchecked Sendable {
        var value: UILibraryInlineDatePickerState
        init(_ value: UILibraryInlineDatePickerState) { self.value = value }
    }
    private var inlineStorage: InlineStorage
    public var inline: UILibraryInlineDatePickerState {
        get { inlineStorage.value }
        _modify {
            if !isKnownUniquelyReferenced(&inlineStorage) {
                inlineStorage = InlineStorage(inlineStorage.value)
            }
            yield &inlineStorage.value
        }
    }
    private var visibility: [Int: Bool] = [:]
    public init(today: UICalendarDate = .init(year: 2026, month: 11, day: 8)!) {
        constraints = .init(today: today)
        typed = .init(today: today)
        zoned = .init(today: today)
        inlineStorage = InlineStorage(.init(today: today))
    }
    public var heights: [Int: Double] {
        [121: constraints.height, 122: typed.height, 123: zoned.contentHeight, 155: inline.height]
    }
    public var isAnimating: Bool {
        constraints.isAnimating || typed.isAnimating || zoned.isAnimating || inline.isAnimating
    }
    public var nextDeadline: Double? {
        [constraints.nextDeadline, typed.nextDeadline, zoned.nextDeadline, inline.nextDeadline]
            .compactMap { $0 }.min()
    }
    /// Establish intrinsic sizes before the parent samples dynamic row heights.
    /// Passing the previous viewport visibility avoids starting hidden motion.
    public mutating func measure(_ context: GalleryMeasureContext) {
        let columnWidth = context.columnWidth, fullWidth = context.fullWidth,
            viewport = context.viewport, now = context.time, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        _ = constraints.prepare(
            in: Rect(0, 0, columnWidth, 0), viewport: viewport, at: now,
            visible: visibility[121] ?? false, reducedMotion: reducedMotion, coarse: coarse,
            placePopup: false)
        typed.prepare(
            width: fullWidth, viewportWidth: viewport.width, coarse: coarse, at: now,
            visible: visibility[122] ?? false, reducedMotion: reducedMotion)
        inline.prepare(
            width: columnWidth, coarse: coarse, at: now, visible: visibility[155] ?? false,
            reducedMotion: reducedMotion)
        zoned.prepare(
            width: fullWidth, viewportWidth: viewport.width, viewportHeight: viewport.height,
            coarse: coarse, at: now, visible: visibility[123] ?? false, reducedMotion: reducedMotion
        )
    }
    /// Bodies retain cardTop y and inset only horizontally. Prepare before the
    /// gallery freezes its row-height snapshot, using one monotonic clock.
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, now = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        func visible(_ body: Rect) -> Bool {
            available && body.width > 0 && body.y + body.height > viewport.y
                && body.y < viewport.y + viewport.height
        }
        visibility = bodies.mapValues(visible)
        if !available {
            constraints.unmount(at: now)
            zoned.perform(at: now) { $0.dismiss(.ownerUnavailable, at: now) }
        }
        if let body = bodies[121] {
            _ = constraints.prepare(
                in: body, viewport: viewport, at: now, visible: visible(body),
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[122] {
            typed.prepare(
                width: body.width, viewportWidth: viewport.width, coarse: coarse, at: now,
                visible: visible(body), reducedMotion: reducedMotion)
        }
        if let body = bodies[155] {
            inline.prepare(
                width: body.width, coarse: coarse, at: now, visible: visible(body),
                reducedMotion: reducedMotion)
        }
        if let body = bodies[123] {
            zoned.prepare(
                width: body.width, viewportWidth: viewport.width, viewportHeight: viewport.height,
                coarse: coarse, at: now, visible: visible(body), reducedMotion: reducedMotion)
            _ = zoned.preparePopup(in: body, viewport: viewport)
        }
    }
    public func draw(
        _ index: Int, in body: Rect, nativeEditors: Bool = false, viewport: Rect? = nil,
        focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        switch index {
        case 121: constraints.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 122:
            typed.draw(
                in: body, focused: focused, hovered: hovered, nativeEditors: nativeEditors,
                into: &list)
        case 123:
            var nativeZone = nativeEditors
            if let viewport, let geometry = zoned.model.layout(in: zoned.pickerBounds(in: body)),
                let input = zoned.model.zonePicker.inputPresentation(in: geometry.zone)
            {
                // The genuine single-line field hides when partly clipped;
                // retain GPU text for the visible part until it fits again.
                nativeZone = nativeEditors && viewport.contains(input.editor)
            }
            zoned.draw(
                in: body, nativeEditors: nativeEditors, nativeZoneInput: nativeZone,
                focused: focused, hovered: hovered, into: &list)
        case 155:
            inline.draw(
                in: body, focused: focused, hovered: hovered, nativeEditors: nativeEditors,
                into: &list)
        default: break
        }
    }
    public func drawPopups(
        bodies: [Int: Rect], viewport: Rect, nativeEditors: Bool = false, focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        if let body = bodies[121], body.y + body.height > viewport.y,
            body.y < viewport.y + viewport.height
        {
            constraints.drawPopup(
                in: body, viewport: viewport, focused: focused, hovered: hovered, into: &list)
        }
        if let body = bodies[123], body.y + body.height > viewport.y,
            body.y < viewport.y + viewport.height
        {
            let calendarFocus = focused.flatMap {
                zoned.model.calendar.control(for: $0, id: "inputs.zoned.calendar")
            }
            zoned.drawPopup(
                in: body, viewport: viewport, nativeTimeEditors: nativeEditors,
                calendarFocused: calendarFocus, focused: focused, hovered: hovered, into: &list)
        }
    }
    /// Keyboard copies preserve unavailable-day focus and collapse each day or
    /// quick-picker grid. Genuine segment anchors remain native Tab stops.
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] {
        let constrained = constraints.navigationCandidates(inline.navigationCandidates(hits))
        let typed = typed.calendar.navigationCandidates(constrained, id: "dates.typed.calendar")
        let collapsed = zoned.model.calendar.navigationCandidates(
            typed, id: "inputs.zoned.calendar"
        ).filter { hit in
            !hit.value.hasSuffix(".padding") && !hit.value.hasSuffix(".zone.focus")
                && !hit.value.hasPrefix("inputs.zoned.zone.option.")
        }
        // Popovers paint globally, but their controls remain immediately after
        // their own trigger in source navigation. Move only existing records;
        // an absent trigger leaves its real popup records in their old slots.
        func splice(_ input: [HitRegion], after anchor: String, matching belongs: (String) -> Bool)
            -> [HitRegion]
        {
            guard input.contains(where: { $0.value == anchor }) else { return input }
            let popup = input.filter { belongs($0.value) }
            guard !popup.isEmpty else { return input }
            var output: [HitRegion] = [], attached = false
            output.reserveCapacity(input.count)
            for hit in input {
                guard !belongs(hit.value) else { continue }
                output.append(hit)
                if hit.value == anchor, !attached {
                    output.append(contentsOf: popup)
                    attached = true
                }
            }
            return output
        }
        let delivery = splice(collapsed, after: "dates.constraints.delivery") { value in
            value.hasPrefix("dates.constraints.delivery.calendar.")
                || [
                    "dates.constraints.delivery.dialog", "dates.constraints.delivery.today",
                    "dates.constraints.delivery.clear",
                ].contains(value)
        }
        return splice(delivery, after: "inputs.zoned.trigger") { value in
            value.hasPrefix("inputs.zoned.calendar.") || value.hasPrefix("inputs.zoned.time.")
                || value == "inputs.zoned.done" || value == "inputs.zoned.popup"
        }
    }
}
