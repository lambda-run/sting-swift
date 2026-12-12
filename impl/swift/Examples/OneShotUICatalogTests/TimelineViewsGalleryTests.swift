import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// CPU-only controller and command-generation coverage; no native windows or OS input.
struct TimelineViewsGalleryTests {
    @Test func zeroSizedTimelineContentNeverSchedulesFeedbackFrames() {
        for tab in UILibraryTimelineViews.Tab.allCases {
            var owner = UILibraryTimelineViews()
            let rect = Rect(0, 0, 900, 100)
            ready(&owner, in: rect, reduced: false)
            activate(tab, owner: &owner, in: rect)
            ready(&owner, in: rect, reduced: false)
            let prefix = tab == .linkedChart ? "linked.journal" : tab.rawValue
            _ = owner.action("timeline.views." + prefix + ".tag.event.0", in: rect, at: 1)
            ready(&owner, in: rect, at: 1, reduced: false)
            #expect(
                owner.geometry(in: rect).content.height == 0 && !owner.isAnimating
                    && owner.nextDeadline == nil)
        }
    }
    @Test func visibleLaneAndJournalSelectionDrivesFiniteFramesAndHiddenViewsSettle() {
        for tab in [UILibraryTimelineViews.Tab.lanes, .journal, .linkedChart] {
            var owner = UILibraryTimelineViews()
            let rect = body()
            ready(&owner, in: rect, reduced: false)
            activate(tab, owner: &owner, in: rect)
            ready(&owner, in: rect, reduced: false)
            let prefix = tab == .linkedChart ? "linked.journal" : tab.rawValue
            _ = owner.action("timeline.views." + prefix + ".tag.event.0", in: rect, at: 1)
            ready(&owner, in: rect, at: 1, reduced: false)
            #expect(owner.isAnimating && owner.nextDeadline != nil)
            ready(&owner, in: rect, at: 1.075, reduced: false)
            #expect(owner.isAnimating)
            ready(&owner, in: rect, at: 2, reduced: false)
            #expect(!owner.isAnimating)
            _ = owner.action("timeline.views." + prefix + ".tag.event.1", in: rect, at: 3)
            ready(&owner, in: rect, at: 3, reduced: false)
            #expect(owner.isAnimating)
            owner.prepare(in: rect, at: 3.01, visible: false)
            #expect(!owner.isAnimating && owner.nextDeadline == nil)
            ready(&owner, in: rect, at: 100, reduced: false)
            #expect(!owner.isAnimating)
        }
    }
    @Test func compactLinkedChartAnnotationsLeaveRoomForTheHeading() {
        var owner = UILibraryTimelineViews()
        let rect = body(300)
        ready(&owner, in: rect)
        activate(.linkedChart, owner: &owner, in: rect)
        ready(&owner, in: rect)
        var list = DisplayList(width: 340, height: 500)
        owner.draw(in: rect, into: &list)
        let chart = owner.linkedChart.geometry(in: owner.geometry(in: rect).content).chart
        let markers = list.hits.filter { $0.value.hasPrefix("timeline.views.chart.tag.") }
        #expect(markers.count == owner.tags.count)
        #expect(
            markers.allSatisfy {
                $0.rect.y >= chart.y + 20 && $0.rect.y + $0.rect.height <= chart.y + chart.height
            })
    }
    @Test func copiedTimelineOwnersStayIndependentWithoutGrowingRootStackStorage() {
        var first = UILibraryState(), second = first
        let rect = body()
        ready(&first.timelineViews, in: rect)
        ready(&second.timelineViews, in: rect)
        _ = first.timelineViews.action("timeline.views.tab.journal", in: rect, at: 0)
        _ = first.timelineViews.action("timeline.views.journal.delete.event.3", in: rect, at: 0)
        #expect(!first.timelineViews.tags.contains { $0.id == "event.3" })
        #expect(
            second.timelineViews.tags.contains { $0.id == "event.3" }
                && second.timelineViews.tab == .lanes)
        #expect(MemoryLayout<UILibraryState>.size <= 28 * 1024)
    }
    @Test func dottedTagIDsKeepActionButtonsAndActionArrowKeysDoNotMoveRows() {
        let tags = [
            UITimeTag("release.tag.one", at: 0, kind: "custom", label: "One"),
            .init("second", at: 1, kind: "custom", label: "Two"),
        ]
        var owner = UILibraryTimelineViews(tags: tags, kinds: [], start: 0, end: 2)
        let rect = body()
        ready(&owner, in: rect)
        activate(.journal, owner: &owner, in: rect)
        _ = owner.action("timeline.views.journal.tag.release.tag.one", in: rect, at: 0)
        var list = DisplayList(width: 1000, height: 800)
        owner.draw(in: rect, into: &list)
        let candidates = owner.navigationCandidates(hits: list.hits)
        #expect(candidates.contains { $0.value == "timeline.views.journal.edit.release.tag.one" })
        #expect(!candidates.contains { $0.value == "timeline.views.journal.tag.release.tag.one" })
        let focused = owner.journal.focusedID, active = owner.link.activeID
        _ = owner.key(.down, focused: "timeline.views.journal.edit.release.tag.one", in: rect)
        #expect(owner.journal.focusedID == focused && owner.link.activeID == active)
    }
    @Test func unavailableTimelineRetainsPaintWithoutAcceptingInput() {
        var owner = UILibraryTimelineViews()
        let rect = body()
        ready(&owner, in: rect)
        owner.prepare(in: rect, at: 1, visible: false)
        var list = DisplayList(width: 1000, height: 800)
        owner.draw(in: rect, into: &list)
        #expect(!list.commands.isEmpty && list.hits.isEmpty && !owner.isAnimating)
        let before = owner.tags.count
        _ = owner.action("timeline.views.journal.delete.event.3", in: rect, at: 1)
        #expect(owner.tags.count == before)
    }
    private func body(_ width: Double = 900) -> Rect {
        Rect(20, 30, width, UILibraryTimelineViews.height(width: width))
    }
    private func ready(
        _ owner: inout UILibraryTimelineViews, in rect: Rect, at time: Double = 0,
        reduced: Bool = true
    ) {
        owner.prepare(in: rect, at: time, visible: true, reducedMotion: reduced)
    }
    private func activate(
        _ tab: UILibraryTimelineViews.Tab, owner: inout UILibraryTimelineViews, in rect: Rect,
        at time: Double = 0
    ) {
        _ = owner.action("timeline.views.tab." + tab.rawValue, in: rect, at: time)
    }
    @Test func customDataDrivesEverySurfaceAndDrawingIsPureAtBothLayouts() throws {
        let kinds = [
            UITimeTagKind("alarm", "Alarm", "!", .danger), .init("task", "Task", "T", .accent),
        ]
        let tags = [
            UITimeTag("custom.span", at: 0, end: 100, kind: "task", label: "Custom task"),
            .init("custom.pin", at: 25, kind: "alarm", label: "Custom alarm"),
        ]
        for width in [300.0, 900] {
            var owner = UILibraryTimelineViews(
                tags: tags, kinds: kinds, start: 0, end: 100, stateIDs: ["custom.span"])
            let rect = body(width)
            ready(&owner, in: rect)
            for tab in UILibraryTimelineViews.Tab.allCases {
                activate(tab, owner: &owner, in: rect)
                ready(&owner, in: rect)
                let before = owner.link.activeID, scroll = owner.journal.scroll,
                    time = owner.lastTime
                var list = DisplayList(width: width + 40, height: rect.height + 60)
                owner.draw(in: rect, focused: owner.contentFocusID, into: &list)
                #expect(list.hits.filter { $0.accessibility.role == .tab }.count == 4)
                #expect(list.hits.contains { $0.value.contains("custom.") })
                #expect(UIDrawingLayer.inspect(list.commands) != nil)
                _ = try JSONEncoder().encode(list)
                #expect(
                    owner.link.activeID == before && owner.journal.scroll == scroll
                        && owner.lastTime == time)
                if tab == .linkedChart {
                    let geometry = owner.linkedChart.geometry(in: owner.geometry(in: rect).content)
                    #expect(geometry.stacked == (width < 640))
                    #expect(geometry.journal.height == (width < 640 ? 100 : 220))
                    #expect(
                        list.hits.contains { $0.value == "timeline.views.chart.tag.custom.pin" })
                }
            }
        }
    }
    @Test func tabsShareSelectionAndArrowRoutesRetainGroupFocus() {
        var owner = UILibraryTimelineViews()
        let rect = body()
        ready(&owner, in: rect)
        #expect(
            owner.action("timeline.views.lanes.tag.event.0", in: rect, at: 0)
                == .selected("event.0"))
        let oldTab = owner.selectedTabID
        _ = owner.key(.right, focused: oldTab, in: rect)
        #expect(owner.tab == .ribbon && owner.link.activeID == "event.0")
        owner.focusChanged(from: oldTab, to: owner.selectedTabID)
        #expect(owner.link.activeID == "event.0")
        _ = owner.key(.home, focused: "timeline.views.ribbon", in: rect)
        #expect(owner.link.activeID != nil && owner.link.source == .focus)
        activate(.journal, owner: &owner, in: rect)
        let active = owner.link.activeID
        _ = owner.key(.right, focused: "timeline.views.journal", in: rect)
        #expect(owner.link.activeID == active)
        _ = owner.key(.end, focused: "timeline.views.journal", in: rect)
        #expect(owner.link.activeID == "event.19" && owner.journal.scroll > 0)
        owner.focusChanged(from: "timeline.views.journal", to: "outside")
        #expect(owner.link.activeID == nil)
    }
    @Test func chartMarksAndChartKeysFollowTheSameArbitraryJournalTags() {
        var owner = UILibraryTimelineViews()
        let rect = body()
        ready(&owner, in: rect)
        activate(.linkedChart, owner: &owner, in: rect)
        #expect(
            owner.action("timeline.views.chart.tag.event.19", in: rect, at: 0)
                == .selected("event.19"))
        #expect(
            owner.linkedChart.link.activeID == "event.19" && owner.linkedChart.journal.scroll > 0)
        #expect(
            owner.focusTarget(after: "timeline.views.chart.tag.event.19") == "timeline.views.chart")
        _ = owner.key(.left, focused: "timeline.views.chart", in: rect)
        #expect(owner.link.activeID == "event.18")
        #expect(owner.linkedChart.link.activeID == "event.18")
        activate(.lanes, owner: &owner, in: rect)
        #expect(owner.link.activeID == "event.18")
    }
    @Test func deletionAndUndoBelongToHostAndSynchronizeAllFourSurfaces() {
        var owner = UILibraryTimelineViews()
        let rect = body()
        ready(&owner, in: rect)
        activate(.journal, owner: &owner, in: rect)
        let original = owner.tags.map(\.id)
        #expect(
            owner.action("timeline.views.journal.edit.event.3", in: rect, at: 0) == .edit("event.3")
        )
        #expect(owner.feedback.contains("Edit") && owner.tags.map(\.id) == original)
        _ = owner.action("timeline.views.journal.tag.event.3", in: rect, at: 0)
        #expect(
            owner.action("timeline.views.journal.delete.event.3", in: rect, at: 0)
                == .deleted("event.3"))
        #expect(
            owner.canUndo && owner.tags.count == original.count - 1 && owner.link.activeID == nil)
        #expect(!owner.lanes.tags.contains { $0.id == "event.3" })
        #expect(!owner.ribbon.pins.contains { $0.id == "event.3" })
        #expect(!owner.journal.tags.contains { $0.id == "event.3" })
        #expect(!owner.linkedChart.journal.tags.contains { $0.id == "event.3" })
        _ = owner.action("timeline.views.undo", in: rect, at: 0)
        #expect(!owner.canUndo && owner.tags.map(\.id) == original)
        #expect(owner.link.activeID == "event.3" && owner.linkedChart.link.activeID == "event.3")
        activate(.linkedChart, owner: &owner, in: rect)
        #expect(
            owner.action("timeline.views.linked.journal.delete.phase.plan", in: rect, at: 0)
                == .deleted("phase.plan"))
        #expect(!owner.ribbon.states.contains { $0.id == "phase.plan" })
    }
    @Test func realWheelRoutesReturnExactRemaindersAndDoNotUndoScrollDuringPrepare() {
        var owner = UILibraryTimelineViews()
        let rect = body()
        ready(&owner, in: rect)
        let content = owner.geometry(in: rect).content,
            laneMax = owner.lanes.layout(in: content).maxScroll
        #expect(laneMax > 0)
        #expect(
            owner.scroll(by: 1000, atX: content.x + 10, y: content.y + 10, in: rect) == 1000
                - laneMax)
        ready(&owner, in: rect, at: 1)
        #expect(owner.lanes.scroll == laneMax)
        #expect(
            owner.scroll(by: -1000, atX: content.x + 10, y: content.y + 10, in: rect) == -1000
                + laneMax)
        activate(.journal, owner: &owner, in: rect, at: 1)
        let journalMax = owner.journal.layout(in: content).maxScroll
        #expect(
            owner.scroll(by: 2000, atX: content.x + 10, y: content.y + 10, in: rect) == 2000
                - journalMax)
        ready(&owner, in: rect, at: 2)
        #expect(owner.journal.scroll == journalMax)
        #expect(owner.scroll(by: 17.25, atX: rect.x - 1, y: content.y, in: rect) == 17.25)
        activate(.linkedChart, owner: &owner, in: rect, at: 2)
        let g = owner.linkedChart.geometry(in: content),
            maxScroll = owner.linkedChart.journal.layout(in: g.journal).maxScroll
        #expect(
            owner.scroll(by: 2000, atX: g.journal.x + 10, y: g.journal.y + 10, in: rect) == 2000
                - maxScroll)
        #expect(owner.scroll(by: 3.5, atX: g.chart.x + 10, y: g.chart.y + 10, in: rect) == 3.5)
        ready(&owner, in: rect, at: 3)
        #expect(owner.linkedChart.journal.scroll == maxScroll)
    }
    @Test func stationaryPointerDoesNotOverrideKeyboardAndLeaveClearsOnlyHover() {
        var owner = UILibraryTimelineViews()
        let rect = body()
        ready(&owner, in: rect)
        owner.hover("timeline.views.lanes.tag.event.0", x: 100, y: 100)
        #expect(owner.link.activeID == "event.0" && owner.link.source == .hover)
        _ = owner.key(.right, focused: "timeline.views.lanes", in: rect)
        let keyboardID = owner.link.activeID
        owner.hover("timeline.views.lanes.tag.event.0", x: 100, y: 100)
        #expect(owner.link.activeID == keyboardID)
        owner.hover("timeline.views.lanes.tag.event.0", x: 102, y: 100)
        #expect(owner.link.activeID == "event.0" && owner.link.source == .hover)
        owner.pointerLeave()
        #expect(owner.link.activeID == nil)
        _ = owner.action("timeline.views.lanes.tag.event.1", in: rect, at: 0)
        owner.pointerLeave()
        #expect(owner.link.activeID == "event.1")
        owner.clearOutside()
        #expect(owner.link.activeID == nil)
    }
    @Test func ribbonHasFiniteDemandAndHidingOrReducedMotionSettlesImmediately() {
        var owner = UILibraryTimelineViews()
        let rect = body()
        ready(&owner, in: rect, reduced: false)
        activate(.ribbon, owner: &owner, in: rect)
        ready(&owner, in: rect, at: 1, reduced: false)
        _ = owner.action("timeline.views.ribbon.tag.event.0", in: rect, at: 1)
        ready(&owner, in: rect, at: 1.01, reduced: false)
        #expect(owner.isAnimating)
        ready(&owner, in: rect, at: 2, reduced: false)
        #expect(!owner.isAnimating && owner.nextDeadline == nil)
        _ = owner.action("timeline.views.ribbon.tag.event.1", in: rect, at: 2)
        ready(&owner, in: rect, at: 2.01, reduced: false)
        owner.prepare(in: rect, at: 2.02, visible: false, reducedMotion: false)
        #expect(!owner.isAnimating && !owner.ribbon.isAnimating)
        ready(&owner, in: rect, at: 3, reduced: true)
        #expect(!owner.isAnimating && owner.nextDeadline == nil)
    }
    @Test func card177HasItsOwnFullRowAndCard109KeepsItsStableOwner() throws {
        #expect(
            UILibrary.componentCount >= 178 && UILibrary.componentTitles[177] == "Timeline views")
        #expect(UILibrary.componentTitles[109] == "Tags over time")
        #expect(
            UILibrary.navigationGroups.first { $0.id == "diagrams" }?.items.contains {
                $0.target == 177
            } == true)
        for width in [390.0, 920, 1280] {
            let card = UILibrary.card(177, width: width)
            #expect(card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
            #expect(card.height == UILibrary.timelineViewsCardHeight(width: width))
            #expect(
                (0..<UILibrary.componentCount).filter {
                    UILibrary.card($0, width: width).y == card.y
                } == [177])
            #expect(
                UILibrary.timelineViewsBody(width: width)
                    == Rect(card.x + 20, card.y + 84, card.width - 40, card.height - 104))
        }
        #expect(Set(UILibrary.componentOrder) == Set(0..<UILibrary.componentCount))
    }
}
