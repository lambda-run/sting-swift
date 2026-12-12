import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct AgentRunGalleryTests {
    @Test func sourceAndViewControlsExposeAllThreeRecordedSourcesWithoutProviders() {
        var state = UILibraryAgentRunState()
        let width = 900.0, height = state.measure(width: width, viewportWidth: 1000, coarse: false),
            body = Rect(20, 30, width, height)
        state.prepare(in: body, viewport: Rect(0, 0, 1000, 2000), at: 1, reducedMotion: true)
        var list = DisplayList(width: 1000, height: 2000)
        state.draw(in: body, into: &list)
        #expect(state.source == .otel && state.mode == .waterfall && state.playback == .recorded)
        #expect(
            list.hits.filter { $0.accessibility.role == .radio }.map(\.value) == [
                "live-agent-run.source.otel", "live-agent-run.source.ai-sdk",
                "live-agent-run.source.langgraph",
            ])
        #expect(
            list.hits.filter { $0.accessibility.role == .tab }.map(\.value) == [
                "live-agent-run.view.waterfall", "live-agent-run.view.transit",
                "live-agent-run.view.lanes",
            ])
        #expect(
            list.hits.contains {
                $0.value == "live-agent-run.replay"
                    && $0.accessibility.label == "Replay as stream at twice speed"
            })
        #expect(list.hits.allSatisfy { body.contains($0.rect) })
        #expect(state.sourceBounds.y == body.y + 76 && state.panel.y == body.y + 168)
    }
    @Test func replayArrivalsAreRebasedAtTwoTimesSpeedAndFinishExactlyOnce() throws {
        var state = UILibraryAgentRunState()
        let began = state.beginReplay(at: 10), generation = state.generation
        #expect(began && state.playback == .streaming && state.run.status == .running)
        #expect(state.run.spans.count < state.recorded.spans.count)
        #expect(state.run.startedAt == 10000)
        let early = state.advanceReplay(at: 10.055, generation: generation)
        #expect(!early && state.run.spans.count == 1)
        let firstCall = state.advanceReplay(at: 10.060, generation: generation)
        #expect(firstCall && state.run.spans.contains { $0.kind == .llm })
        let complete = state.advanceReplay(at: 15.925, generation: generation)
        #expect(complete && state.playback == .replayed && state.run.status == .ok)
        #expect(state.run.spans.count == 12 && state.run.events.count == 5)
        #expect(state.run.totals().durationMs == 5925)
        #expect(state.run.totals().tokens == state.recorded.totals().tokens)
        let effects = state.takeEffects()
        #expect(
            effects.filter {
                if case .replayCompleted = $0 { return true }
                return false
            }.count == 1)
        let again = state.advanceReplay(at: 20, generation: generation)
        let secondEffects = state.takeEffects()
        #expect(
            !again
                && !secondEffects.contains {
                    if case .replayCompleted = $0 { return true }
                    return false
                })
    }
    @Test func sourceReplacementAndRepeatedReplayCancelOlderGeneration() {
        var state = UILibraryAgentRunState()
        let first = state.beginReplay(at: 1), old = state.generation
        let changed = state.setSource(.langgraph, at: 2), current = state.run
        let stale = state.advanceReplay(at: 100, generation: old)
        #expect(first && changed && !stale && state.run == current && state.playback == .recorded)
        let second = state.beginReplay(at: 3), secondGeneration = state.generation
        let third = state.beginReplay(at: 4), thirdGeneration = state.generation
        let oldTick = state.advanceReplay(at: 200, generation: secondGeneration)
        #expect(second && third && secondGeneration != thirdGeneration && !oldTick)
        #expect(
            state.run.name == "Trip planner" && state.run.startedAt == 4000
                && state.playback == .streaming)
    }
    @Test func viewChangesDoNotRestartReplayAndRetainSharedRunSelection() throws {
        var state = UILibraryAgentRunState()
        let selectedID = try #require(state.run.spans.first?.id)
        let selected = state.activate("live-agent-run.run.waterfall.row." + selectedID, at: 0)
        let transit = state.setView(.transit, at: 1), generation = state.generation, run = state.run
        #expect(selected && transit && state.view.selection == .span(selectedID))
        let lanes = state.setView(.lanes, at: 2)
        #expect(lanes && state.run == run && state.generation == generation)
        let replay = state.beginReplay(at: 3), active = state.generation
        let waterfall = state.setView(.waterfall, at: 4)
        #expect(replay && waterfall && state.generation == active && state.playback == .streaming)
    }
    @Test func hiddenAndReducedMotionReplayStillDeliversSourceEventsAtTheirDeadlines() {
        var state = UILibraryAgentRunState()
        let started = state.beginReplay(at: 1), body = Rect(20, 2000, 700, 1000),
            hiddenViewport = Rect(0, 0, 800, 600)
        state.prepare(
            in: body, viewport: hiddenViewport, at: 2, available: false, reducedMotion: true)
        #expect(
            started && !state.isAnimating && state.playback == .streaming
                && state.nextDeadline != nil)
        state.prepare(
            in: body, viewport: hiddenViewport, at: 20, available: false, reducedMotion: true)
        #expect(
            state.playback == .replayed && state.run.spans.count == 12
                && state.run.events.count == 5)
        #expect(state.nextDeadline == nil)
    }
    @Test func measureIsPureAndReplayKeepsRecordedHeightForEachSourceView() {
        var state = UILibraryAgentRunState()
        let first = state.measure(width: 390, viewportWidth: 430, coarse: true),
            generation = state.generation, time = state.lastTime
        for _ in 0..<30 {
            #expect(state.measure(width: 390, viewportWidth: 430, coarse: true) == first)
        }
        #expect(
            state.generation == generation && state.lastTime == time && state.playback == .recorded)
        let replay = state.beginReplay(at: 1)
        #expect(replay && state.measure(width: 390, viewportWidth: 430, coarse: true) == first)
        let body = Rect(20, 10, 390, first)
        state.prepare(
            in: body, viewport: Rect(0, 0, 430, 2000), at: 1, reducedMotion: true, coarse: true)
        #expect(
            state.sourceBounds.y >= body.y + 76 && state.viewBounds.y == state.sourceBounds.y + 88
                && state.panel.y == state.sourceBounds.y + 132)
        #expect(state.measure(width: .nan, viewportWidth: 430, coarse: true) == 0)
    }
    @Test func sourceAndViewKeyboardNavigationUsesRovingTargetsAndReservesEditingKeys() {
        var state = UILibraryAgentRunState()
        let source = state.key(.right, focused: "live-agent-run.sources", at: 0)
        #expect(source && state.source == .aiSDK)
        let sourceEnd = state.key(.end, focused: "live-agent-run.source.ai-sdk", at: 1)
        #expect(sourceEnd && state.source == .langgraph)
        let mode = state.key(.right, focused: "live-agent-run.views", at: 2)
        #expect(mode && state.mode == .transit)
        let reserved = state.key(.right, focused: "live-agent-run.views", at: 3, control: true)
        let editing = state.key(.right, focused: "live-agent-run.views", at: 3, isEditing: true)
        #expect(!reserved && !editing && state.mode == .transit)
    }
    @Test func oversizedNestedWheelPreservesRemainderAndMapWheelsChainToOuterPage() {
        var state = UILibraryAgentRunState()
        let changed = state.setSource(.langgraph, at: 0)
        let body = Rect(20, 0, 390, 640), viewport = Rect(0, 0, 430, 1500)
        state.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        let x = state.panel.x + 10, y = state.panel.y + 40
        let top = state.scrollResult(by: -100, atX: x, y: y, at: 1)
        #expect(changed && top.consumedVertical == 0 && top.remainderVertical == -100)
        let middle = state.scrollResult(by: 42, atX: x, y: y, at: 1)
        #expect(middle.consumedVertical == 42 && middle.remainderVertical == 0)
        let end = state.scrollResult(by: 10000, atX: x, y: y, at: 1)
        #expect(
            end.consumedVertical > 0 && end.consumedVertical < 10000
                && end.consumedVertical + end.remainderVertical == 10000)
        let bottom = state.scrollResult(by: 70, atX: x, y: y, at: 1)
        #expect(bottom.consumedVertical == 0 && bottom.remainderVertical == 70)
        let transit = state.setView(.transit, at: 2)
        let transitHeight = state.measure(width: 390, viewportWidth: 430, coarse: false),
            mapBody = Rect(20, 0, 390, transitHeight)
        state.prepare(in: mapBody, viewport: Rect(0, 0, 430, 2000), at: 2, reducedMotion: true)
        let map = state.scrollResult(
            by: 75, horizontal: 100, atX: 30, y: state.panel.y + 100, at: 2)
        #expect(
            transit && map.consumedVertical == 0 && map.remainderVertical == 75
                && map.consumedHorizontal == 100)
        let outside = state.scrollResult(by: 90, atX: 0, y: 0, at: 2)
        #expect(outside.consumedVertical == 0 && outside.remainderVertical == 90)
    }
    @Test func staleAndNonfiniteInputCannotSwitchSourcesOrReplayGenerations() {
        var state = UILibraryAgentRunState()
        let selected = state.setSource(.langgraph, at: 5), generation = state.generation,
            original = state.run
        let stale = state.setSource(.otel, at: 4), invalid = state.beginReplay(at: .nan)
        #expect(
            selected && !stale && !invalid && state.generation == generation
                && state.run == original)
    }
}
