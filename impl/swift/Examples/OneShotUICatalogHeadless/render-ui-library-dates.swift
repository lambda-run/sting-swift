import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum DatePose: String, CaseIterable {
        case inline = "constraints-inline-typed-24"
        case delivery = "delivery-popup"
        case typedShake = "typed-12-invalid-paste-mid"
        case zonedCalendar = "zoned-calendar"
        case zonedZones = "zoned-zone-dropdown"
        var index: Int {
            switch self {
            case .inline, .delivery: 121
            case .typedShake: 122
            case .zonedCalendar, .zonedZones: 123
            }
        }
        var height: Double {
            switch self {
            case .inline: 1700
            case .delivery: 1200
            default: 1000
            }
        }
        var sampleTime: Double { self == .typedShake ? 1.06 : 1.5 }
        var reduced: Bool { self == .inline }
        var wantsPopup: Bool { self == .delivery || self == .zonedCalendar || self == .zonedZones }
    }
    private struct DateEvidence: Codable {
        let file, pose, theme: String
        let width, height, time, scroll: Double
        let today: String
        let reducedMotion: Bool
        let cards: [String: [Double]]
        let popup: [Double]?
        let popupOpacity, popupScale: Double?
        let inlineSelection, deliverySelection, typedDate: String?
        let typedTime: String
        let hourCycle: Int
        let typedDateValidation: String?
        let typedDateShake: Double
        let datePortsAnimating, deliveryOpen, zonedCalendarOpen, zoneOpen: Bool
        let zonedISO: String?
        let timeZone, zoneQuery: String
        let zoneTotalOptions, zoneMatchingOptions, zoneOptionAXRecords: Int
    }
    private enum DateFixtureError: Error { case invalidState(String) }

    /// Five genuine gallery poses at two widths and three palettes. Uses only
    /// caller-owned clocks, shared models/drawing, and renderer-private textures;
    /// no application, window, desktop capture, OS input, focus or cursor APIs.
    @MainActor static func renderDates(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let today = UICalendarDate(year: 2026, month: 11, day: 12)!
        var records: [DateEvidence] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for pose in DatePose.allCases {
                    let height = pose.height,
                        viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    state.datePorts = UILibraryDatePortsState(today: today)
                    prepareDateBackground(&state, width: width, viewport: viewport)
                    prepareDateSizes(&state, width: width, viewport: viewport, pose: pose, at: 0)
                    // Visibility belongs to the aggregate. Seed it with actual
                    // scoped placements BEFORE starting finite model effects.
                    withDateFixtureHeights(state: state, at: 0) {
                        let scroll = UILibrary.navigationScrollTarget(
                            pose.index, width: width, height: height)
                        state.datePorts.prepare(
                            .init(
                                bodies: UILibrary.datePortBodies(width: width, scroll: scroll),
                                viewport: viewport,
                                at: 0,
                                reducedMotion: pose.reduced))
                    }
                    try applyDatePose(pose, to: &state)
                    let time = pose.sampleTime
                    prepareDateSizes(&state, width: width, viewport: viewport, pose: pose, at: time)
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    presentation.reduceMotion = pose.reduced
                    try withDateFixtureHeights(state: state, at: time) {
                        var scroll = UILibrary.navigationScrollTarget(
                            pose.index, width: width, height: height)
                        state.datePorts.prepare(
                            .init(
                                bodies: UILibrary.datePortBodies(width: width, scroll: scroll),
                                viewport: viewport,
                                at: time,
                                reducedMotion: pose.reduced))
                        var popup = datePosePopup(
                            pose, state: state, width: width, scroll: scroll, viewport: viewport)
                        if let bounds = popup?.bounds {
                            let reveal = max(
                                0, bounds.y + bounds.height - (viewport.y + viewport.height - 8))
                            if reveal > 0 {
                                scroll = min(
                                    max(0, UILibrary.contentHeight(width: width) - height),
                                    scroll + reveal)
                                state.datePorts.prepare(
                                    .init(
                                        bodies: UILibrary.datePortBodies(
                                            width: width, scroll: scroll),
                                        viewport: viewport,
                                        at: time,
                                        reducedMotion: pose.reduced))
                                if pose == .delivery {
                                    state.datePorts.constraints.acknowledgePageReveal()
                                }
                                popup = datePosePopup(
                                    pose, state: state, width: width, scroll: scroll,
                                    viewport: viewport)
                            }
                        }
                        if pose.wantsPopup {
                            guard let popup, popup.bounds.width > 0, popup.bounds.height > 0,
                                popup.bounds.x >= viewport.x - 0.5,
                                popup.bounds.y >= viewport.y - 0.5,
                                popup.bounds.x + popup.bounds.width <= viewport.x + viewport.width
                                    + 0.5,
                                popup.bounds.y + popup.bounds.height <= viewport.y + viewport.height
                                    + 0.5, popup.opacity > 0
                            else {
                                throw DateFixtureError.invalidState(
                                    "\(pose.rawValue): expected a visible popup inside the readable viewport"
                                )
                            }
                        }
                        if pose == .inline {
                            for index in [121, 122] {
                                let card = UILibrary.card(index, width: width, scroll: scroll)
                                guard card.y >= viewport.y - 0.5,
                                    card.y + card.height <= height + 0.5
                                else {
                                    throw DateFixtureError.invalidState(
                                        "Combined inline frame must show both date cards")
                                }
                            }
                        }
                        if pose == .typedShake {
                            guard state.datePorts.typed.hourCycle == 12,
                                abs(state.datePorts.typed.date.segments.shakeOffset) > 0.01,
                                state.datePorts.typed.date.segments.isAnimating
                            else {
                                throw DateFixtureError.invalidState(
                                    "Rejected-paste midpoint must retain a live visible shake")
                            }
                        }
                        let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            nativeField: false, presentation: presentation)
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        try writeDatesPNG(image, to: output.appendingPathComponent(name))
                        var cards: [String: [Double]] = [:]
                        for index in 121...123 {
                            cards[String(index)] = dateRect(
                                UILibrary.card(index, width: width, scroll: scroll))
                        }
                        let dates = state.datePorts, zoned = dates.zoned.model
                        let zoneAX = list.hits.filter {
                            $0.value.hasPrefix("inputs.zoned.zone.option.")
                        }.count
                        if pose == .zonedZones, zoneAX != zoned.zonePicker.model.list.count {
                            throw DateFixtureError.invalidState(
                                "Zone dropdown must retain every source option AX record")
                        }
                        records.append(
                            DateEvidence(
                                file: name, pose: pose.rawValue, theme: theme.rawValue,
                                width: width, height: height, time: time, scroll: scroll,
                                today: today.id, reducedMotion: pose.reduced, cards: cards,
                                popup: popup.map { dateRect($0.bounds) },
                                popupOpacity: popup?.opacity, popupScale: popup?.scale,
                                inlineSelection: dates.constraints.calendar.selected?.id,
                                deliverySelection: dates.constraints.delivery.value?.id,
                                typedDate: dates.typed.date.value?.id,
                                typedTime: dates.typed.time.value, hourCycle: dates.typed.hourCycle,
                                typedDateValidation: dates.typed.date.validationMessage,
                                typedDateShake: dates.typed.date.segments.shakeOffset,
                                datePortsAnimating: dates.isAnimating,
                                deliveryOpen: dates.constraints.delivery.isOpen,
                                zonedCalendarOpen: zoned.open, zoneOpen: zoned.zonePicker.open,
                                zonedISO: zoned.value, timeZone: zoned.timeZone,
                                zoneQuery: zoned.zonePicker.model.query,
                                zoneTotalOptions: zoned.zonePicker.model.options.count,
                                zoneMatchingOptions: zoned.zonePicker.model.list.count,
                                zoneOptionAXRecords: zoneAX))
                    }
                }
            }
        }
        guard records.count == 30 else {
            throw DateFixtureError.invalidState("Expected 30 date frames; got \(records.count)")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(records).write(
            to: output.appendingPathComponent("dates-fixtures.json"), options: .atomic)
        print(
            "Exported \(records.count) offscreen date PNGs and deterministic state evidence; no desktop APIs used."
        )
    }

    private static func prepareDateBackground(
        _ state: inout UILibraryState, width: Double, viewport: Rect
    ) {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(121, width: width).width - 40)
        state.tagsOverTime.prepare(width: full, at: 0, visible: false, reducedMotion: true)
        state.upgradePrompt.prepare(width: max(0, UILibrary.card(112, width: width).width - 40))
        state.upgradePrompt.advance(at: 0, visible: false, reducedMotion: true)
        state.advancedTabs.prepare(
            width: max(0, UILibrary.card(115, width: width).width - 40), viewportWidth: width,
            at: 0, visible: false, reducedMotion: true)
        state.toolbar.prepare(width: max(0, UILibrary.card(116, width: width).width - 40))
        state.toolbar.advance(at: 0, visible: false, reducedMotion: true)
        state.linksAsButtons.prepare(width: max(0, UILibrary.card(117, width: width).width - 40))
        state.linksAsButtons.advance(at: 0, visible: false, reducedMotion: true)
        state.asyncOptions.prepare(
            width: full, viewportWidth: width, viewportHeight: viewport.height, at: 0,
            comboVisible: false, multipleVisible: false, reducedMotion: true)
        state.emojiPicker.advance(at: 0, visible: false, reducedMotion: true)
        state.emojiPicker.prepare(width: column, viewportHeight: viewport.height)
    }
    private static func prepareDateSizes(
        _ state: inout UILibraryState, width: Double, viewport: Rect, pose: DatePose,
        at time: Double
    ) {
        let column = max(0, UILibrary.card(121, width: width).width - 40),
            full = max(0, UILibrary.card(122, width: width).width - 40)
        state.datePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport,
                at: time,
                reducedMotion: pose.reduced))
    }
    private static func applyDatePose(_ pose: DatePose, to state: inout UILibraryState) throws {
        switch pose {
        case .inline: break  // Complete source constraints and 24-hour fixture.
        case .delivery:
            guard
                state.datePorts.constraints.activate(
                    UILibraryCalendarConstraintsState.deliveryID, at: 1)
            else { throw DateFixtureError.invalidState("Delivery trigger rejected") }
            for effect in state.datePorts.constraints.takeEffects() {
                if case .focus(let focus) = effect {
                    state.focusedValue = state.datePorts.constraints.focusID(focus)
                }
            }
        case .typedShake:
            state.datePorts.typed.setClock(12, at: 1)
            _ = state.datePorts.typed.edit(.date, at: 1) { $0.focus(.day, at: 1) }
            _ = state.datePorts.typed.edit(.date, at: 1) { $0.paste("not a date", at: 1) }
            state.focusedValue = "dates.typed.date.day"
            guard state.datePorts.typed.date.value?.id == "2026-11-08",
                state.datePorts.typed.time.value == "21:05"
            else {
                throw DateFixtureError.invalidState(
                    "Malformed paste must leave the source value intact")
            }
        case .zonedCalendar:
            state.datePorts.zoned.perform(at: 1) { $0.setOpen(true, at: 1) }
            for effect in state.datePorts.zoned.takeEffects() {
                if case .calendar(.focus(let control)) = effect {
                    state.focusedValue = state.datePorts.zoned.model.calendar.id(
                        for: control, id: "inputs.zoned.calendar")
                }
            }
        case .zonedZones:
            let instant = UILibraryZonedDateTimeState.fixtureInstant
            state.datePorts.zoned.perform(at: 1) {
                $0.zoneAction(at: 1) { $0.focus(at: 1, instant: instant) }
            }
            state.focusedValue = "inputs.zoned.zone.input"
            guard state.datePorts.zoned.model.zonePicker.open,
                state.datePorts.zoned.model.zonePicker.model.list.count > 100
            else { throw DateFixtureError.invalidState("All-IANA compact zone list must be open") }
        }
    }
    private struct DatePopupSample { let bounds: Rect, opacity, scale: Double }
    private static func datePosePopup(
        _ pose: DatePose, state: UILibraryState, width: Double, scroll: Double, viewport: Rect
    ) -> DatePopupSample? {
        let bodies = UILibrary.datePortBodies(width: width, scroll: scroll)
        switch pose {
        case .delivery:
            guard let body = bodies[121],
                let geometry = state.datePorts.constraints.geometry(in: body),
                let popup = state.datePorts.constraints.delivery.popup(
                    anchor: geometry.field, viewport: viewport)
            else { return nil }
            return DatePopupSample(bounds: popup.bounds, opacity: popup.opacity, scale: popup.scale)
        case .zonedCalendar:
            guard let body = bodies[123],
                let popup = state.datePorts.zoned.popup(in: body, viewport: viewport)
            else { return nil }
            return DatePopupSample(bounds: popup.bounds, opacity: popup.opacity, scale: popup.scale)
        case .zonedZones:
            guard let body = bodies[123],
                let layout = state.datePorts.zoned.model.layout(
                    in: state.datePorts.zoned.pickerBounds(in: body)),
                let popup = state.datePorts.zoned.model.zonePicker.popup(
                    anchor: layout.zone, viewport: viewport)
            else { return nil }
            let model = state.datePorts.zoned.model.zonePicker.model
            return DatePopupSample(
                bounds: popup.panel, opacity: model.panelOpacity, scale: model.panelScale)
        default: return nil
        }
    }
    private static func withDateFixtureHeights<T>(
        state: UILibraryState, at time: Double, perform: () throws -> T
    ) rethrows -> T {
        try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: time)) {
            try UILibrary.withUpgradeHeight(96 + state.upgradePrompt.contentHeight) {
                try UILibrary.withNavigationHeights(state: state) {
                    try UILibrary.withComponentHeights(state: state, perform: perform)
                }
            }
        }
    }
    private static func dateRect(_ rect: Rect) -> [Double] {
        [rect.x, rect.y, rect.width, rect.height]
    }
    private static func writeDatesPNG(_ image: CGImage, to url: URL) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw RenderError.write }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.write }
        print(url.path)
    }
}
