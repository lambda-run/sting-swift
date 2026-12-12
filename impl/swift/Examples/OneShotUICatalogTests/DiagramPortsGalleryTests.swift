import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// CPU-only catalog/metadata integration. No native window or event is created.
struct DiagramPortsGalleryTests {
    private func viewport(_ width: Double, height: Double = 1200) -> Rect {
        Rect(0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
    }
    private func measured(_ width: Double, coarse: Bool = false) -> UILibraryState {
        var state = UILibraryState()
        state.diagramPorts.measure(
            .init(
                fullWidth: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
                viewport: viewport(width),
                at: 0,
                reducedMotion: true,
                coarse: coarse))
        return state
    }
    private func frames(_ state: UILibraryState, width: Double) -> (Rect, Rect) {
        UILibrary.withComponentHeights(state: state) {
            (UILibrary.card(124, width: width), UILibrary.card(125, width: width))
        }
    }
    private func bodies(_ state: UILibraryState, width: Double, scroll: Double = 0) -> [Int: Rect] {
        UILibrary.withComponentHeights(state: state) {
            UILibrary.diagramPortBodies(width: width, scroll: scroll)
        }
    }
    @Test func newFullRowsKeepPinnedMenuPositionsAndPhysicalOrderWithoutFixingTotalCount() throws {
        let diagrams = try #require(UILibrary.navigationGroups.first { $0.id == "diagrams" })
        let order = diagrams.items.map(\.target), gantt = try #require(order.firstIndex(of: 124)),
            flow = try #require(order.firstIndex(of: 125)),
            process = try #require(order.firstIndex(of: 73))
        #expect(gantt == 0 && order[gantt + 1] == 90 && flow == process + 1)
        #expect(
            UILibrary.componentTitles[124] == "Gantt"
                && UILibrary.componentTitles[125] == "Data flow")
        for width in [390.0, 768, 1280] {
            let state = measured(width)
            UILibrary.withComponentHeights(state: state) {
                let a = UILibrary.card(124, width: width), b = UILibrary.card(125, width: width)
                for index in [124, 125] {
                    let card = UILibrary.card(index, width: width)
                    #expect(
                        card.x == UILibrary.sidebarWidth(width) + UILibrary.inset
                            && card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
                    #expect(
                        (0..<UILibrary.componentCount).filter {
                            UILibrary.card($0, width: width).y == card.y
                        } == [index])
                }
                #expect(b.y >= a.y + a.height + UILibrary.cardGap)
                let physical = order.map { UILibrary.card($0, width: width) }
                for (left, right) in zip(physical, physical.dropFirst()) {
                    #expect(right.y >= left.y)
                }
                #expect(UILibrary.componentOrder.filter { order.contains($0) } == order)
            }
        }
    }
    @Test func intrinsicExtentsAndUnchangedHiddenRowsReuseActualGeometryAndMetricKeys() throws {
        for width in [390.0, 920, 1280] {
            var state = measured(width), currentBodies = bodies(measured(width), width: width)
            let a = try #require(currentBodies[124]), b = try #require(currentBodies[125])
            let
                gantt = try #require(
                    state.diagramPorts.gantt.model.layout(
                        in: state.diagramPorts.gantt.chartBounds(in: a))),
                flow = try #require(state.diagramPorts.dataFlow.layout(in: b))
            #expect(
                a.contains(gantt.bounds) && a.contains(gantt.chart) && b.contains(flow.bounds)
                    && flow.stats.allSatisfy { b.contains($0) })
            #expect(
                frames(state, width: width).0.height == state.diagramPorts.heights[124]
                    && frames(state, width: width).1.height == state.diagramPorts.heights[125])
            let keys = UILibrary.componentCardHeights(state: state),
                g = state.diagramPorts.gantt.model.layoutRevision,
                gm = state.diagramPorts.gantt.model.metricRevision,
                f = state.diagramPorts.dataFlow.model.geometryRevision,
                fm = state.diagramPorts.dataFlow.model.metricRevision
            for i in 1...20 {
                state.diagramPorts.measure(
                    .init(
                        fullWidth: a.width,
                        viewport: viewport(width),
                        at: Double(i),
                        reducedMotion: true))
                currentBodies = currentBodies.mapValues {
                    Rect($0.x, $0.y - 1, $0.width, $0.height)
                }
                state.diagramPorts.prepare(
                    .init(
                        bodies: currentBodies,
                        viewport: viewport(width),
                        at: Double(i),
                        available: false,
                        reducedMotion: true))
            }
            #expect(UILibrary.componentCardHeights(state: state) == keys)
            #expect(
                state.diagramPorts.gantt.model.layoutRevision == g
                    && state.diagramPorts.gantt.model.metricRevision == gm)
            #expect(
                state.diagramPorts.dataFlow.model.geometryRevision == f
                    && state.diagramPorts.dataFlow.model.metricRevision == fm)
            #expect(!state.diagramPorts.isAnimating && state.diagramPorts.nextDeadline == nil)
        }
    }
    @Test func numericAxEditsKeepOriginalSliderIdentityAndReachTheAuthoredSchedule() throws {
        var state = measured(920), list = DisplayList(width: 920, height: 1400)
        let body = try #require(bodies(state, width: 920)[124])
        state.diagramPorts.draw(124, in: body, into: &list)
        var edited = try #require(list.hits.first { $0.value == "diagrams.gantt.task.res" }),
            slider = try #require(edited.slider)
        edited.value = "2"
        slider = slider.setting(2)
        edited.slider = slider
        let originalID = try #require(edited.keyboardID),
            control = try #require(state.diagramPorts.gantt.model.control(for: originalID))
        #expect(
            originalID == "diagrams.gantt.task.res" && control == .task("res")
                && state.diagramPorts.gantt.model.control(for: edited.value) == nil)
        let effects = state.diagramPorts.gantt.perform(at: 0) { model in
            if case .task(let task) = control, let slot = model.schedule[task] {
                _ = model.moveTo(task, start: slider.value, duration: slot.duration, at: 0)
            }
        }
        #expect(
            state.diagramPorts.gantt.model.schedule["res"]?.start == 2
                && state.diagramPorts.gantt.model.schedule["wf"]?.start == 9)
        #expect(
            effects.contains {
                if case .scheduleChanged = $0 { return true }
                return false
            })
        var flowList = DisplayList(width: 920, height: 1400)
        state.diagramPorts.draw(
            125, in: try #require(bodies(state, width: 920)[125]), into: &flowList)
        var speed = try #require(flowList.hits.first { $0.value == "diagrams.dataflow.speed" })
        speed.value = "1.7"
        speed.slider = speed.slider?.setting(1.7)
        let transportedSpeed = try #require(speed.slider?.value)
        #expect(speed.keyboardID == "diagrams.dataflow.speed" && abs(transportedSpeed - 1.7) < 1e-9)
    }
    @Test func everyCoarseClippedDestinationHasAnIndependentKeyboardCopyAndFocusRevealsIt() throws {
        let width = 768.0
        var state = measured(width, coarse: true), list = DisplayList(width: width, height: 1400)
        let body = try #require(bodies(state, width: width)[125])
        state.diagramPorts.draw(125, in: body, into: &list)
        let raw = list.hits.filter { $0.value.hasPrefix("diagrams.dataflow.target.") }
        #expect(
            raw.count == 4
                && raw.allSatisfy {
                    $0.accessibility.only == true && $0.accessibility.hidden == false
                        && $0.accessibility.enabled == true
                })
        var unrelated = HitRegion(
            Rect(1, 2, 3, 4), .choose, "unrelated.native", accessibility: .init(hidden: true))
        unrelated.keyboardID = "native.anchor"
        list.hits.append(unrelated)
        let copies = state.diagramPorts.navigationCandidates(list.hits),
            targets = copies.filter { $0.value.hasPrefix("diagrams.dataflow.target.") }
        #expect(
            targets.count == 4
                && targets.allSatisfy { $0.acceptsInput && $0.accessibility.hidden == false })
        #expect(
            Set(targets.compactMap(\.keyboardID)).count == 4
                && list.hits.filter { $0.value.hasPrefix("diagrams.dataflow.target.") }.allSatisfy {
                    $0.accessibility.only == true
                })
        #expect(
            copies.last?.value == unrelated.value && copies.last?.keyboardID == unrelated.keyboardID
                && copies.last?.accessibility.hidden == true)
        state.diagramPorts.dataFlow.focus("diagrams.dataflow.target.3", at: 0)
        let
            rect = try #require(
                state.diagramPorts.dataFlow.nodeRect("diagrams.dataflow.target.3", in: body)),
            geometry = try #require(state.diagramPorts.dataFlow.layout(in: body))
        #expect(
            geometry.diagram.contains(rect) && state.diagramPorts.dataFlow.model.scrollOffset > 0)
    }
    @Test func phaseCollapseMovesFollowingRowsByThePresentedHeightAndNestedSnapshotsStayFrozen()
        throws
    {
        let width = 1280.0
        var state = measured(width)
        let index = try #require(UILibrary.componentOrder.firstIndex(of: 124)),
            following = UILibrary.componentOrder[index + 1]
        let initial = frames(state, width: width), scroll = initial.0.y - UILibrary.contentTop
        state.diagramPorts.prepare(
            .init(
                bodies: bodies(state, width: width, scroll: scroll),
                viewport: viewport(width),
                at: 0,
                reducedMotion: false))
        state.diagramPorts.measure(
            .init(
                fullWidth: initial.0.width - 40,
                viewport: viewport(width),
                at: 1,
                reducedMotion: false))
        let before = state, beforeFrames = frames(state, width: width)
        _ = state.diagramPorts.gantt.perform(at: 1) { $0.togglePhase("disc", at: 1) }
        state.diagramPorts.measure(
            .init(
                fullWidth: initial.0.width - 40,
                viewport: viewport(width),
                at: 1,
                reducedMotion: false))
        #expect(frames(state, width: width).0.height == beforeFrames.0.height)
        state.diagramPorts.measure(
            .init(
                fullWidth: initial.0.width - 40,
                viewport: viewport(width),
                at: 1.04,
                reducedMotion: false))
        let middle = frames(state, width: width)
        state.diagramPorts.measure(
            .init(
                fullWidth: initial.0.width - 40,
                viewport: viewport(width),
                at: 2,
                reducedMotion: false))
        let settled = frames(state, width: width), after = state
        #expect(
            middle.0.height < beforeFrames.0.height && middle.0.height > settled.0.height
                && abs(beforeFrames.0.height - settled.0.height - 76) < 0.001)
        let
            beforeNext = UILibrary.withComponentHeights(state: before) {
                UILibrary.card(following, width: width)
            },
            afterNext = UILibrary.withComponentHeights(state: after) {
                UILibrary.card(following, width: width)
            }
        #expect(
            abs(beforeNext.y - afterNext.y - 76) < 0.001
                && afterNext.y >= settled.0.y + settled.0.height + UILibrary.cardGap)
        #expect(abs(beforeFrames.1.y - settled.1.y - 76) < 0.001)
        UILibrary.withComponentHeights(state: before) {
            let frozen = UILibrary.card(125, width: width)
            UILibrary.withComponentHeights(state: after) {
                #expect(UILibrary.card(125, width: width) == settled.1)
            }
            #expect(UILibrary.card(125, width: width) == frozen)
        }
    }
    @Test func unknownAndBadSourceControlsLeaveModelsAndDrawingUntouched() {
        var state = measured(920), accepted = false
        let schedule = state.diagramPorts.gantt.model.schedule,
            speed = state.diagramPorts.dataFlow.model.speed
        let effects = state.diagramPorts.gantt.perform(at: 0) { model in
            accepted =
                model.activate(.phase("missing"), at: 0) || model.activate(.task("missing"), at: 0)
                || model.moveTo("res", start: .nan, duration: 5, at: 0)
        }
        let flow = state.diagramPorts.dataFlow.activate("diagrams.dataflow.target.900", at: 0),
            key = state.diagramPorts.dataFlow.key(.right, from: "unrelated.slider", at: 0)
        #expect(
            !accepted && !flow && !key && effects.isEmpty
                && state.diagramPorts.gantt.model.schedule == schedule
                && state.diagramPorts.dataFlow.model.speed == speed)
        #expect(
            state.diagramPorts.gantt.model.control(for: "diagrams.gantt.resize.unknown") == nil
                && state.diagramPorts.dataFlow.model.node(
                    for: "diagrams.dataflow.source.-1", id: UILibraryDataFlowState.id) == nil
        )
        var list = DisplayList(width: 920, height: 1200)
        state.diagramPorts.draw(-1, in: Rect(0, 0, 800, 900), into: &list)
        #expect(
            list.commands.isEmpty && list.hits.isEmpty && state.diagramPorts.nextDeadline == nil
                && !state.diagramPorts.isAnimating)
    }
    @Test func unavailableAggregateStopsParticleAndFiniteClocksAndReentryDoesNotCatchUp() throws {
        let width = 920.0
        var state = measured(width)
        let scroll = frames(state, width: width).1.y - UILibrary.contentTop,
            placed = bodies(state, width: width, scroll: scroll)
        state.diagramPorts.prepare(
            .init(
                bodies: placed,
                viewport: viewport(width),
                at: 0,
                reducedMotion: false))
        for i in 1...90 {
            state.diagramPorts.prepare(
                .init(
                    bodies: placed,
                    viewport: viewport(width),
                    at: Double(i) / 60,
                    reducedMotion: false))
        }
        #expect(!state.diagramPorts.dataFlow.model.particles.isEmpty)
        state.diagramPorts.prepare(
            .init(
                bodies: placed,
                viewport: viewport(width),
                at: 1.5,
                available: false,
                reducedMotion: false))
        let parts = state.diagramPorts.dataFlow.model.particles,
            steps = state.diagramPorts.dataFlow.model.simulationSteps,
            random = state.diagramPorts.dataFlow.model.randomDrawCount,
            stage = state.diagramPorts.dataFlow.model.stage
        for now in [2.0, 20, 100] {
            state.diagramPorts.prepare(
                .init(
                    bodies: placed,
                    viewport: viewport(width),
                    at: now,
                    available: false,
                    reducedMotion: false))
        }
        #expect(
            !state.diagramPorts.isAnimating && state.diagramPorts.nextDeadline == nil
                && state.diagramPorts.dataFlow.model.particles == parts
                && state.diagramPorts.dataFlow.model.simulationSteps == steps
                && state.diagramPorts.dataFlow.model.randomDrawCount == random
                && state.diagramPorts.dataFlow.model.stage == stage)
        state.diagramPorts.prepare(
            .init(
                bodies: placed,
                viewport: viewport(width),
                at: 100,
                reducedMotion: false))
        #expect(
            state.diagramPorts.dataFlow.model.particles == parts
                && state.diagramPorts.dataFlow.model.simulationSteps == steps
                && state.diagramPorts.nextDeadline == 101)
    }
    @Test func copiedAggregateMutationsPreserveOriginalOwnersAndCapturedGalleryHeights() throws {
        let width = 1280.0, readable = viewport(width)
        let originalState = measured(width), original = originalState.diagramPorts
        var copy = original
        _ = copy.gantt.perform(at: 0) { model in
            _ = model.moveTo("res", start: 2, duration: 5, at: 0)
            model.togglePhase("disc", at: 0)
        }
        let speedChanged = copy.dataFlow.setSpeed(2, at: 0)
        copy.rows.setSearch("fix")
        copy.measure(
            .init(
                fullWidth: UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40,
                viewport: readable,
                at: 0,
                reducedMotion: true))
        #expect(
            speedChanged && copy.gantt.model.schedule["res"]?.start == 2
                && !copy.gantt.model.isPhaseOpen("disc"))
        #expect(copy.dataFlow.model.speed == 2 && copy.rows.git?.model.query == "fix")
        #expect(
            original.gantt.model.schedule["res"]?.start == 0
                && original.gantt.model.isPhaseOpen("disc"))
        #expect(original.dataFlow.model.speed == 1 && original.rows.git?.model.query == "")
        #expect(
            originalState.diagramPorts.gantt.contentHeight == original.gantt.contentHeight
                && copy.gantt.contentHeight < original.gantt.contentHeight)
        var changedState = originalState
        changedState.diagramPorts = copy
        UILibrary.withComponentHeights(state: originalState) {
            let captured = UILibrary.card(124, width: width),
                following = UILibrary.card(125, width: width)
            UILibrary.withComponentHeights(state: changedState) {
                let changed = UILibrary.card(124, width: width),
                    moved = UILibrary.card(125, width: width)
                #expect(
                    changed.height == copy.gantt.contentHeight && changed.height < captured.height
                        && moved.y < following.y)
            }
            #expect(
                UILibrary.card(124, width: width) == captured
                    && UILibrary.card(125, width: width) == following)
        }
    }
    @Test func globalPointerTooltipEscapesTheCardButInheritsOnlyTheReadableViewportClip() throws {
        let width = 390.0, height = 1100.0, readable = viewport(width, height: height)
        var state = measured(width), presentation = UILibraryPresentation()
        presentation.reduceMotion = true
        let scroll = frames(state, width: width).0.y - UILibrary.contentTop
        state.diagramPorts.prepare(
            .init(
                bodies: bodies(state, width: width, scroll: scroll),
                viewport: readable,
                at: 0,
                reducedMotion: true))
        _ = state.diagramPorts.gantt.perform(at: 1) { $0.focus("res", at: 1) }
        state.diagramPorts.measure(
            .init(
                fullWidth: frames(state, width: width).0.width - 40,
                viewport: readable,
                at: 1,
                reducedMotion: true))
        let body = try #require(bodies(state, width: width, scroll: scroll)[124]),
            geometry = try #require(
                state.diagramPorts.gantt.model.layout(
                    in: state.diagramPorts.gantt.chartBounds(in: body))),
            bar = try #require(geometry.controls[.task("res")])
        _ = state.diagramPorts.gantt.perform(at: 1) {
            $0.hover("res", x: bar.x + 20, y: bar.y + bar.height / 2, at: 1)
        }
        state.diagramPorts.prepare(
            .init(
                bodies: bodies(state, width: width, scroll: scroll),
                viewport: readable,
                at: 1.3,
                reducedMotion: true))
        var overlay = DisplayList(width: width, height: height)
        state.diagramPorts.drawOverlays(viewport: readable, into: &overlay)
        let panel = try #require(
            overlay.commands.compactMap { command -> Rect? in
                if case .backdrop(let rect, _, _) = command { return rect }
                return nil
            }.first)
        let card = UILibrary.withComponentHeights(state: state) {
            UILibrary.card(124, width: width, scroll: scroll)
        }
        #expect(!card.contains(panel) && readable.contains(panel) && overlay.hits.isEmpty)
        let list = UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(
                state: state, width: width, height: height, scroll: scroll,
                presentation: presentation)
        }
        var clips = DisplayClipStack(viewport: Rect(0, 0, width, height)), found = false
        for command in list.commands {
            if case .backdrop(let rect, _, _) = command, rect == panel {
                #expect(clips.current == readable)
                found = true
            }
            clips.consume(command)
        }
        #expect(found)
    }
}
