import Foundation
import Testing
import StingRender

@Suite struct FeedbackLayoutTests {
    @Test(arguments: [600.0, 800, 1000])
    func connectionFieldsAndActionsDoNotOverlap(width: Double) throws {
        for account in [false, true] {
            let layout = ConnectionFormLayout(width: width, account: account)
            #expect(layout.fields.count == (account ? 2 : 5))
            if account {
                #expect(
                    layout.field(.key) == nil && layout.field(.endpoint) == nil
                        && layout.field(.format) == nil)
            }
            for field in layout.fields {
                let rect = try #require(layout.field(field))
                #expect(rect.x >= 24 && rect.x + rect.width <= width - 24)
                #expect(rect.y + rect.height < layout.actionsY)
                let editor = try #require(layout.editor(field))
                #expect(
                    rect.contains(editor.x, editor.y)
                        && rect.contains(editor.x + editor.width, editor.y + editor.height))
                if field == .model { #expect(editor.x + editor.width <= layout.modelMenu.x) }
            }
            #expect(layout.load.x + layout.load.width < layout.cancel.x)
            #expect(layout.cancel.x + layout.cancel.width < layout.use.x)
            #expect(layout.feedback(height: 580).y + layout.feedback(height: 580).height <= 580)
        }
    }
    @Test func feedbackWrapsLongDetailsWithoutDrawingPastTheCard() {
        var list = DisplayList(width: 400, height: 200)
        let card = Rect(20, 20, 360, 100)
        UIControls.alert(
            "Could not connect",
            detail: String(repeating: "Check the endpoint and retry. ", count: 12), tone: .danger,
            in: card, into: &list)
        let lines = list.commands.compactMap { command -> Rect? in
            if case .text(let rect, _, _, _, _) = command { return rect }
            return nil
        }
        #expect(lines.count > 2)
        #expect(lines.allSatisfy { $0.y + $0.height <= card.y + card.height })
        #expect(
            list.commands.contains {
                if case .icon(_, let icon, _) = $0 { return icon == .warning }
                return false
            })
    }
    @Test func snappingAnInsertedRowDoesNotStopOtherSprings() {
        var motion = ControlMotion()
        motion.beginFrame(at: 0)
        _ = motion.value(0, for: "row")
        _ = motion.value(0, for: "button")
        motion.endFrame()
        motion.beginFrame(at: 0.1)
        let inserted = motion.value(88, for: "row", snap: true)
        let button = motion.value(1, for: "button")
        motion.endFrame()
        #expect(inserted == 88 && button == 0 && motion.isAnimating)
    }
}
