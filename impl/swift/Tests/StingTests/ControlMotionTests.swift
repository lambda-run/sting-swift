import Foundation
import Testing
import StingRender

@Suite struct ControlMotionTests {
    @Test func presentationMovesWhileHitRegionsStayStable() throws {
        let rect = Rect(20, 20, 140, 36)
        var rest = DisplayList(width: 400, height: 200), pressed = rest
        UIControls.button("Save", in: rect, action: .apply, into: &rest)
        UIControls.button("Save", in: rect, pressProgress: 0.8, action: .apply, into: &pressed)
        #expect(rest.hits.first?.rect == pressed.hits.first?.rect)
        let visual = try #require(
            pressed.commands.compactMap {
                if case .rounded(let rect, _, _) = $0 { return rect }
                return nil
            }.first)
        #expect(visual.width < rect.width && visual.height < rect.height)
        var list = DisplayList(width: 400, height: 200)
        UIControls.segments(
            ["List", "Board", "Timeline"], selected: 2, in: Rect(20, 80, 360, 40), position: 0.5,
            into: &list)
        #expect(list.hit(x: 330, y: 100)?.value == "2")
        #expect(list.hits.last?.accessibility.label == "Timeline, selected")
        let pill = try #require(
            list.commands.compactMap {
                if case .rounded(let rect, _, let ink) = $0, ink.role == .panel { return rect }
                return nil
            }.first)
        #expect(pill.x > 24 && pill.x < list.hits[1].rect.x)
    }

    @Test func loadingButtonKeepsItsAppearanceAndCannotDispatchTwice() {
        var list = DisplayList(width: 320, height: 100)
        UIControls.button(
            "Saving…", in: Rect(20, 20, 140, 36), variant: .primary, icon: .refresh,
            iconRotation: 1, loading: true, action: .apply, into: &list)
        #expect(list.hits.isEmpty)
        #expect(
            list.commands.contains {
                if case .rounded(_, _, let ink) = $0 { return ink.role == .text }
                return false
            })
    }
}
