import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct TerminalGalleryTests {
    @Test func coarsePointerGeometryFlowsThroughTheCatalogWrapper() {
        var state = UILibraryTerminalState()
        state.measure(width: 200, viewportWidth: 240, at: 0, coarse: true)
        let coarseHeight = state.height, body = Rect(0, 0, 200, state.height)
        state.prepare(
            in: body, viewport: Rect(0, 0, 240, 2000), at: 0, reducedMotion: true, coarse: true)
        let coarse = state.model.layout(in: state.contentBounds(in: body))
        #expect(coarse.header.height == 44 && coarse.replay.width == 36)
        state.measure(width: 200, viewportWidth: 240, at: 1)
        #expect(state.height == coarseHeight - 10)
        let regular = state.model.layout(in: state.contentBounds(in: body))
        #expect(regular.header.height == 34 && regular.replay.width == 28)
    }
    @Test func exactSourceFixtureKeepsTextWhitespaceAndSemanticColors() {
        let fixture = UILibraryTerminalState.fixture
        #expect(
            fixture.map(\.text) == [
                "npm create flow@latest my-app", "Creating project in ./my-app",
                "✔ Scaffolded 14 files",
                "✔ Installed 212 packages in 3.1s", "cd my-app && npm run dev", "▲ Ready in 640 ms",
                "  Local:   http://localhost:3000", "! 1 flow has no retries set (csv-import)",
                "npm test",
                "✔ 48 passed · 3 files · 1.2s", "Coverage 91.4%",
            ])
        if case .output(let runs) = fixture[7] {
            #expect(runs.map(\.ink) == [.warning, .text, .muted])
        } else {
            Issue.record("Expected warning output")
        }
        if case .output(let runs) = fixture[6] {
            #expect(runs.map(\.ink) == [.text, .accent])
            #expect(runs[1].style?.link == nil)
        } else {
            Issue.record("Expected local URL output")
        }
    }
    @Test func narrowCatalogReservationIsStableDuringPlaybackAndReplayCopiesIndependently() {
        for width in [120.0, 250, 600] {
            var state = UILibraryTerminalState()
            state.measure(width: width, viewportWidth: width + 40, at: 0)
            let body = Rect(0, 0, width, state.height), height = state.height
            state.prepare(in: body, viewport: Rect(0, 0, width, 2000), at: 0)
            #expect(state.model.seen && state.model.shown.count == 1)
            state.prepare(in: body, viewport: Rect(0, 3000, width, 2000), at: 100)
            #expect(state.model.done && state.height == height && state.nextDeadline == nil)
            var copy = state
            let activated = copy.activate("code.terminal.replay", at: 101)
            #expect(activated && !copy.model.done && state.model.done && copy.height == height)
            let ignored = copy.activate("code.terminal.log", at: 101)
            #expect(!ignored)
        }
    }
    @Test func drawingExposesOnlyReplayAsInputAndQuietReadableLog() {
        var state = UILibraryTerminalState()
        state.measure(width: 180, viewportWidth: 220, at: 0)
        let body = Rect(10, 0, 180, state.height)
        state.prepare(in: body, viewport: Rect(0, 0, 220, 2000), at: 0, reducedMotion: true)
        let revision = state.model.preparationRevision
        var list = DisplayList(width: 220, height: 2000)
        state.draw(in: body, focused: "code.terminal.replay", into: &list)
        #expect(list.hits.filter(\.acceptsInput).map(\.value) == ["code.terminal.replay"])
        let log = list.hits.first { $0.value == "code.terminal.log" }
        #expect(log?.accessibility.only == true && log?.accessibility.role == .group)
        #expect(log?.accessibility.label?.contains("Coverage 91.4%") == true)
        #expect(list.hits.first?.keyboardID == "code.terminal.replay")
        #expect(state.model.preparationRevision == revision)
    }
}
