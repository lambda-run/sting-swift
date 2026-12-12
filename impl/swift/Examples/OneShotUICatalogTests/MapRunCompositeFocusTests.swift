import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct MapRunCompositeFocusTests {
    private func accentRings(_ commands: [DrawCommand]) -> [Rect] {
        commands.compactMap { command in
            if case .roundedStroke(let rect, _, let width, let ink) = command, width >= 1.5,
                ink.role == .accent
            {
                return rect
            }
            return nil
        }
    }
    @Test func mapCompositeFocusPaintsItsCurrentMetricAtBothWidths() throws {
        for viewportWidth in [390.0, 1280] {
            let width = viewportWidth - 40, viewport = Rect(0, 0, viewportWidth, 1800)
            var map = UILibraryMapState()
            let changed = map.activate("diagrams.map.metric.rev", at: 0)
            #expect(changed)
            map.measure(width: width, viewportWidth: viewportWidth)
            let body = Rect(20, 20, width, map.height)
            map.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
            var focused = DisplayList(width: viewportWidth, height: 1800),
                unfocused = DisplayList(width: viewportWidth, height: 1800)
            map.draw(in: body, focused: "diagrams.map.metrics", into: &focused)
            map.draw(in: body, into: &unfocused)
            let leaf = try #require(focused.hits.first { $0.value == "diagrams.map.metric.rev" })
            #expect(accentRings(focused.commands).contains(leaf.rect.inset(1)))
            #expect(!accentRings(unfocused.commands).contains(leaf.rect.inset(1)))
            #expect(leaf.accessibility.checked == true && leaf.accessibility.role == .radio)
            #expect(try canonicalTestJSON(focused.hits) == canonicalTestJSON(unfocused.hits))
        }
    }
    @Test func runSourceAndViewCompositeFocusPaintSelectedLeavesOnly() throws {
        for width in [350.0, 980] {
            var state = UILibraryAgentRunState()
            let source = state.key(.end, focused: "live-agent-run.sources", at: 1)
            let mode = state.key(.end, focused: "live-agent-run.views", at: 2)
            #expect(source && mode && state.source == .langgraph && state.mode == .lanes)
            let height = state.measure(width: width, viewportWidth: width + 40, coarse: false),
                body = Rect(20, 20, width, height)
            state.prepare(
                in: body, viewport: Rect(0, 0, width + 40, 1800), at: 2, reducedMotion: true)
            var sourceList = DisplayList(width: width + 40, height: 1800),
                viewList = DisplayList(width: width + 40, height: 1800)
            state.draw(in: body, focused: "live-agent-run.sources", into: &sourceList)
            state.draw(in: body, focused: "live-agent-run.views", into: &viewList)
            let sourceLeaf = try #require(
                sourceList.hits.first { $0.value == "live-agent-run.source.langgraph" })
            let viewLeaf = try #require(
                viewList.hits.first { $0.value == "live-agent-run.view.lanes" })
            #expect(accentRings(sourceList.commands).contains(sourceLeaf.rect.inset(1)))
            #expect(!accentRings(sourceList.commands).contains(state.sourceBounds.inset(1)))
            #expect(accentRings(viewList.commands).contains(viewLeaf.rect.inset(1)))
            #expect(!accentRings(viewList.commands).contains(state.viewBounds.inset(1)))
            #expect(
                sourceLeaf.accessibility.checked == true && viewLeaf.accessibility.checked == true)
            #expect(try canonicalTestJSON(sourceList.hits) == canonicalTestJSON(viewList.hits))
        }
    }
    @Test func rovingSourceStateDoesNotLeaveFocusPaintAfterHostBlur() throws {
        var state = UILibraryAgentRunState()
        let changed = state.key(.right, focused: "live-agent-run.sources", at: 1)
        #expect(changed && state.sourceTabs.focusedID == "ai-sdk")
        let width = 700.0,
            body = Rect(
                20, 20, width, state.measure(width: width, viewportWidth: 740, coarse: false))
        state.prepare(in: body, viewport: Rect(0, 0, 740, 1800), at: 1, reducedMotion: true)
        var blurred = DisplayList(width: 740, height: 1800),
            replayFocused = DisplayList(width: 740, height: 1800),
            explicitLeaf = DisplayList(width: 740, height: 1800)
        state.draw(in: body, into: &blurred)
        state.draw(in: body, focused: "live-agent-run.replay", into: &replayFocused)
        state.draw(in: body, focused: "live-agent-run.source.otel", into: &explicitLeaf)
        let sourceRects = blurred.hits.filter { $0.value.hasPrefix("live-agent-run.source.") }.map(
            \.rect)
        let sourceRingRects = sourceRects + sourceRects.map { $0.inset(1) }
        #expect(!accentRings(blurred.commands).contains { sourceRingRects.contains($0) })
        #expect(!accentRings(replayFocused.commands).contains { sourceRingRects.contains($0) })
        #expect(accentRings(replayFocused.commands).contains(state.replayBounds.inset(1)))
        let explicit = try #require(
            explicitLeaf.hits.first { $0.value == "live-agent-run.source.otel" })
        let selected = try #require(
            explicitLeaf.hits.first { $0.value == "live-agent-run.source.ai-sdk" })
        #expect(accentRings(explicitLeaf.commands).contains(explicit.rect.inset(1)))
        #expect(!accentRings(explicitLeaf.commands).contains(selected.rect.inset(1)))
        #expect(state.source == .aiSDK && state.sourceTabs.focusedID == "ai-sdk")
    }
}
