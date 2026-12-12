import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct AgentRunCaptionWrapTests {
    private let caption =
        "One run from OpenTelemetry, AI SDK or LangGraph. Replay as a live stream at 2×."
    @Test func entireCaptionWrapsAndControlsClearItsLastLineAtNarrowAndWideSizes() {
        for width in [294.0, 350, 980] {
            var state = UILibraryAgentRunState()
            let height = state.measure(width: width, viewportWidth: width + 40, coarse: false),
                body = Rect(20, 30, width, height)
            state.prepare(
                in: body, viewport: Rect(0, 0, width + 40, 1800), at: 1, reducedMotion: true)
            var list = DisplayList(width: width + 40, height: 1800)
            state.draw(in: body, into: &list)
            let lines: [(Rect, String)] = list.commands.compactMap { command in
                if case .text(let rect, let text, let size, _, _) = command, size == 11,
                    rect.y >= body.y + 44, rect.y < state.sourceBounds.y
                {
                    return (rect, text)
                }
                return nil
            }
            #expect(lines.map { $0.1 }.joined() == caption)
            #expect(width < 640 ? lines.count >= 2 : lines.count == 1)
            #expect(lines.allSatisfy { $0.0.x == body.x && $0.0.width == width })
            let lastBottom = lines.map { $0.0.y + $0.0.height }.max() ?? body.y
            #expect(state.sourceBounds.y >= lastBottom + 12)
            #expect(abs(state.panel.y + state.panel.height + 20 - body.y - height) < 0.000001)
            #expect(list.hits.allSatisfy { body.contains($0.rect) })
            if width == 980 { #expect(state.sourceBounds.y == body.y + 76) }
        }
    }
    @Test func captionMeasurementIsPureAndLeavesSourceTransitOverflowGeometryIntact() {
        var state = UILibraryAgentRunState()
        let changed = state.setView(.transit, at: 1)
        #expect(changed)
        let source = state.source, generation = state.generation, run = state.run,
            time = state.lastTime, width = 294.0
        let first = state.measure(width: width, viewportWidth: 390, coarse: false)
        let second = state.measure(width: width, viewportWidth: 390, coarse: false)
        #expect(
            first == second && state.source == source && state.generation == generation
                && state.run == run && state.lastTime == time)
        let body = Rect(20, 30, width, first), viewport = Rect(0, 0, 390, 1800)
        state.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        let sourcePanel = UIAgentRunView.recommendedHeight(run: run, mode: .transit, width: width)
        #expect(abs(state.panel.height - sourcePanel) < 0.000001)
        #expect(state.tableBounds.height == 288)
        let expectedMap = Rect(state.panel.x, state.panel.y + 52, width, 820 * 0.72)
        #expect(
            state.view.preparedCommands.contains {
                if case .clip(let rect) = $0 { return rect == expectedMap }
                return false
            })
        #expect(state.tableBounds.y >= expectedMap.y + expectedMap.height)
        let captionExtra = state.sourceBounds.y - body.y - 76
        #expect(captionExtra > 0 && first == 76 + captionExtra + 132 + sourcePanel + 20)
        let after = state.measure(width: width, viewportWidth: 390, coarse: false)
        #expect(
            after == first && state.source == source && state.generation == generation
                && state.run == run)
    }
}
