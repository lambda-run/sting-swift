import Foundation
import Testing
import StingRender

@Suite struct UIDialogComponentTests {
    @Test(arguments: [320.0, 460, 560, 760])
    func actionsKeepTheirLabelsAndStayOutsideTheBody(width: Double) {
        for labels in [
            ["Close"], ["Cancel", "Delete 12 items"],
            ["Choose Folder…", "Open Settings", "Keep Editing"],
            ["First long action", "Second long action", "Third long action", "Fourth long action"],
        ] {
            let initial = UIDialogLayout(
                width: width, height: 0, labels: labels, hasFootnote: true, minimumBodyHeight: 112)
            let layout = UIDialogLayout(
                width: width, height: initial.minimumHeight, labels: labels, hasFootnote: true,
                minimumBodyHeight: 112)
            #expect(layout.body.height >= 112)
            #expect(layout.body.y + layout.body.height < layout.footer.y)
            for (index, action) in layout.actions.enumerated() {
                #expect(action.x >= 24 && action.x + action.width <= width - 24)
                #expect(
                    action.y >= layout.footer.y
                        && action.y + action.height <= initial.minimumHeight - 24)
                #expect(action.height == 36)
                for other in layout.actions.dropFirst(index + 1) {
                    let intersection = action.clipped(to: other)
                    #expect(intersection.width * intersection.height == 0)
                }
            }
        }
    }
    @Test func longActionSetsStackAndShortSetsRemainHorizontal() {
        #expect(!UIDialogLayout(width: 480, height: 300, labels: ["Cancel", "Apply"]).stacked)
        #expect(
            UIDialogLayout(
                width: 320, height: 440,
                labels: ["Choose Folder…", "Open Settings", "Keep Editing"]
            ).stacked)
    }
    @Test func labeledFieldReservesItsHelpAndTrailingIconSpace() {
        var list = DisplayList(width: 400, height: 140)
        let layout = UIControls.labeledField(
            "Name", text: "Planning notes", help: "Return applies. Escape cancels.",
            in: Rect(20, 12, 360, 112), state: .focused, trailingIcon: .check, reserveTrailing: 24,
            into: &list)
        #expect(layout.label.y + layout.label.height < layout.field.y)
        #expect(
            layout.editor.y >= layout.field.y
                && layout.editor.y + layout.editor.height <= layout.field.y + layout.field.height)
        #expect(layout.editor.x + layout.editor.width <= layout.field.x + layout.field.width - 24)
        #expect(layout.help.y >= layout.field.y + layout.field.height + 8)
    }
    @Test func scrollingClampsAtBothEndsAndAfterAResize() {
        let layout = UIDialogLayout(width: 560, height: 264, labels: ["Allow once", "Cancel"])
        let source = (0..<40).map { "Review item \($0)." }.joined(separator: "\n\n")
        let document = UIDialogContent(source, width: layout.body.width, format: .markdown)
        #expect(layout.clampedScroll(-100, contentHeight: document.height) == 0)
        #expect(
            layout.clampedScroll(1_000_000, contentHeight: document.height) == document.height
                - layout.body.height)
        let taller = UIDialogLayout(
            width: 560, height: document.height + 300, labels: ["Allow once", "Cancel"])
        #expect(taller.clampedScroll(100, contentHeight: document.height) == 0)
        #expect(layout.clampedScroll(.nan, contentHeight: document.height) == 0)
    }
    @Test func shortcutBadgesDoNotCoverButtonLabelsOrChangeDispatch() throws {
        var list = DisplayList(width: 260, height: 80)
        let rect = Rect(20, 20, 220, 36)
        UIControls.button(
            "Remove from Sting", in: rect, variant: .destructive, action: .choice, value: "1",
            accessibilityLabel: "Remove from Sting, keyboard y", shortcut: "y", into: &list)
        let hit = try #require(list.hits.first)
        #expect(hit.rect == rect && hit.value == "1")
        let texts = list.commands.compactMap { command -> Rect? in
            if case .centerText(let rect, _, _, _, _) = command { return rect }
            return nil
        }
        #expect(texts.count == 2 && texts[0].x + texts[0].width <= texts[1].x)
    }
}
