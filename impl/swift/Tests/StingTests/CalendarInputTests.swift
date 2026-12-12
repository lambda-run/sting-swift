import Foundation
import Testing
import StingRender

struct CalendarInputTests {
    let today = UICivilDate(year: 2026, month: 11, day: 9)!
    @Test func civilDatesValidateLeapYearsAndRoundTripWithoutAnInstant() throws {
        #expect(UICivilDate(year: 1900, month: 2, day: 29) == nil)
        #expect(UICivilDate(year: 2000, month: 2, day: 29) != nil)
        #expect(UICivilDate(year: 2100, month: 2, day: 29) == nil)
        #expect(UICivilDate(year: 2026, month: 13, day: 1) == nil)
        #expect(
            try JSONDecoder().decode(UICivilDate.self, from: JSONEncoder().encode(today)) == today)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(UICivilDate.self, from: Data("\"2026-02-30\"".utf8))
        }
        #expect(today.adding(days: Int.max) == UICivilDate.maximum)
        #expect(today.adding(days: Int.min) == UICivilDate.minimum)
    }
    @Test func todayUsesLocalZoneWhileDateArithmeticSurvivesDaylightSaving() {
        let instant = UICivilDate.calendar.date(
            from: DateComponents(year: 2026, month: 11, day: 9, hour: 1))!
        #expect(
            UICivilDate.today(at: instant, in: TimeZone(secondsFromGMT: -8 * 3600)!)
                == UICivilDate("2026-11-08"))
        #expect(UICivilDate.today(at: instant, in: TimeZone(secondsFromGMT: 0)!) == today)
        let beforeEra = UICivilDate.calendar.date(
            from: DateComponents(era: 0, year: 2000, month: 1, day: 1))!
        #expect(
            UICivilDate.today(at: beforeEra, in: TimeZone(secondsFromGMT: 0)!)
                == UICivilDate.minimum)
        #expect(UICivilDate("2026-03-08")!.adding(days: 1) == UICivilDate("2026-03-09"))
        #expect(UICivilDate("2026-11-01")!.adding(days: 1) == UICivilDate("2026-11-02"))
    }
    @Test func monthNavigationClampsDayAndStopsAtSupportedBounds() {
        var state = UICalendarState(start: UICivilDate("2026-01-31"), today: today)
        state.shiftMonth(1)
        #expect(
            state.focused == UICivilDate("2026-02-28") && state.start == UICivilDate("2026-01-31"))
        #expect(UICalendarMonth(UICivilDate("2024-02-01")!).last.day == 29)
        #expect(UICalendarMonth(.minimum).shifted(Int.min).index == 0)
        #expect(UICalendarMonth(.maximum).shifted(Int.max).index == UICalendarMonth.lastIndex)
    }
    @Test func rangeDraftCompletionPresetsAndClearHaveExplicitState() {
        var state = UICalendarState(
            mode: .range, start: UICivilDate("2026-11-01"), end: UICivilDate("2026-11-07"),
            today: today)
        let first = state.select(UICivilDate("2026-11-20")!)
        #expect(!first && state.pickingEnd && state.end == nil)
        state.preview = UICivilDate("2026-11-10")
        #expect(state.highlighted == (UICivilDate("2026-11-10")!...UICivilDate("2026-11-20")!))
        let second = state.select(UICivilDate("2026-11-10")!)
        #expect(
            second && !state.pickingEnd && state.start == UICivilDate("2026-11-10")
                && state.end == UICivilDate("2026-11-20"))
        state.preset(7)
        #expect(state.start == UICivilDate("2026-11-03") && state.end == today)
        state.preset(nil)
        #expect(state.start == UICivilDate("2026-11-01") && state.end == UICivilDate("2026-11-30"))
        state.clear()
        #expect(state.start == nil && state.end == nil && !state.pickingEnd)
    }
    @Test func localeWeekStartAndMovingMonthsKeepDayTargetsInsideTheirGrid() {
        let state = UICalendarState(today: today), rect = Rect(20, 54, 322, 348),
            grid = UICalendarLayout(in: rect).grid
        var sunday = DisplayList(width: 362, height: 420), monday = sunday, moving = sunday
        UICalendar.draw(
            state, in: rect, locale: Locale(identifier: "en_US"), firstWeekday: 1,
            dayAction: .calendarDay, controlAction: .calendarControl, into: &sunday)
        UICalendar.draw(
            state, in: rect, locale: Locale(identifier: "en_GB"), firstWeekday: 2,
            dayAction: .calendarDay, controlAction: .calendarControl, into: &monday)
        let a = sunday.hits.first { $0.value == "2026-11-01" }!,
            b = monday.hits.first { $0.value == "2026-11-01" }!
        #expect(a.rect.x == 22 && b.rect.x == 298)
        #expect(sunday.hits.filter { $0.action == .calendarDay }.count == 30)
        #expect(
            sunday.hits.contains {
                $0.action == .feedbackStatus && $0.value == "Arrow keys move · Enter selects"
            })
        UICalendar.draw(
            state, in: rect, monthPosition: Double(state.month.index) + 0.5, firstWeekday: 1,
            dayAction: .calendarDay, controlAction: .calendarControl, into: &moving)
        #expect(!moving.hits.contains { $0.action == .calendarDay })
        #expect(
            sunday.hits.filter { $0.action == .calendarDay }.allSatisfy { grid.contains($0.rect) })
    }
    @Test func calendarCommandsKeepStableIDsAndTypedPresetRanges() {
        let commands: [UICalendarControl] =
            [.previous, .next, .today, .clear, .day]
            + UICalendarPreset.allCases.map(UICalendarControl.preset)
        #expect(
            commands.map(\.id) == [
                "calendar.previous", "calendar.next", "calendar.today", "calendar.clear",
                "calendar.day",
                "calendar.preset.7", "calendar.preset.14", "calendar.preset.30",
                "calendar.preset.month",
            ])
        #expect(Set(commands.map(\.id)).count == commands.count)
        for command in commands { #expect(UICalendarControl(id: command.id) == command) }
        #expect(UICalendarControl(id: "calendar.preset.unknown") == nil)
        #expect(UICalendarControl(id: "calendar.preset.31") == nil)

        let expected: [(UICalendarPreset, String, String)] = [
            (.last7Days, "2026-11-03", "2026-11-09"),
            (.last14Days, "2026-10-27", "2026-11-09"),
            (.last30Days, "2026-10-11", "2026-11-09"),
            (.thisMonth, "2026-11-01", "2026-11-30"),
        ]
        for (preset, start, end) in expected {
            var state = UICalendarState(mode: .range, today: today)
            preset.apply(to: &state)
            #expect(state.start == UICivilDate(start))
            #expect(state.end == UICivilDate(end))
            #expect(!state.pickingEnd)
        }
    }
    @Test func timeSlotsAreQuarterHourlyAndInvalidEncodedValuesAreRejected() throws {
        #expect(
            UITimeOfDay.slots.count == 96 && UITimeOfDay.slots.first?.label == "00:00"
                && UITimeOfDay.slots.last?.label == "23:45")
        #expect(UITimeOfDay(minutes: 577).nearestSlot == 38)
        #expect(
            UITimeOfDay(minutes: -100).minutes == 0 && UITimeOfDay(minutes: Int.max).minutes == 1439
        )
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(UITimeOfDay.self, from: Data("{\"minutes\":1500}".utf8))
        }
    }
}
