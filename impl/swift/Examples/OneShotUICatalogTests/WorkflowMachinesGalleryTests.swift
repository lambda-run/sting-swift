import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct WorkflowMachinesGalleryTests {
    private func prepare(
        _ state: inout UILibraryWorkflowMachinesState, width: Double = 940, at time: Double = 0,
        reduced: Bool = false, available: Bool = true
    ) -> Rect {
        _ = state.measure(width: width, viewportWidth: 1000, at: time)
        let r = Rect(20, 0, width, state.height)
        state.prepare(
            in: r, viewport: Rect(0, 0, 1000, 1200), at: time, available: available,
            reducedMotion: reduced)
        return r
    }
    @Test func sourceFixtureFireSelectionAndStablePreparedDrawing() throws {
        var s = UILibraryWorkflowMachinesState()
        let r = prepare(&s)
        #expect(
            UILibraryWorkflowMachinesState.cardIndex == 170
                && UILibraryWorkflowMachinesState.id == "diagrams.workflows")
        #expect(
            s.model.graph.ids == ["feature", "purchase", "regression", "intake", "smoke", "audit"])
        let height = s.height, canvas = s.model.layout.width, revision = s.model.layoutRevision
        let acceptedMutation1 = s.activate("diagrams.workflows.fire", at: 0)
        #expect(acceptedMutation1)
        #expect(s.model.engine.jobs.first?.type == "feature")
        for frame in 1...120 { _ = prepare(&s, at: Double(frame) / 30) }
        #expect(s.model.engine.clock > 0 && !s.model.logs.isEmpty)
        let acceptedMutation2 = s.activate("diagrams.workflows.machine.purchase", at: 4)
        #expect(acceptedMutation2)
        #expect(
            s.model.layout.width == canvas && s.height == height
                && s.model.layoutRevision == revision)
        let acceptedMutation3 =
            s.focusedID == nil && s.takeEffects() == [.focus("diagrams.workflows.machine.purchase")]
        #expect(acceptedMutation3)
        var a = DisplayList(width: 1000, height: 1200), b = a
        s.draw(in: r, into: &a)
        s.draw(in: r, into: &b)
        #expect(try canonicalTestJSON(a) == canonicalTestJSON(b))
        #expect(
            a.hits.contains { $0.value == "diagrams.workflows.fire" }
                && a.hits.contains { $0.accessibility.label == "Purchase statechart" })
    }
    @Test func nativeWheelRemainderActualFocusAndCopiedWindowIsolation() {
        var a = UILibraryWorkflowMachinesState()
        _ = prepare(&a, width: 330)
        var b = a
        let acceptedMutation4 = b.activate("diagrams.workflows.fire", at: 0)
        #expect(acceptedMutation4)
        #expect(a.model.engine.jobs.isEmpty && b.model.engine.jobs.count == 1)
        let escaped = b.model.engine
        escaped.fire("audit")
        #expect(b.model.engine.queue.isEmpty)
        let p = b.chartViewport, before = b.model.layoutRevision
        let result = b.scrollResult(by: 37, horizontal: 10000, x: p.x + 3, y: p.y + 3, at: 0)
        #expect(
            result.remainderVertical == 37 && result.consumedVertical == 0
                && result.remainderHorizontal > 0 && result.handled)
        #expect(b.model.layoutRevision == before && a.model.horizontalOffset == 0)
        b.focus("diagrams.workflows.chart", at: 0)
        #expect(b.focusedID == "diagrams.workflows.chart")
        let acceptedMutation5 = b.key("Home", focused: "diagrams.workflows.chart", at: 0)
        #expect(acceptedMutation5)
        #expect(b.model.horizontalOffset == 0)
        _ = prepare(&b, width: 330, at: 1, reduced: true)
        #expect(b.model.dots.isEmpty && b.isAnimating)
        let clock = b.model.engine.clock
        _ = prepare(&b, width: 330, at: 2, available: false)
        #expect(!b.isAnimating && b.nextDeadline == nil)
        _ = prepare(&b, width: 330, at: 100)
        #expect(b.model.engine.clock == clock)
        b.unmount(at: 101)
        let acceptedMutation6 =
            !b.activate("diagrams.workflows.fire", at: 102) && b.nextDeadline == nil
        #expect(acceptedMutation6)
    }
    @Test func emptyGraphUsesGenericWrapperAndHasNoFireTarget() throws {
        var s = try UILibraryWorkflowMachinesState(graph: .init())
        let r = prepare(&s, width: 330, reduced: true)
        let acceptedMutation7 =
            s.model.graph.ids.isEmpty && !s.isAnimating
            && !s.activate("diagrams.workflows.fire", at: 0)
        #expect(acceptedMutation7)
        var list = DisplayList(width: 400, height: 1200)
        s.draw(in: r, into: &list)
        #expect(
            list.hits.contains { $0.accessibility.label == "Workflow statechart (no workflows)" })
        #expect(!list.hits.contains { $0.value == "diagrams.workflows.fire" })
    }
    @Test func wrapperDrawSamplesFiniteNodeAndQueuePosesWithStableMetrics() throws {
        var s = try UILibraryWorkflowMachinesState(
            graph: UIWorkflowMachinesExamples.agentWorkflows, order: [],
            options: .init(maxJobs: 0, speed: 1, lap: (0, 0)))
        let r = prepare(&s), height = s.height, revision = s.model.layoutRevision
        func commands(_ s: UILibraryWorkflowMachinesState) -> DisplayList {
            var list = DisplayList(width: 1000, height: 1200)
            s.draw(in: r, into: &list)
            return list
        }
        func nodeOpacity(_ list: DisplayList) -> Double? {
            list.commands.compactMap {
                if case .styledText(_, let runs, _, _) = $0, runs.first?.text == "doc.changed" {
                    return runs.first?.ink.a
                }
                return nil
            }.first
        }
        #expect(nodeOpacity(commands(s)) == 0 && s.nextDeadline != nil)
        _ = prepare(&s, at: 0.12)
        #expect((nodeOpacity(commands(s)) ?? 0) > 0)
        _ = prepare(&s, at: 0.7)
        #expect(nodeOpacity(commands(s)) == 1 && !s.isAnimating && s.nextDeadline == nil)
        s.updateEngine { $0.enqueue(event: "request.received", from: "research", cause: .intake) }
        _ = prepare(&s, at: 0.7)
        let first = try #require(
            commands(s).commands.compactMap {
                if case .centerText(let r, "request.received", _, let ink, _) = $0 {
                    return (r, ink)
                }
                return nil
            }.first)
        _ = prepare(&s, at: 0.82)
        let pop = try #require(
            commands(s).commands.compactMap {
                if case .centerText(let r, "request.received", _, let ink, _) = $0 {
                    return (r, ink)
                }
                return nil
            }.first)
        #expect(first.1.a == 0 && pop.1.a == 1 && pop.0.width > first.0.width)
        #expect(
            s.height == height && s.model.layoutRevision == revision
                && commands(s).commands.count < 1800)
        _ = prepare(&s, at: 0.83, available: false)
        #expect(!s.isAnimating && s.nextDeadline == nil)
        _ = prepare(&s, at: 100, reduced: true)
        #expect(s.model.motion.queue(s.model.engine.queue[0].id) == .init())
    }
    @Test func narrowWrapperRoutesPickerAndQueueWithoutChangingChartOrParentScroll() throws {
        var state = UILibraryWorkflowMachinesState()
        let body = prepare(&state, width: 390, reduced: true), original = state
        let p = state.pickerViewport, revision = state.model.layoutRevision, height = state.height
        #expect(state.scrollArea(x: p.x + 2, y: p.y + 2) == .picker)
        let picker = state.scrollResult(by: 29, horizontal: 10000, x: p.x + 2, y: p.y + 2, at: 0)
        #expect(
            picker.consumedHorizontal == state.maximumPickerOffset
                && picker.remainderHorizontal + picker.consumedHorizontal == 10000
                && picker.remainderVertical == 29)
        #expect(original.pickerHorizontalOffset == 0 && state.model.horizontalOffset == 0)
        var list = DisplayList(width: 1000, height: 1200)
        state.draw(in: body, into: &list)
        let last = try #require(list.hits.first { $0.value == "diagrams.workflows.machine.audit" })
        #expect(last.rect.width > 0 && state.pickerViewport.contains(last.rect))
        let picked = state.activate(last.value, at: 0)
        #expect(picked && state.model.selected == "audit")
        state.updateEngine { engine in
            engine.maxJobs = 0
            for n in 0..<8 {
                engine.enqueue(event: "request.received.\(n)", from: "research", cause: .intake)
            }
        }
        _ = prepare(&state, width: 390, reduced: true)
        let q = state.queueViewport
        #expect(state.scrollArea(x: q.x + 2, y: q.y + 2) == .queue)
        let queue = state.scrollResult(by: -17, horizontal: 10000, x: q.x + 2, y: q.y + 2, at: 0)
        #expect(
            queue.consumedHorizontal == state.maximumQueueOffset
                && queue.remainderHorizontal + queue.consumedHorizontal == 10000
                && queue.remainderVertical == -17)
        #expect(
            state.model.horizontalOffset == 0
                && state.pickerHorizontalOffset == state.maximumPickerOffset)
        #expect(state.model.layoutRevision == revision && state.height == height)
        #expect(state.scrollArea(x: body.x + body.width + 2, y: p.y + 2) == nil)
    }
}
