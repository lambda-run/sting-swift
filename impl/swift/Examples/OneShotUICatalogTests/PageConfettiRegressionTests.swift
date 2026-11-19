import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct PageConfettiRegressionTests {
    @Test func checklistConfettiPaintsAfterEveryCatalogCardClip() {
        let width = 1280.0, height = 900.0,
            viewport = Rect(0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
        var state = UILibraryState()
        let count = UILibrary.columns(width: width),
            usable = UILibrary.contentWidth(width) - UILibrary.inset * 2,
            column = (usable - Double(count - 1) * UILibrary.cardGap) / Double(count) - 40
        state.pagePorts.measure(
            .init(
                fullWidth: usable - 40,
                columnWidth: column,
                viewport: viewport))
        let scroll = UILibrary.withComponentHeights(state: state) {
            UILibrary.card(138, width: width).y - UILibrary.contentTop
        }
        let bodies = UILibrary.withComponentHeights(state: state) {
            UILibrary.pagePortBodies(width: width, scroll: scroll)
        }
        state.pagePorts.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 1,
                reducedMotion: false))
        let data = state.pagePorts.activate("pages.checklist.task.2", at: 1),
            dashboard = state.pagePorts.activate("pages.checklist.task.3", at: 1),
            alerts = state.pagePorts.activate("pages.checklist.task.4", at: 1)
        state.pagePorts.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 1.1,
                reducedMotion: false))
        var presentation = UILibraryPresentation()
        presentation.time = 1.1
        presentation.hintTime = 1.1
        let list = UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(
                state: state, width: width, height: height, scroll: scroll,
                presentation: presentation)
        }
        var clips: [Rect] = [], particleClips: [[Rect]] = []
        for command in list.commands {
            switch command {
            case .clip(let rect), .clipRounded(let rect, _): clips.append(rect)
            case .unclip: if !clips.isEmpty { clips.removeLast() }
            case .rotatedIcon(_, .confetti, _, _): particleClips.append(clips)
            default: break
            }
        }
        #expect(data && dashboard && alerts && particleClips.count == 100)
        #expect(particleClips.allSatisfy { $0 == [viewport] })
    }
}
