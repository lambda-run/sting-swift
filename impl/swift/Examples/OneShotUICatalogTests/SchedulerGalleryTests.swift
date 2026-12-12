import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct SchedulerGalleryTests {
    @Test func exactCurrentWeekFixtureAndSeededOtherWeeksMoveWithInjectedToday() {
        let today = UILibrarySchedulerFixture.today,
            events = UILibrarySchedulerFixture.events(today: today),
            week = today.addingDays(-today.weekdayMonday)!
        #expect(
            events.prefix(8).map(\.title) == [
                "Standup", "Design review", "Customer interviews", "1:1 with Bea",
                "Sprint planning", "Pricing workshop", "Demo day", "Hike",
            ])
        #expect(events.prefix(8).map(\.start) == [9, 13, 10, 9.5, 14, 11, 15, 10])
        #expect(events.prefix(8).map(\.duration) == [1, 1.5, 2, 0.75, 1, 1.25, 1, 1.5])
        #expect(
            events[0].date == week
                && events[0].attendees == ["Alex Lee", "Bea Kim", "Chris Moe", "Dana Ng"])
        #expect(
            events[4].attendees == UILibrarySchedulerFixture.people
                && events[6].attendees == ["Alex Lee", "Dana Ng", "Eli Park", "Bea Kim"])
        #expect(events.enumerated().allSatisfy { $0.element.id == "e\($0.offset)" })
        #expect(events.count >= 114 && events.count <= 273)
        #expect(events.dropFirst(8).allSatisfy { $0.date < week || $0.date >= week.addingDays(7)! })
        let shifted = UILibrarySchedulerFixture.events(today: today.addingDays(7)!)
        #expect(shifted.count == events.count)
        #expect(
            zip(events, shifted).allSatisfy {
                $0.0.date.addingDays(7) == $0.1.date && $0.0.title == $0.1.title
                    && $0.0.attendees == $0.1.attendees
            })
    }
    @Test func wrapperMeasuresWrappedCaptionAndNativeControlsAtNarrowAndWideWidths() {
        for width in [294.0, 980] {
            var state = UILibrarySchedulerState()
            let measured = state.measure(width: width, viewportWidth: width + 40),
                body = Rect(20, 20, width, measured), viewport = Rect(0, 0, width + 40, 1800)
            state.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
            var list = DisplayList(width: width + 40, height: 1800)
            state.draw(in: body, into: &list)
            #expect(state.descriptionLines.joined() == UILibrarySchedulerFixture.caption)
            #expect(
                state.contentBounds(in: body).y >= body.y + 44 + Double(
                    state.descriptionLines.count) * 16 + 16)
            #expect(list.hits.contains { $0.value == "layout.scheduler.today" })
            #expect(
                list.hits.filter { $0.accessibility.role == .radio }.count == (width < 640 ? 5 : 4))
            #expect(state.model.view == (width < 640 ? .threeDay : .week))
            #expect(state.id(for: .event("e0")) == "layout.scheduler.event.e0")
            let repeatHeight = state.measure(width: width, viewportWidth: width + 40)
            #expect(repeatHeight == state.height)
        }
    }
    @Test func actualWrapperPointerCreatesNativeEditorAndOnlyDraftCancellationDeletes() throws {
        var state = UILibrarySchedulerState()
        let day = state.activate("layout.scheduler.view.day", at: 0)
        let height = state.measure(width: 980, viewportWidth: 1280),
            body = Rect(20, 20, 980, height), viewport = Rect(0, 0, 1280, 1600)
        state.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        let column = try #require(state.model.layout?.columns.first), x = column.x + 15,
            y = column.y + (9 - state.model.startHour) * state.model.hourHeight
        let before = state.model.events.count,
            down = state.pointerDown(
                "layout.scheduler.grid." + UILibrarySchedulerFixture.today.id, x: x, y: y, in: body,
                at: 1)
        state.pointerUp(x: x, y: y, in: body, at: 1)
        state.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        let editor = try #require(state.editor), nativeID = try #require(state.editorID)
        #expect(
            day && down && state.model.events.count == before + 1 && state.editorFieldRect != nil)
        #expect(nativeID == "layout.scheduler.editor." + editor.id)
        var native = DisplayList(width: 1280, height: 1600)
        state.draw(in: body, nativeInputs: [nativeID], into: &native)
        #expect(
            !native.commands.contains {
                if case .text(_, let text, _, _, _) = $0 { return text == "Event title" }
                return false
            })
        let input = state.editTitle("Ship plan", at: 1)
        state.commit(at: 1)
        #expect(input && state.model.events.last?.title == "Ship plan" && state.editor == nil)
        let denied = state.begin(eventID: "e0", at: 1)
        #expect(!denied)
        let effects = state.takeEffects()
        #expect(
            effects.contains {
                if case .toast(let title, _) = $0 { return title == "Event created" }
                return false
            })
    }
    @Test func schedulerDrawIsFiniteBalancedAndRepeatedDrawingIsStable() throws {
        var state = UILibrarySchedulerState()
        let height = state.measure(width: 350, viewportWidth: 390),
            body = Rect(20, 20, 350, height), viewport = Rect(0, 0, 390, 1600)
        state.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        let revision = state.metricRevision
        var a = DisplayList(width: 390, height: 1600), b = DisplayList(width: 390, height: 1600)
        state.draw(in: body, into: &a)
        state.draw(in: body, into: &b)
        #expect(try canonicalTestJSON(a) == canonicalTestJSON(b))
        #expect(state.metricRevision == revision)
        var depth = 0
        for command in a.commands {
            switch command {
            case .clip, .clipRounded: depth += 1
            case .unclip:
                depth -= 1
                #expect(depth >= 0)
            default: break
            }
        }
        #expect(depth == 0)
    }
    @Test func viewRadioAndLayeredPointerRecordsKeepOneSelectedNavigationStop() {
        var state = UILibrarySchedulerState()
        let height = state.measure(width: 350, viewportWidth: 390), body = Rect(20, 20, 350, height)
        state.prepare(in: body, viewport: Rect(0, 0, 390, 1600), at: 1, reducedMotion: true)
        var list = DisplayList(width: 390, height: 1600)
        state.draw(in: body, into: &list)
        let navigation = state.navigationCandidates(hits: list.hits)
        #expect(list.hits.filter { $0.accessibility.role == .radio }.count == 5)
        #expect(
            navigation.filter { $0.value.hasPrefix("layout.scheduler.view.") }.map(\.value) == [
                "layout.scheduler.view.3day"
            ])
        #expect(navigation.allSatisfy { $0.accessibility.hidden != true })
    }
}
