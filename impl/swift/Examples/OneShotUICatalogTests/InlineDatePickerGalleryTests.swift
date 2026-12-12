import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Catalog ownership/layout checks; no app, native view, desktop or GPU.
struct InlineDatePickerGalleryTests {
    let today = UICalendarDate(year: 2026, month: 11, day: 8)!
    @Test func authoredTodayAndSourceCardUseGenuineDateFieldsAndFullWidthCalendar() throws {
        var state = UILibraryInlineDatePickerState(today: today)
        state.prepare(width: 450, at: 0, visible: true, reducedMotion: true)
        let body = Rect(20, 60, 450, state.height), g = try #require(state.layout(in: body))
        #expect(
            state.model.value == .init(today, today) && state.model.calendar.today == today
                && state.model.mode == .date)
        #expect(g.calendar.x == 20 && g.calendar.width == 450)
        let fields = state.nativeFields(in: body)
        #expect(
            fields.count == 1 && fields[0].id == "dates.inline.from" && fields[0].label == "Date")
        #expect(
            state.nativeModel(.from).nativeEditors(id: fields[0].id, in: fields[0].bounds).count
                == 3)
        var list = DisplayList(width: 500, height: state.height + 60)
        state.draw(in: body, nativeEditors: true, into: &list)
        #expect(
            list.hits.contains {
                $0.value == "dates.inline.from.day" && $0.accessibility.hidden == true
            })
        #expect(
            list.hits.contains {
                $0.value == "dates.inline.mode.range" && $0.accessibility.role == .radio
            })
        #expect(
            list.hits.contains {
                $0.value == "dates.inline.clear" && $0.rect.y > g.calendar.y + g.calendar.height
            })
    }
    @Test func rangeWrapAndNavigationFollowSourceOrderWithOneModeAndCalendarStop() throws {
        var state = UILibraryInlineDatePickerState(today: today)
        let selected = state.activate("dates.inline.mode.range", at: 0)
        #expect(selected)
        state.prepare(width: 294, coarse: true, at: 1, visible: true, reducedMotion: true)
        let body = Rect(20, 60, 294, state.height), g = try #require(state.layout(in: body))
        #expect(g.to!.y == g.from.y + 48 && g.calendar.width == 294)
        #expect(state.nativeFields(in: body).map(\.label) == ["From date", "To date"])
        var list = DisplayList(width: 334, height: state.height + 60)
        state.draw(in: body, into: &list)
        let stops = state.navigationCandidates(list.hits).filter { $0.acceptsInput }
        #expect(
            stops.filter { $0.value.hasPrefix("dates.inline.mode.") }.map(\.value) == [
                "dates.inline.mode.range"
            ])
        #expect(stops.filter { $0.value.hasPrefix("dates.inline.calendar.day.") }.count == 1)
        #expect(!stops.contains { $0.value.hasSuffix(".padding") })
        #expect(
            stops.first { $0.value == "dates.inline.from.day" }!.rect.y
                < stops.first { $0.value == "dates.inline.to.day" }!.rect.y)
    }
    @Test func aggregatePreparesAndDrawsNewBodyAndClearsThroughSharedOwnership() throws {
        var ports = UILibraryDatePortsState(today: today)
        let bodies = [155: Rect(20, 80, 294, 600)], viewport = Rect(0, 0, 390, 900)
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        #expect(ports.heights[155] == ports.inline.height && ports.inline.height > 350)
        var list = DisplayList(width: 390, height: 900)
        ports.draw(155, in: bodies[155]!, nativeEditors: true, viewport: viewport, into: &list)
        #expect(
            list.hits.contains {
                $0.value == "dates.inline.selection"
                    && $0.accessibility.label == "8 Nov 2026, Single day"
            })
        let cleared = ports.inline.activate("dates.inline.clear", at: 1)
        #expect(cleared)
        #expect(ports.inline.model.value == .init())
        ports.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 1,
                reducedMotion: true))
        #expect(!ports.inline.isAnimating)
        let effects = ports.inline.takeEffects()
        #expect(effects.contains(.announce("No date selected")))
        let actualBodies = UILibrary.datePortBodies(width: 1280)
        #expect(Set(actualBodies.keys) == [121, 122, 123, 155])
    }
}
