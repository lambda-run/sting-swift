import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct CalendarConstraintsTests {
    func d(_ day: Int) -> UICalendarDate { UICalendarDate(year: 2026, month: 11, day: day)! }
    func prepare(
        _ model: inout UILibraryCalendarConstraintsState, width: Double = 294, at now: Double = 0,
        visible: Bool = true
    ) -> UIDatePicker.Popup? {
        model.prepare(
            in: Rect(20, 40, width, 600), viewport: Rect(0, 0, width + 40, 800), at: now,
            visible: visible, reducedMotion: false)
    }
    @Test func authoredFixturePreservesIndependentDefaultsExactReadoutAndDeliveryLabel() {
        var model = UILibraryCalendarConstraintsState(today: d(11))
        _ = prepare(&model)
        #expect(model.calendar.selected == d(12) && model.delivery.value == d(16))
        #expect(
            model.calendar.month == d(1) && model.calendar.minimum == d(9)
                && model.calendar.maximum == UICalendarDate(year: 2027, month: 2, day: 26)!)
        #expect(model.readout == "Delivery on Thursday, 12 November · 9 Nov 2026 to 26 Feb 2027")
        #expect(model.delivery.display == "Mon, 16 Nov 2026")
        var list = DisplayList(width: 334, height: model.height + 40)
        model.draw(in: Rect(20, 40, 294, model.height), into: &list)
        #expect(
            list.hits.first { $0.value == "dates.constraints.delivery" }?.accessibility.label
                == "Delivery (same rules), Mon, 16 Nov 2026")
        #expect(list.hits.first { $0.value == "dates.constraints.value" }?.acceptsInput == false)
        #expect(
            !list.commands.contains {
                if case .backdrop = $0 { return true }
                return false
            }, "Embedded Calendar has no floating material")
    }
    @Test func blockedWeekendOnlyFocusesWhileWeekdayUpdatesInlineLiveReadout() {
        var model = UILibraryCalendarConstraintsState(today: d(11))
        _ = prepare(&model)
        let blocked = model.activate("dates.constraints.inline.day.2026-11-14", at: 1)
        #expect(blocked && model.calendar.dayFocus == d(14) && model.calendar.selected == d(12))
        let selected = model.activate("dates.constraints.inline.day.2026-11-13", at: 1)
        #expect(selected && model.calendar.selected == d(13) && model.delivery.value == d(16))
        #expect(
            model.readout == "Delivery on Friday, 13 November · 9 Nov 2026 to 26 Feb 2027"
                && model.announcement == model.readout)
        let effects = model.takeEffects()
        #expect(effects.contains(.focus(.inline(.day(d(13))))))
    }
    @Test func measuredCardGeometryFitsNarrowBodiesAndHiddenFramesReuseMetrics() {
        for width in [180.0, 294.0, 460.0] {
            var model = UILibraryCalendarConstraintsState(today: d(11))
            _ = prepare(&model, width: width, visible: false)
            let body = Rect(20, 40, width, model.height), g = model.geometry(in: body)!,
                revision = model.metricRevision, calendarRevision = model.calendar.layoutRevision
            #expect(
                g.inline.width == min(width, 252) && body.contains(g.inline)
                    && body.contains(g.readout) && body.contains(g.field))
            #expect(g.field.y + g.field.height + 20 == body.y + model.height)
            for i in 1...100 { _ = prepare(&model, width: width, at: Double(i), visible: false) }
            #expect(
                model.metricRevision == revision
                    && model.calendar.layoutRevision == calendarRevision && !model.isAnimating
                    && model.nextDeadline == nil)
        }
    }
    @Test func deliveryPopupUsesSharedCalendarFooterAndGlobalBackdropPass() {
        var model = UILibraryCalendarConstraintsState(today: d(8))
        _ = prepare(&model)
        _ = model.activate("dates.constraints.delivery", at: 1)
        let popup = prepare(&model, at: 1.2)!
        #expect(model.delivery.isOpen && popup.calendar.width == 252 && popup.today.height == 32)
        var inline = DisplayList(width: 334, height: 900)
        model.draw(in: Rect(20, 40, 294, model.height), into: &inline)
        #expect(!inline.hits.contains { $0.value.hasPrefix("dates.constraints.delivery.calendar") })
        var overlay = DisplayList(width: 334, height: 900)
        model.drawPopup(
            in: Rect(20, 40, 294, model.height), viewport: Rect(0, 0, 334, 800), into: &overlay)
        #expect(
            overlay.commands.contains {
                if case .backdrop = $0 { return true }
                return false
            })
        #expect(
            overlay.hits.first { $0.value == "dates.constraints.delivery.today" }?
                .accessibility.enabled == false)
        #expect(
            overlay.hits.first { $0.value == "dates.constraints.delivery.clear" }?
                .accessibility.enabled != false)
        let navigation = model.navigationCandidates(inline.hits + overlay.hits)
        #expect(
            navigation.filter { $0.value.hasPrefix("dates.constraints.inline.day.") }.count == 1
                && navigation.filter {
                    $0.value.hasPrefix("dates.constraints.delivery.calendar.day.")
                }.count == 1)
    }
    @Test func popupClearAndDelayedPickNeverChangeIndependentInlineSelection() {
        var model = UILibraryCalendarConstraintsState(today: d(11))
        _ = prepare(&model)
        _ = model.activate("dates.constraints.delivery", at: 0)
        _ = model.activate("dates.constraints.delivery.clear", at: 0)
        #expect(
            model.delivery.value == nil && model.delivery.isOpen && model.calendar.selected == d(12)
        )
        _ = model.activate("dates.constraints.delivery.calendar.day.2026-11-17", at: 0.1)
        #expect(
            model.delivery.value == d(17) && model.calendar.selected == d(12)
                && abs((model.nextDeadline ?? 0) - 0.28) < 0.000001)
        model.advance(at: 0.281, visible: true, reducedMotion: false)
        #expect(!model.delivery.isOpen)
        model.unmount(at: 0.3)
        #expect(!model.delivery.isPresented && !model.isAnimating && model.nextDeadline == nil)
    }
    @Test func headerAndDayKeysForwardActualFocusAndEscapeReturnsToTrigger() {
        var model = UILibraryCalendarConstraintsState(today: d(11))
        _ = prepare(&model)
        let moved = model.key(.home, from: "dates.constraints.inline.day.2026-11-12", at: 0),
            effects = model.takeEffects()
        #expect(
            moved && model.calendar.dayFocus == d(9)
                && effects.contains(.focus(.inline(.day(d(9))))))
        #expect(model.focusID(.inline(.day(d(9)))) == "dates.constraints.inline.day.2026-11-09")
        _ = model.activate("dates.constraints.delivery", at: 0)
        _ = model.takeEffects()
        let
            escaped = model.key(
                .escape, from: "dates.constraints.delivery.calendar.day.2026-11-16", at: 0),
            closed = model.takeEffects()
        #expect(escaped && !model.delivery.isOpen && closed.contains(.focus(.delivery(.trigger))))
    }
}
