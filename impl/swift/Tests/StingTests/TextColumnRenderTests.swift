import Testing
import StingProtocol
import StingRender

struct TextColumnRenderTests {
    @Test func rendersTextAsASingleLineAndKeepsTheTitle() {
        let node = ResourceNode(id: "home", title: "home", content: .folder)
        let column = ComputedColumn(
            id: "greeting", title: "Greeting", unit: "",
            source: .text(value: "hello\nworld"), display: .text)
        var list = DisplayList(width: 200, height: 60)
        ComputedColumnRenderer().draw(
            column, node: node,
            index: WorkspaceIndex(.init(nodes: [node])), in: Rect(0, 0, 140, 30), into: &list)
        let labels = list.commands.compactMap { command -> String? in
            if case .rightText(_, let text, _, _, _) = command { return text }
            return nil
        }
        #expect(labels == ["Greeting", "hello world"])
    }
}
