import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Authored source fixture checks only; no native field, app, window or GPU.
struct ZonedDateTimeCatalogTests {
    @Test func fullKickoffFixtureContainsControlledValueAndThreeSourceReadouts() {
        var state = UILibraryZonedDateTimeState()
        state.prepare(width: 294, viewportWidth: 390, at: 0, reducedMotion: true)
        #expect(state.model.controlled && state.model.timeZoneControlled)
        #expect(
            state.model.value == "2026-11-12T09:30:00+01:00"
                && state.model.timeZone == "Europe/Zurich")
        #expect(
            state.readouts.count == 3 && state.readouts[0].hasPrefix("Thu 08:30 ")
                && state.readouts[1].hasPrefix("Thu 03:30 ")
                && state.readouts[2].hasPrefix("Thu 17:30 "))
        var list = DisplayList(width: 334, height: 800)
        state.draw(
            in: Rect(20, 0, 294, state.contentHeight), nativeEditors: false, nativeZoneInput: false,
            into: &list)
        let captions = list.commands.compactMap { command -> String? in
            if case .text(_, let text, _, _, _) = command { return text }
            return nil
        }
        #expect(
            captions.contains("Kick-off call") && captions.contains("Value")
                && captions.contains("London") && captions.contains("New York")
                && captions.contains("Tokyo"))
        #expect(
            !list.commands.contains {
                if case .backdrop = $0 { return true }
                return false
            })
    }
    @Test func responsiveSourceFieldAndZoneAsideUsePreparedBodyCoordinates() throws {
        var narrow = UILibraryZonedDateTimeState(), wide = UILibraryZonedDateTimeState()
        narrow.prepare(width: 294, viewportWidth: 390, at: 0, reducedMotion: true)
        wide.prepare(width: 900, viewportWidth: 1280, at: 0, reducedMotion: true)
        let nBody = Rect(20, 80, 294, narrow.contentHeight),
            wBody = Rect(260, 80, 900, wide.contentHeight)
        let n = try #require(narrow.model.layout(in: narrow.pickerBounds(in: nBody))),
            w = try #require(wide.model.layout(in: wide.pickerBounds(in: wBody)))
        #expect(
            n.field.x == 20 && n.zone.x == 20 && n.zone.width == 294
                && n.zone.y == n.field.y + n.field.height + 8)
        #expect(
            w.field.x == 260 && w.zone.width == 250 && w.zone.x == w.field.x + w.field.width + 8
                && w.zone.y == w.field.y)
        #expect(
            narrow.contentHeight > wide.contentHeight,
            "Wrapped source copy and stacked controls must contribute to intrinsic height")
    }
    @Test func controlledFixtureConsumesZoneAndISOCallbacksWhilePreservingWall() {
        var state = UILibraryZonedDateTimeState()
        state.perform(at: 0) { $0.changeZone("America/New_York", at: 0) }
        state.prepare(width: 900, viewportWidth: 1280, at: 0, reducedMotion: true)
        #expect(
            state.model.timeZone == "America/New_York"
                && state.model.value == "2026-11-12T09:30:00-05:00")
        #expect(state.model.wall?.hour == 9 && state.model.wall?.minute == 30)
        #expect(
            state.readouts[0].hasPrefix("Thu 14:30 ") && state.readouts[1].hasPrefix("Thu 09:30 ")
                && state.readouts[2].hasPrefix("Thu 23:30 "))
    }
    @Test func popupRetainsCalendarTimeDoneOutsideCardWithoutChangingIntrinsicHeight() throws {
        var state = UILibraryZonedDateTimeState()
        state.prepare(width: 900, viewportWidth: 1280, at: 0, reducedMotion: true)
        let initialHeight = state.contentHeight
        state.perform(at: 0) { $0.setOpen(true, at: 0) }
        state.prepare(width: 900, viewportWidth: 1280, at: 0.2, reducedMotion: true)
        let body = Rect(260, 170, 900, state.contentHeight), viewport = Rect(0, 164, 1280, 800)
        let preparedPopup = state.preparePopup(in: body, viewport: viewport)
        let popup = try #require(preparedPopup)
        var list = DisplayList(width: 1280, height: 964)
        list.commands.append(.clip(Rect(body.x - 20, body.y, body.width + 40, body.height)))
        state.draw(in: body, nativeEditors: true, nativeZoneInput: true, into: &list)
        list.commands.append(.unclip)
        let first = list.commands.count
        state.drawPopup(in: body, viewport: viewport, nativeTimeEditors: false, into: &list)
        #expect(
            state.contentHeight == initialHeight
                && popup.bounds.y + popup.bounds.height > body.y + body.height)
        #expect(
            list.commands.dropFirst(first).contains {
                if case .backdrop = $0 { return true }
                return false
            })
        #expect(
            list.hits.contains {
                $0.value == "inputs.zoned.done" && $0.rect.y > body.y + body.height
            })
        #expect(list.hits.contains { $0.value == "inputs.zoned.time.minute" })
    }
    @Test func actualTodayInjectionDoesNotReplaceAuthoredKickoffSelection() {
        let today = UICalendarDate(year: 2027, month: 1, day: 2)!,
            state = UILibraryZonedDateTimeState(today: today)
        #expect(state.model.calendar.today == today && state.model.segments.seed.date == today)
        #expect(
            state.model.value == "2026-11-12T09:30:00+01:00"
                && state.model.calendar.selected == UICalendarDate(year: 2026, month: 11, day: 12))
    }

    @Test func sourceControlledFixtureRetainsIncompleteTypedSegmentsOnNullCallback() {
        var state = UILibraryZonedDateTimeState()
        state.perform(at: 0) { _ = $0.editField(at: 0) { $0.key(.delete, in: .day, at: 0) } }
        #expect(
            state.model.value == nil && state.model.segments.values.day == nil
                && state.model.segments.values.month == 11 && state.model.segments.values.hour == 9)
    }

}
