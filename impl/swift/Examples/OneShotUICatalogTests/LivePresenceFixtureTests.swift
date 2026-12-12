import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct LivePresenceFixtureTests {
    let viewport = Rect(0, 0, 600, 1000)
    @Test func SourcePeopleCoordinatesDocumentAndNotificationsAreExact() {
        let p = UILibraryLivePresenceState()
        #expect(p.model.me?.name == "Alex Lee" && p.model.label == "Q4 planning")
        #expect(p.model.cursors.map(\.name) == ["Bea Kim", "Chris Moe", "Dana Ng"])
        #expect(p.model.cursors.map(\.key) == p.model.cursors.map(\.name))
        #expect(
            zip(p.model.cursors.map(\.x), [0.08, 0.28, 0.48]).allSatisfy { abs($0 - $1) < 1e-9 })
        #expect(zip(p.model.cursors.map(\.y), [0.2, 0.35, 0.5]).allSatisfy { abs($0 - $1) < 1e-9 })
        #expect(
            p.bell.unread == 2
                && p.bell.items.map(\.plainTitle) == [
                    "Bea mentioned you", "Deploy finished", "Dana joined Q4 planning",
                ])
        #expect(
            p.bell.items[0].body.map(\.text).joined() == "“@alex can you review the deck?”"
                && p.bell.items[2].read)
    }
    @Test func IntrinsicMeasureDoesNotReadTimeOrPauseDemoAndKeepsHeaderCanvasExtent() {
        var p = UILibraryLivePresenceState()
        let height = p.measure(width: 320, viewportWidth: 360), body = Rect(20, 10, 320, height)
        p.prepare(in: body, viewport: viewport, at: 0)
        let deadline = p.nextDeadline, random = p.randomDrawCount, clock = p.model.lastTime,
            metric = p.metricRevision, sdk = p.model.metricRevision
        for _ in 0..<50 { _ = p.measure(width: 320, viewportWidth: 360) }
        #expect(
            p.nextDeadline == deadline && p.randomDrawCount == random && p.model.lastTime == clock
                && p.metricRevision == metric && p.model.metricRevision == sdk)
        #expect(body.contains(p.canvasBounds(in: body)!) && p.canvasBounds(in: body)!.height == 200)
        #expect(p.canvasBounds(in: body)!.y - p.triggerBounds(in: body)!.y == 44)
        #expect(p.canvasBounds(in: body)!.y + 200 + 20 == body.y + p.contentHeight)
    }
    @Test func SeededIndependentSchedulesOnlyRunVisibleNormalMotionWithNoCatchup() {
        var p = UILibraryLivePresenceState(seed: 17), q = UILibraryLivePresenceState(seed: 17)
        let h = p.measure(width: 520, viewportWidth: 600), body = Rect(20, 0, 520, h)
        q.measure(width: 520, viewportWidth: 600)
        p.prepare(in: body, viewport: viewport, at: 0)
        q.prepare(in: body, viewport: viewport, at: 0)
        #expect(p.nextDeadline! >= 1 && p.nextDeadline! < 3.5 && p.randomDrawCount == 3)
        p.prepare(in: body, viewport: viewport, at: 4)
        q.prepare(in: body, viewport: viewport, at: 4)
        #expect(
            p.model.cursors == q.model.cursors && p.randomDrawCount == q.randomDrawCount
                && p.model.cursors.allSatisfy {
                    $0.x >= 0.04 && $0.x < 0.8 && $0.y >= 0.1 && $0.y < 0.82
                })
        let targets = p.model.cursors
        p.prepare(in: Rect(20, -3000, 520, h), viewport: viewport, at: 5)
        let draws = p.randomDrawCount
        p.prepare(in: Rect(20, -3000, 520, h), viewport: viewport, at: 100)
        #expect(
            p.nextDeadline == nil && !p.isAnimating && p.randomDrawCount == draws
                && p.model.cursors == targets)
        p.prepare(in: body, viewport: viewport, at: 100)
        #expect(p.model.cursors == targets && p.nextDeadline! >= 101)
        p.prepare(in: body, viewport: viewport, at: 101, reducedMotion: true)
        let reduced = p.randomDrawCount
        p.prepare(in: body, viewport: viewport, at: 300, reducedMotion: true)
        #expect(p.randomDrawCount == reduced && p.nextDeadline == nil && !p.isAnimating)
        let callbacks = p.takeCursorEffects()
        #expect(callbacks.isEmpty)
    }
    @Test func CanvasPointerIsInjectedInLocalCoordinatesAndDoesNotAlterDemoTargets() {
        var p = UILibraryLivePresenceState()
        let h = p.measure(width: 400, viewportWidth: 600), body = Rect(20, 40, 400, h)
        p.prepare(in: body, viewport: viewport, at: 0)
        let canvas = p.canvasBounds(in: body)!, targets = p.model.cursors
        let moved = p.pointer(.init(canvas.x + 100, canvas.y + 50), in: body, down: true),
            effects = p.takeCursorEffects()
        #expect(moved && effects == [.cursorMoved(.init(0.25, 0.25))] && p.model.cursors == targets)
        let outside = p.pointer(.init(body.x, body.y), in: body)
        #expect(!outside)
        p.pointerLeave(kind: .touch)
        let touch = p.takeCursorEffects()
        #expect(touch.isEmpty)
        p.pointerLeave(kind: .mouse)
        let mouse = p.takeCursorEffects()
        #expect(mouse == [.cursorMoved(nil)])
    }
    @Test func PresenceBellReadActionsStayLocalAndOverlayEscapesCardClip() {
        var p = UILibraryLivePresenceState()
        let h = p.measure(width: 320, viewportWidth: 600), body = Rect(20, 40, 320, h)
        p.prepare(in: body, viewport: viewport, at: 0)
        let opened = p.activate(UILibraryLivePresenceState.bellID + ".trigger", at: 0)
        p.prepare(in: body, viewport: viewport, at: 0.5)
        let all = p.activate(UILibraryLivePresenceState.bellID + ".all", at: 0.5)
        p.prepare(in: body, viewport: viewport, at: 1)
        var inline = DisplayList(width: 600, height: 1000),
            overlay = DisplayList(width: 600, height: 1000)
        p.draw(in: body, into: &inline)
        p.drawOverlay(viewport: viewport, into: &overlay)
        #expect(opened && all && p.bell.unread == 0 && p.bell.isOpen)
        #expect(
            !inline.hits.contains { $0.value.contains(".item.") }
                && overlay.hits.filter { $0.value.contains(".item.") }.count == 3)
        #expect(
            overlay.hits.allSatisfy { viewport.contains($0.rect) }
                && overlay.commands.contains {
                    if case .backdrop = $0 { return true }
                    return false
                })
        let real = p.takeCursorEffects()
        #expect(real.isEmpty)
    }
    @Test func StandaloneSourceRichTitlesAndOnlyUserSimulateAddsCappedSeededNotes() {
        var n = UILibraryNotificationsState(seed: 7), q = n
        #expect(
            n.bell.items.map(\.plainTitle) == [
                "Bea Kim commented on Homepage hero", "Chris Moe assigned you Pricing page",
                "Dana Ng shared Q4 research",
            ])
        #expect(
            n.bell.items.allSatisfy { !$0.read } && n.bell.items[0].title[0].style?.bold == true
                && n.bell.items[0].title[2].style?.bold == true)
        let h = n.measure(width: 320, viewportWidth: 600), body = Rect(20, 0, 320, h)
        q.measure(width: 320, viewportWidth: 600)
        n.prepare(in: body, viewport: viewport, at: 0)
        q.prepare(in: body, viewport: viewport, at: 0)
        for i in 0..<5 {
            let a = n.activate(UILibraryNotificationsState.id + ".simulate", at: Double(i)),
                b = q.activate(UILibraryNotificationsState.id + ".simulate", at: Double(i))
            #expect(a && b)
        }
        #expect(
            n.bell.items.count == 5 && n.bell.items == q.bell.items
                && Set(n.bell.items.map(\.id)).count == 5 && n.bell.items[0].time == "now")
        let titles = Set([
            "Eli Park mentioned you in Launch plan", "Alex Lee approved Brand refresh",
            "Bea Kim replied to Copy review",
        ])
        #expect(n.bell.items.allSatisfy { titles.contains($0.plainTitle) })
    }
    @Test func RepeatedHiddenDrawHasStableMetricsAndNoScheduledWorkOrCallbacks() {
        var p = UILibraryLivePresenceState(), n = UILibraryNotificationsState()
        let ph = p.measure(width: 320, viewportWidth: 600),
            nh = n.measure(width: 320, viewportWidth: 600), pb = Rect(20, -3000, 320, ph),
            nb = Rect(20, -4000, 320, nh)
        p.prepare(in: pb, viewport: viewport, at: 0)
        n.prepare(in: nb, viewport: viewport, at: 0)
        let pm = p.metricRevision, nm = n.metricRevision, pg = p.model.geometryRevision
        for i in 1...20 {
            p.prepare(in: pb, viewport: viewport, at: Double(i))
            n.prepare(in: nb, viewport: viewport, at: Double(i))
            var list = DisplayList(width: 600, height: 1000)
            p.draw(in: pb, into: &list)
            n.draw(in: nb, into: &list)
        }
        let unknown = p.activate("wrong.trigger", at: 20),
            hidden = n.activate(UILibraryNotificationsState.id + ".simulate", at: 20)
        #expect(
            !unknown && !hidden && p.metricRevision == pm && n.metricRevision == nm
                && p.model.geometryRevision == pg && p.randomDrawCount == 0)
        #expect(p.nextDeadline == nil && n.nextDeadline == nil && !p.isAnimating && !n.isAnimating)
    }
    @Test func LosingOwnerDismissesOnlyItsPopupWithoutFocusStealing() {
        var n = UILibraryNotificationsState()
        let h = n.measure(width: 320, viewportWidth: 600), body = Rect(20, 0, 320, h)
        n.prepare(in: body, viewport: viewport, at: 0)
        let opened = n.activate(UILibraryNotificationsState.id + ".trigger", at: 0)
        _ = n.takeEffects()
        n.prepare(in: body, viewport: viewport, at: 1, available: false)
        let effects = n.takeEffects()
        #expect(
            opened && !n.bell.isOpen && !n.bell.mounted && !n.isAnimating
                && effects.allSatisfy {
                    if case .focus = $0 { return false }
                    return true
                })
    }
    @Test func FuturePointerOrBellActionRejectsStalePreparationWithoutConsumingDemoWork() {
        var pointer = UILibraryLivePresenceState(seed: 17),
            bell = UILibraryLivePresenceState(seed: 17)
        let h = pointer.measure(width: 400, viewportWidth: 600), body = Rect(20, 0, 400, h)
        pointer.prepare(in: body, viewport: viewport, at: 0)
        bell.prepare(in: body, viewport: viewport, at: 0)
        let canvas = pointer.canvasBounds(in: body)!
        let moved = pointer.pointer(.init(canvas.x + 100, canvas.y + 50), in: body, at: 10)
        let opened = bell.activate(UILibraryLivePresenceState.bellID + ".trigger", at: 10)
        let pointerDraws = pointer.randomDrawCount, pointerDeadline = pointer.nextDeadline,
            pointerTargets = pointer.model.cursors
        let bellDraws = bell.randomDrawCount, bellDeadline = bell.nextDeadline,
            bellTargets = bell.model.cursors
        pointer.prepare(in: body, viewport: viewport, at: 5)
        bell.prepare(in: body, viewport: viewport, at: 5)
        #expect(moved && opened && pointer.model.lastTime == 10 && bell.bell.lastTime == 10)
        #expect(
            pointer.randomDrawCount == pointerDraws && pointer.nextDeadline == pointerDeadline
                && pointer.model.cursors == pointerTargets)
        #expect(
            bell.randomDrawCount == bellDraws && bell.nextDeadline == bellDeadline
                && bell.model.cursors == bellTargets)
        #expect(pointer.bell.lastTime == 0 && bell.model.lastTime == 0)
    }
}
