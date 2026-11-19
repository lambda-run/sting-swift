import Foundation
import Testing
import StingRender

@Suite struct UIFormComponentTests {
    @Test(arguments: [280.0, 390, 600, 920])
    func textareaKeepsEditingHelpAndCountsSeparate(width: Double) {
        var list = DisplayList(width: width, height: 260)
        let area = UIControls.textArea(
            "Objective", text: "Review the result.\nExplain the evidence.",
            placeholder: "Describe an outcome", help: "Return adds a line.", limit: 512,
            in: Rect(12, 12, width - 24, 220), into: &list)
        #expect(area.field.y >= area.label.y + area.label.height)
        #expect(
            area.editor.x >= area.field.x
                && area.editor.x + area.editor.width <= area.field.x + area.field.width)
        #expect(area.editor.y + area.editor.height < area.help.y)
        #expect(area.help.x + area.help.width <= area.count.x)
        #expect(area.count.x + area.count.width <= width - 12)
    }
    @Test func inlineFeedbackKeepsReadOnlyStatusSeparateFromDismiss() throws {
        var list = DisplayList(width: 400, height: 100)
        let rect = Rect(12, 12, 376, 48),
            message = String(repeating: "Your draft is saved. ", count: 20)
        UIControls.inlineFeedback(
            message, tone: .danger, in: rect, dismissAction: .dismissComposerFeedback, into: &list)
        let status = try #require(list.hits.first { $0.action == .feedbackStatus })
        let dismiss = try #require(list.hits.first { $0.action == .dismissComposerFeedback })
        #expect(status.value == message)
        #expect(status.rect.x + status.rect.width <= dismiss.rect.x)
        #expect(dismiss.rect.height == 32)
        let lines = list.commands.compactMap { command -> Rect? in
            if case .text(let rect, _, _, _, _) = command { return rect }
            return nil
        }
        #expect(lines.count == 2)
        #expect(lines.allSatisfy { $0.y >= rect.y && $0.y + $0.height <= rect.y + rect.height })
    }
    @Test func feedbackSpinnerRespectsReducedMotion() {
        for reduced in [false, true] {
            var list = DisplayList(width: 400, height: 80)
            UIControls.inlineFeedback(
                "Working…", loading: true, at: 0.2, reduceMotion: reduced,
                in: Rect(12, 12, 376, 48), into: &list)
            #expect(
                list.commands.contains {
                    if case .rotatedIcon(_, let icon, _, let rotation) = $0 {
                        return icon == .spinner && (reduced ? rotation == 0 : rotation > 0)
                    }
                    return false
                })
        }
    }
    @Test func textareaCountsBytesAndPreservesLiteralLines() {
        var list = DisplayList(width: 400, height: 220)
        UIControls.textArea(
            "Objective", text: "🙂\n<literal>", placeholder: "", help: "", limit: 512,
            in: Rect(12, 12, 376, 200), into: &list)
        #expect(
            list.commands.contains {
                if case .rightText(_, let text, _, _, _) = $0 { return text == "14 / 512 bytes" }
                return false
            })
        #expect(
            list.commands.contains {
                if case .text(_, let text, _, _, _) = $0 { return text == "<literal>" }
                return false
            })
    }
}
