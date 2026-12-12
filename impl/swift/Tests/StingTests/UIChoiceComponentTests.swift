import Foundation
import Testing
import StingRender

@Suite struct UIChoiceComponentTests {
    @Test func applyingAModelInAnOpenPickerKeepsSearchAndScroll() {
        var choices = (0..<20).map { UIChoice(title: "Model \($0)", selected: $0 == 0) }
        var menu = UIChoiceMenu(choices)
        menu.filter("Model")
        menu.highlight(14)
        menu.reveal(maximumVisibleRows: 6)
        let top = menu.firstVisibleRow
        choices[0].selected = false
        choices[14].selected = true
        menu.replaceChoices(choices, maximumVisibleRows: 6)
        #expect(menu.query == "Model")
        #expect(menu.highlighted == 14 && menu.firstVisibleRow == top)
        #expect(menu.choices.filter(\.selected).map(\.title) == ["Model 14"])
        var frame = DisplayList(width: 390, height: menu.layout(headerHeight: 138).height)
        menu.draw(in: Rect(0, 0, 390, frame.height), headerHeight: 138, into: &frame)
        #expect(frame.hits.contains { $0.value == "14" && $0.accessibility.checked == true })
    }

    @Test func filteringRanksLiteralWordsAndRetainsOriginalIndices() {
        var menu = UIChoiceMenu([
            UIChoice(title: "Other", detail: "Model Pro"), UIChoice(title: "Café Pro"),
            UIChoice(title: "Pro Café"), UIChoice(title: "a.b [local]"),
        ])
        menu.filter("pro cafe")
        #expect(menu.matches == [2, 1] && menu.highlighted == 2)
        menu.filter("a.b")
        #expect(menu.matches == [3] && menu.highlighted == 3 && menu.canChoose(3))
        #expect(!menu.canChoose(0))
        menu.filter("no match")
        menu.move(1)
        menu.jump(toLast: true)
        #expect(menu.matches.isEmpty && menu.highlighted == nil)
        menu.filter("")
        #expect(menu.matches == [0, 1, 2, 3])
    }
    @Test func keyboardSkipsDisabledOptionsAndRevealsTheFinalRow() {
        var menu = UIChoiceMenu(
            (0..<20).map {
                UIChoice(title: "Model \($0)", selected: $0 == 18, enabled: $0 != 19 && $0 != 17)
            })
        menu.move(-1, maximumVisibleRows: 3)
        #expect(menu.highlighted == 16 && menu.firstVisibleRow == 14)
        menu.jump(toLast: true, maximumVisibleRows: 3)
        #expect(menu.highlighted == 18)
        menu.move(100, maximumVisibleRows: 3)
        #expect(menu.highlighted == 18 && !menu.canChoose(19))
        menu.filter("model 17")
        #expect(menu.highlighted == nil && !menu.canChoose(17))
    }
    @Test(arguments: [1, 2, 3, 6])
    func compactMenusKeepPaintAndDispatchInsideTheirViewport(rows: Int) {
        var menu = UIChoiceMenu(
            (0..<24).map {
                UIChoice(title: "Option \($0)", detail: "A detail", selected: $0 == 23)
            }, initialRow: 10_000)
        menu.clamp(maximumVisibleRows: rows)
        menu.reveal(maximumVisibleRows: rows)
        let layout = menu.layout(headerHeight: 48, maximumVisibleRows: rows)
        var list = DisplayList(width: 390, height: layout.height)
        menu.draw(
            in: Rect(0, 0, 390, layout.height), headerHeight: 48, maximumVisibleRows: rows,
            into: &list)
        #expect(list.hits.count == rows)
        #expect(list.hits.contains { $0.value == "23" })
        #expect(
            list.hits.allSatisfy { $0.rect.y >= 48 && $0.rect.y + $0.rect.height <= layout.height })
    }
    @Test func selectionMetadataSurvivesEncodingWithoutChangingDispatchPayloads() throws {
        var list = DisplayList(width: 390, height: 180)
        UIControls.checkbox(
            "Email updates", checked: true, in: Rect(20, 20, 350, 36), position: 0.3,
            value: "email", into: &list)
        UIControls.radio(
            "Monthly", selected: false, in: Rect(20, 70, 350, 36), position: 0.5, value: "monthly",
            into: &list)
        let copy = try JSONDecoder().decode(DisplayList.self, from: JSONEncoder().encode(list))
        #expect(
            copy.hits[0].value == "email" && copy.hits[0].accessibility.role == .checkbox
                && copy.hits[0].accessibility.checked == true)
        #expect(
            copy.hits[1].value == "monthly" && copy.hits[1].accessibility.role == .radio
                && copy.hits[1].accessibility.checked == false)
        let legacy = Data(
            #"{"rect":{"x":0,"y":0,"width":36,"height":36},"action":"choose","value":"id"}"#.utf8)
        let old = try JSONDecoder().decode(HitRegion.self, from: legacy)
        #expect(old.accessibility.role == nil && old.accessibility.checked == nil)
    }
    @Test func disabledSelectionControlsHaveNoDispatchAndMotionDoesNotMoveTargets() {
        let row = Rect(20, 20, 300, 36)
        for position in [0.0, 0.2, 0.8, 1, Double.nan] {
            var list = DisplayList(width: 340, height: 160)
            UIControls.checkbox(
                "Updates", checked: true, in: row, position: position, value: "updates", into: &list
            )
            UIControls.radio(
                "Monthly", selected: true, in: Rect(20, 70, 300, 36), state: .disabled,
                position: position, into: &list)
            #expect(list.hits.count == 1 && list.hits[0].rect == row)
        }
    }
}
