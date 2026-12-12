import Testing
import OneShotUI
@testable import StingRender
@testable import OneShotUICatalogSupport

struct TypedDatesRendererTests {
    let today = UICalendarDate(year: 2026, month: 11, day: 8)!
    @Test func authoredFixtureUsesSameDateForNativeSegmentsCalendarAndValue() throws {
        var state = UILibraryTypedDatesState(today: today)
        state.prepare(width: 600, viewportWidth: 1000, at: 0, visible: true, reducedMotion: false)
        #expect(state.serializedValue == "2026-11-08 21:05")
        #expect(state.calendar.selected == state.date.value)
        _ = state.edit(.date, at: 1) { $0.paste("2026-12-25", at: 1) }
        #expect(
            state.calendar.selected?.id == "2026-12-25" && state.calendar.month.id == "2026-12-01")
        let activated = state.activate("dates.typed.calendar.day.2026-12-26", at: 2)
        #expect(activated)
        #expect(state.date.value?.id == "2026-12-26")
        state.setClock(12, at: 3)
        #expect(state.time.value == "21:05" && state.time.segments.values.hour == 9)
        state.advance(at: 3.5, visible: true, reducedMotion: false)
        #expect(!state.isAnimating)
    }
    @Test func narrowAndWideLayoutsKeepAllFieldsCalendarInsideReservedHeight() throws {
        for coarse in [false, true] {
            for width in [294.0, 444, 700] {
                var state = UILibraryTypedDatesState(today: today)
                state.prepare(
                    width: width, viewportWidth: width < 700 ? 500 : 1100, coarse: coarse, at: 0,
                    visible: true, reducedMotion: true)
                let g = try #require(state.layout(in: Rect(0, 0, width, state.height)))
                for r in [
                    g.clock, g.dateField, g.timeField, g.value, g.week, g.clockValue, g.calendar,
                ] {
                    #expect(
                        r.x >= 0 && r.y >= 0 && r.x + r.width <= width + 0.001
                            && r.y + r.height <= state.height)
                }
                var drawing = DrawingList<ControlAction>(width: width, height: state.height)
                state.draw(in: Rect(0, 0, width, state.height), nativeEditors: true, into: &drawing)
                #expect(drawing.hits.contains { $0.value == "dates.typed.date.day" })
                #expect(drawing.hits.contains { $0.value == "dates.typed.time.hour" })
            }
        }
    }
    @Test func clockRadioRovingWrapsBothAxesAndKeepsSingleSelectedStop() {
        var state = UILibraryTypedDatesState(today: today)
        state.prepare(width: 400, viewportWidth: 500, at: 0, visible: true, reducedMotion: true)
        let first = state.clockKey(.right, at: 1), second = state.clockKey(.down, at: 2),
            last = state.clockKey(.end, at: 3), tab = state.clockKey(.tab, at: 4)
        #expect(
            first == "dates.typed.clock.12" && second == "dates.typed.clock.24"
                && last == "dates.typed.clock.12" && tab == nil)
        var list = DrawingList<ControlAction>(width: 400, height: state.height)
        state.draw(in: Rect(0, 0, 400, state.height), into: &list)
        #expect(
            list.hits.filter { $0.accessibility.role == .radio && $0.accessibility.checked == true }
                .count == 1)
    }
    @Test func hiddenFixtureSettlesClockAndInvalidShakeWithoutIdleFrames() {
        var state = UILibraryTypedDatesState(today: today)
        state.prepare(width: 400, viewportWidth: 500, at: 0, visible: true, reducedMotion: false)
        state.setClock(12, at: 1)
        _ = state.edit(.date, at: 1) { $0.paste("invalid", at: 1) }
        #expect(state.isAnimating)
        state.advance(at: 1.01, visible: false, reducedMotion: false)
        #expect(!state.isAnimating && state.nextDeadline == nil)
    }
}
