import Testing
import StingRender

struct TagSelectionComponentTests {
    @Test func tagsTrimNormalizeRejectDuplicatesAndPreserveUnicode() {
        var tags = UITagCollection(maximumCount: 2, maximumLength: 12)
        let first = tags.insert("  Café 👩🏽‍💻 "), duplicate = tags.insert("CAFE\u{301} 👩🏽‍💻"),
            newline = tags.insert("two\nlines")
        #expect(first == .added && duplicate == .duplicate && newline == .tooLong)
        #expect(tags.values == ["Café 👩🏽‍💻"])
        let second = tags.insert("Swift"), third = tags.insert("Design")
        #expect(second == .added && third == .full)
        tags.removeLast()
        #expect(tags.values == ["Café 👩🏽‍💻"])
        #expect(tags.remove("missing") == false)
    }
    @Test func narrowFieldReservesVisibleEditorAndIndependentRemovalTargets() {
        let tags = UITagCollection(
            Array(repeating: "123456789012345678901234", count: 1)
                + (1...5).map { "Another long label \($0)" }, maximumCount: 6, maximumLength: 24)
        let layout = UITagFieldLayout(tags.values, in: Rect(20, 30, 294, 144))
        #expect(layout.field.height <= 160 && layout.field.contains(layout.editor))
        #expect(layout.chips.allSatisfy { layout.field.contains($0) })
        var list = DisplayList(width: 390, height: 280)
        UITagField.draw(
            tags, id: "tags", in: Rect(20, 30, 294, 144), nativeEditor: true,
            editAction: .editTags, removeAction: .removeTag, into: &list)
        #expect(list.hits.filter { $0.action == .removeTag }.count == 6)
        #expect(list.hits.first { $0.action == .editTags }?.accessibility.hidden == true)
        #expect(Set(list.hits.compactMap(\.keyboardID)).count == 7)
    }
    @Test func multiSelectionUsesIDsEvenForIdenticalLabelsAndRejectsDisabledOptions() {
        var model = UIMultiSelectState(
            [.init("a", "Same"), .init("b", "Same"), .init("off", "Disabled", enabled: false)],
            selected: ["a", "b", "unknown", "off"])
        #expect(model.selected == ["a", "b"])
        let rejected = model.toggle("off")
        #expect(!rejected)
        var list = DisplayList(width: 390, height: 240)
        UIMultiSelect.draw(
            model, id: "labels", in: Rect(20, 20, 294, 140), focusedValue: "chip:labels:b",
            removeAction: .removeSelection, into: &list)
        #expect(list.hits.filter { $0.action == .removeSelection }.map(\.value) == ["a", "b"])
        let removed = model.toggle("a")
        #expect(removed && model.selected == ["b"])
    }
    @Test func multipleChoiceKeepsFilteredIndicesAndIndependentChecks() {
        var menu = UIChoiceMenu([
            .init(title: "Design", selected: true), .init(title: "Engineering"),
            .init(title: "Research"),
        ])
        menu.filter("engineer")
        let toggled = menu.toggleSelection(1), hidden = menu.toggleSelection(2)
        #expect(toggled && !hidden && menu.choices[0].selected && menu.choices[1].selected)
        #expect(menu.query == "engineer" && menu.matches == [1] && menu.highlighted == 1)
        var list = DisplayList(width: 300, height: 120)
        menu.draw(in: Rect(0, 0, 300, 120), headerHeight: 0, indicator: .checkbox, into: &list)
        #expect(
            list.hits.contains {
                $0.value == "1" && $0.accessibility.role == .checkbox
                    && $0.accessibility.checked == true
            })
    }
}
