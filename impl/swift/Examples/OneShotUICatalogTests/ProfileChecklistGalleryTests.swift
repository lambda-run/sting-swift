import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct ProfileChecklistGalleryTests {
    private func profile(_ width: Double = 600) -> (UILibraryProfileState, Rect) {
        var state = UILibraryProfileState()
        let h = state.measure(width: width, viewportWidth: width + 40), body = Rect(20, 0, width, h)
        state.prepare(in: body, viewport: Rect(0, 0, width + 40, 2000), at: 1)
        return (state, body)
    }
    private func checklist(_ width: Double = 300) -> (UILibraryChecklistState, Rect) {
        var state = UILibraryChecklistState()
        let h = state.measure(width: width, viewportWidth: width + 40), body = Rect(20, 0, width, h)
        state.prepare(in: body, viewport: Rect(0, 0, width + 40, 2000), at: 1)
        return (state, body)
    }
    @Test func profileFixtureContentAndMeasurementStaySeparateFromClockAndEffects() {
        var state = UILibraryProfileState()
        let height = state.measure(width: 600, viewportWidth: 1280), revision = state.metricRevision
        #expect(
            height > 300 && state.lastTime == 0 && state.model.lastTime == 0 && !state.isAnimating)
        #expect(
            state.model.name == "Alex Lee" && state.model.pro && state.model.count == 12849
                && state.model.following == 312 && state.model.projects == 48)
        #expect(state.model.tabs.map(\.id) == ["posts", "projects", "about"])
        for _ in 0..<10 { _ = state.measure(width: 600, viewportWidth: 1280) }
        let effects = state.takeEffects()
        #expect(state.metricRevision == revision && effects.isEmpty)
    }
    @Test func profileMessageRequestsSourceInfoToastAndFollowChangesOnlyState() {
        var (state, _) = profile()
        let message = state.activate("pages.profile.message", at: 2),
            messageEffects = state.takeEffects()
        #expect(
            message
                && messageEffects == [
                    .message,
                    .toast(title: "Message Alex", description: "Opens a conversation in the inbox"),
                ])
        let follow = state.activate("pages.profile.follow", at: 3),
            followEffects = state.takeEffects()
        #expect(follow && state.model.count == 12850 && followEffects == [.followChange(true)])
    }
    @Test func profileSnapshotCopiesDoNotShareFollowOrPanelOwnership() {
        let (original, _) = profile()
        var copy = original
        let follow = copy.activate("pages.profile.follow", at: 2),
            tab = copy.activate("pages.profile.tab.about", at: 2)
        #expect(follow && tab && copy.model.on && copy.model.mountedPanelIDs == ["about"])
        #expect(!original.model.on && original.model.mountedPanelIDs == ["posts"])
    }
    @Test func profileOnlySelectedTabIsAKeyboardStopWhileArrowNavigationSelects() {
        var (state, body) = profile()
        var list = DisplayList(width: 640, height: 1000)
        state.draw(in: body, into: &list)
        let candidates = state.navigationCandidates(hits: list.hits),
            tabs = candidates.filter { $0.value.hasPrefix("pages.profile.tab.") }
        #expect(tabs.map(\.value) == ["pages.profile.tab.posts"])
        let arrow = state.key("ArrowRight", focused: "pages.profile.tab.posts", at: 2)
        #expect(arrow && state.model.navigation.selectedID == "projects")
    }
    @Test func checklistFixtureMatchesFiveSourceTasksAndStartsAtFortyPercent() {
        var state = UILibraryChecklistState()
        let height = state.measure(width: 300, viewportWidth: 1000), revision = state.metricRevision
        #expect(height > 300 && state.lastTime == 0 && !state.isAnimating)
        #expect(
            state.model.tasks.map(\.id) == ["workspace", "invite", "data", "dashboard", "alerts"])
        #expect(
            state.model.tasks.map(\.estimate) == ["~1 min", "~1 min", "~3 min", "~5 min", "~2 min"])
        #expect(state.model.done == ["workspace", "invite"] && state.model.percentage == 40)
        let same = state.measure(width: 300, viewportWidth: 1000), effects = state.takeEffects()
        #expect(same == height && state.metricRevision == revision && effects.isEmpty)
    }
    @Test func checklistCompletionRequestsExactlyTheDefaultSourceToast() {
        var (state, _) = checklist()
        let data = state.activate("pages.checklist.task.2", at: 2),
            dashboard = state.key(" ", focused: "pages.checklist.task.3", at: 3),
            before = state.takeEffects()
        #expect(data && dashboard && before.count == 2)
        let alerts = state.key("Enter", focused: "pages.checklist.task.4", at: 4),
            effects = state.takeEffects()
        #expect(alerts && state.model.percentage == 100 && state.model.all)
        #expect(
            effects == [
                .change(["workspace", "invite", "data", "dashboard", "alerts"]), .complete,
                .toast(title: "Setup complete", description: "You’re ready to go"),
            ])
    }
    @Test func hiddenAndInvalidClockActionsDoNotMutateEitherFixture() {
        var (p, pbody) = profile()
        var (c, cbody) = checklist()
        p.prepare(in: pbody, viewport: Rect(0, 3000, 640, 500), at: 2)
        c.prepare(in: cbody, viewport: Rect(0, 3000, 340, 500), at: 2)
        let hiddenP = p.activate("pages.profile.follow", at: 3),
            hiddenC = c.activate("pages.checklist.task.2", at: 3)
        #expect(!hiddenP && !hiddenC && !p.isAnimating && !c.isAnimating)
        p.prepare(in: pbody, viewport: Rect(0, 0, 640, 1000), at: 4)
        c.prepare(in: cbody, viewport: Rect(0, 0, 340, 1000), at: 4)
        let staleP = p.activate("pages.profile.follow", at: 3),
            nanC = c.activate("pages.checklist.task.2", at: .nan)
        #expect(!staleP && !nanC && !p.model.on && c.model.completedCount == 2)
    }
    @Test func responsiveMetricsAndHitRegionsAreStableAcrossUnchangedDraws() {
        for width in [254.0, 294, 390, 700, 1280] {
            let (p, pbody) = profile(width)
            let (c, cbody) = checklist(width)
            var first = DisplayList(width: width + 40, height: 2000),
                second = DisplayList(width: width + 40, height: 2000)
            p.draw(in: pbody, into: &first)
            p.draw(in: pbody, into: &second)
            #expect(
                first.commands.count == second.commands.count
                    && first.hits.map(\.rect) == second.hits.map(\.rect))
            var rows = DisplayList(width: width + 40, height: 2000)
            c.draw(in: cbody, into: &rows)
            #expect(rows.hits.filter { $0.accessibility.role == .checkbox }.count == 5)
            #expect(rows.hits.allSatisfy { cbody.contains($0.rect) })
            #expect(
                pbody.contains(p.contentBounds(in: pbody))
                    && cbody.contains(c.contentBounds(in: cbody)))
        }
    }
}
