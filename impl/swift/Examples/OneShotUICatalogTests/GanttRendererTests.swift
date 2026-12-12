import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct GanttRendererTests {
    @Test func launchPlanRetainsAllAuthoredTasksDependenciesOwnersAndCriticalTieOrder() {
        let state = UILibraryGanttState(), model = state.model
        #expect(model.phases.map(\.id) == ["disc", "des", "bld", "lch"])
        #expect(
            model.allTasks.map(\.id) == ["res", "int", "wf", "vd", "api", "fe", "qa", "docs", "go"])
        #expect(model.allTasks.map(\.progress) == [1, 1, 1, 0.6, 0.35, 0.1, 0, 0, 0])
        #expect(model.allTasks.map(\.duration) == [5, 6, 5, 8, 13, 10, 5, 6, 0])
        #expect(
            model.dependencies == UILibraryGanttState.dependencies
                && model.people == UILibraryGanttState.people)
        #expect(
            model.days == 42 && model.start.id == "2026-10-19" && model.today == 19
                && model.magnets == .init())
        #expect(
            model.criticalTaskIDs == ["int", "wf", "vd", "fe", "qa", "go"]
                && model.slack(of: "res") == 4)
        #expect(
            model.details("go") == "Go live\n26 Nov" && model.late == 0 && model.problems.isEmpty)
    }
    @Test func intrinsicMeasurementUsesPriorVisibilityAndActualPlacementStartsEntrance() throws {
        var state = UILibraryGanttState()
        state.measure(width: 900, viewportWidth: 1280, at: 0, reducedMotion: false)
        #expect(!state.model.visible && !state.isAnimating && state.contentHeight > 0)
        let body = Rect(260, 164, 900, state.contentHeight), viewport = Rect(0, 164, 1280, 1000)
        state.prepare(in: body, viewport: viewport, at: 0, reducedMotion: false)
        #expect(state.model.visible && state.isAnimating)
        state.measure(width: 900, viewportWidth: 1280, at: 0.1, reducedMotion: false)
        let geometry = try #require(state.model.layout(in: state.chartBounds(in: body))),
            first = geometry.rows.first {
                if case .task("res") = $0.kind { return true }
                return false
            }
        #expect((first?.entrance ?? 1) > 0 && (first?.entrance ?? 1) < 1)
        state.measure(width: 900, viewportWidth: 1280, at: 2, reducedMotion: false)
        #expect(!state.isAnimating)
    }
    @Test func narrowCoarseAndWideFixtureExtentsContainToolbarRowsAndActionableHits() throws {
        for viewportWidth in [294.0, 390, 640, 700, 768, 920, 1280] {
            for coarse in [false, true] {
                let width = max(1, viewportWidth - 96)
                var state = UILibraryGanttState()
                state.measure(
                    width: width, viewportWidth: viewportWidth, at: 0, reducedMotion: true,
                    coarse: coarse)
                _ = state.perform(at: 0) {
                    $0.toggle(.baseline, at: 0)
                    $0.toggle(.critical, at: 0)
                    $0.toggle(.workload, at: 0)
                }
                state.measure(
                    width: width, viewportWidth: viewportWidth, at: 0, reducedMotion: true,
                    coarse: coarse)
                let body = Rect(48, 80, width, state.contentHeight),
                    chart = state.chartBounds(in: body),
                    g = try #require(state.model.layout(in: chart))
                #expect(body.contains(g.bounds) && body.contains(g.chart) && g.rows.count == 19)
                #expect(g.toolbar.height >= 30 && g.header.height == 44)
                for control in UIGantt.Overlay.allCases {
                    let r = try #require(g.controls[.overlay(control)])
                    #expect(body.contains(r))
                }
                var list = DisplayList(width: viewportWidth, height: state.contentHeight + 80)
                state.draw(in: body, into: &list)
                for hit in list.hits
                where hit.acceptsInput && hit.rect.width > 0 && hit.rect.height > 0 {
                    #expect(body.contains(hit.rect))
                }
                #expect(
                    list.hits.filter { $0.slider != nil }.count == 9
                        && list.hits.filter { $0.value.hasPrefix("diagrams.gantt.phase.") }.count
                            == 4
                )
                #expect(
                    list.commands.contains {
                        if case .styledText(_, let runs, let size, _) = ($0) {
                            return size == 14 && runs.first?.text == "Gantt"
                                && runs.first?.style?.bold == true
                        }
                        return false
                    })
            }
        }
    }
    @Test func fixtureCollapseAndWorkloadReserveActualFiniteHeightWithoutResettingData() {
        var state = UILibraryGanttState()
        state.measure(width: 900, viewportWidth: 1280, at: 0, reducedMotion: false)
        let body = Rect(0, 0, 900, state.contentHeight)
        state.prepare(in: body, viewport: Rect(0, 0, 1280, 1400), at: 0, reducedMotion: false)
        state.measure(width: 900, viewportWidth: 1280, at: 2, reducedMotion: false)
        let original = state.contentHeight
        _ = state.perform(at: 2) { $0.toggle(.workload, at: 2) }
        state.measure(width: 900, viewportWidth: 1280, at: 2, reducedMotion: false)
        #expect(abs(state.contentHeight - original - 228) < 0.001)
        _ = state.perform(at: 2) { $0.togglePhase("disc", at: 2) }
        state.measure(width: 900, viewportWidth: 1280, at: 2, reducedMotion: false)
        #expect(abs(state.contentHeight - original - 228) < 0.001 && state.isAnimating)
        state.measure(width: 900, viewportWidth: 1280, at: 4, reducedMotion: false)
        #expect(abs(state.contentHeight - original - 228 + 76) < 0.001 && !state.isAnimating)
        #expect(state.model.schedule["go"]?.start == 38 && state.model.dependencies.count == 8)
    }
    @Test func revealedChartKeepsDragAliveAtPartialVisibilityAndReleasesOnlyOffscreen() throws {
        var state = UILibraryGanttState()
        state.measure(width: 900, viewportWidth: 1280, at: 0, reducedMotion: true)
        let body = Rect(260, 164, 900, state.contentHeight)
        state.prepare(in: body, viewport: Rect(0, 164, 1280, 1400), at: 0, reducedMotion: true)
        let geometry = try #require(state.model.layout(in: state.chartBounds(in: body))),
            bar = try #require(geometry.controls[.task("vd")])
        var captured = false
        _ = state.perform(at: 1) {
            captured = $0.pointerDown(task: "vd", x: bar.x + 2, y: bar.y + 2, at: 1)
        }
        #expect(captured && state.model.hasRevealed && state.model.isDragging)
        let partial = Rect(0, bar.y - 1, 1280, 22)
        #expect(geometry.chart.clipped(to: partial).height / geometry.chart.height < 0.3)
        state.prepare(in: body, viewport: partial, at: 1.1, reducedMotion: true)
        #expect(state.model.visible && state.model.isDragging)
        state.prepare(
            in: body, viewport: Rect(0, geometry.chart.y + geometry.chart.height + 100, 1280, 100),
            at: 1.2, reducedMotion: true)
        #expect(!state.model.visible && !state.model.isDragging && !state.isAnimating)
        let effects = state.perform(at: 1.2) { _ in }
        #expect(
            effects.contains {
                if case .capturePointer(false) = $0 { return true }
                return false
            })
    }
    @Test func globalTooltipUsesSourceDetailsAndEscapesInlineClipWithoutExtraTargets() {
        var state = UILibraryGanttState()
        state.measure(width: 294, viewportWidth: 390, at: 0, reducedMotion: true)
        let body = Rect(48, 164, 294, state.contentHeight), viewport = Rect(0, 164, 390, 1200)
        state.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        _ = state.perform(at: 1) { $0.hover("vd", x: 370, y: 500, touch: true, at: 1) }
        state.measure(width: 294, viewportWidth: 390, at: 1, reducedMotion: true)
        var list = DisplayList(width: 390, height: 1364)
        list.commands.append(.clip(body))
        state.draw(in: body, into: &list)
        list.commands.append(.unclip)
        let hitCount = list.hits.count, first = list.commands.count
        list.commands.append(.clip(viewport))
        state.drawOverlay(viewport: viewport, into: &list)
        list.commands.append(.unclip)
        var clips = DisplayClipStack(viewport: Rect(0, 0, 390, 1364)), found = false
        for command in list.commands {
            if case .backdrop = command {
                #expect(clips.current == viewport)
                found = true
            }
            clips.consume(command)
        }
        #expect(found && list.hits.count == hitCount)
        #expect(
            list.commands.dropFirst(first).contains {
                if case .text(_, let text, _, _, _) = $0 {
                    return text.contains("Visual design") || text.contains("60%")
                }
                return false
            })
        _ = state.perform(at: 2) { $0.unmount(at: 2) }
        #expect(!state.isAnimating && state.nextDeadline == nil && !state.model.hasTooltip)
    }
}
