import CoreText
import Testing
import OneShotUI
import StingProtocol
import StingRender

struct CompactTreeNameTests {
    @Test func compactTreeKeepsNamesAndDisclosureTargetsBeforeMetrics() throws {
        let machine = ResourceNode(
            id: "machine", title: "This Mac", content: .machine(host: .local))
        var chat = ResourceNode(
            id: "chat", parentID: machine.id, title: "Design review", content: .conversation)
        chat.metrics.tokens = 12_345
        let snapshot = WorkspaceSnapshot(nodes: [machine, chat])
        var state = CanvasState()
        state.sidebar = false
        // Exercise the compact unnumbered layout without reserving the number gutter.
        state.workspaceLineNumbers = .off
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        state.selectedID = chat.id
        for width in [196.0, 240, 320] {
            let frame = WorkspaceLayout().draw(
                snapshot: snapshot, state: state, width: width, height: 400, frames: [:])
            for title in ["This Mac", "Design review"] {
                let text = try #require(
                    frame.commands.compactMap { command -> (Rect, String, Double)? in
                        if case .text(let r, let text, let size, _, _) = command {
                            return (r, text, size)
                        }
                        return nil
                    }.first { $0.1 == title })
                let line = CTLineCreateWithAttributedString(
                    OneShotUI.TextTypography.attributed(
                        [OneShotUI.StyledTextRun(title, .text)], size: text.2))
                #expect(ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + 2 <= text.0.width)
            }
            #expect(
                frame.hits.contains {
                    $0.action == .select && $0.value == chat.id
                        && $0.accessibility.label?.contains("level 2") == true
                })
            #expect(frame.hits.contains { $0.action == .expand && $0.value == machine.id })
            #expect(
                !frame.commands.contains {
                    if case .rightText(_, let value, _, _, _) = $0 {
                        return value.contains("12,345")
                    }
                    return false
                })
        }
        let wide = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 900, height: 400, frames: [:])
        #expect(
            wide.commands.contains {
                if case .rightText(_, let value, _, _, _) = $0 { return value.contains("12,345") }
                return false
            })
        #expect(chat.metrics.tokens == 12_345)
    }
}
