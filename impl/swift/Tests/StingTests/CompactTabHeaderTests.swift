import CoreText
import Testing
import OneShotUI
import StingRender

struct CompactTabHeaderTests {
    @Test func narrowHeadersKeepMeasuredUtilityTitlesReadableAndExposeOneMenu() throws {
        for width in [88.0, 106, 160] {
            for tabs in [
                [UITab("inspector", "Inspector")],
                [
                    UITab("workspace", "Workspace"), UITab("views", "Open views"),
                    UITab("tasks", "Tasks"),
                ],
            ] {
                let layout = UITabStripLayout(in: Rect(10, 20, width, 30), count: tabs.count)
                var list = DisplayList(width: 400, height: 100)
                UITabs.draw(
                    tabs, selectedID: tabs[0].id, layout: layout,
                    selectAction: .tabSelect, closeAction: .tabClose, overflowAction: .tabList, overflowValue: "owner",
                    into: &list)
                #expect(layout.compact && list.hits.count == 1)
                #expect(list.hits[0].action == .tabList && list.hits[0].accessibility.role == .popup)
                #expect(list.hits[0].accessibility.label?.contains(tabs[0].title) == true)
                let text = try #require(
                    list.commands.compactMap { command -> (Rect, String, Double)? in
                        if case .text(let rect, let text, let size, _, _) = command {
                            return (rect, text, size)
                        }
                        return nil
                    }.first { $0.1 == tabs[0].title })
                let line = CTLineCreateWithAttributedString(
                    OneShotUI.TextTypography.attributed(
                        [OneShotUI.StyledTextRun(text.1, .text)], size: text.2))
                #expect(ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + 2 <= text.0.width)
                #expect(layout.frame.contains(list.hits[0].rect))
            }
        }
    }
}
