import Foundation
import Testing
import StingProtocol
import StingRender

struct GlobalLineNumberTests {
    @Test func workspaceNumbersFollowSelectionAndCanBeHidden() {
        let nodes = (0..<3).map { ResourceNode(id: "item\($0)", title: "Item \($0)", content: .folder) }
        let snapshot = WorkspaceSnapshot(nodes: nodes)
        var state = CanvasState()
        state.sidebar = false
        state.panes = .leaf(Pane(id: "files", content: .tree))
        state.selectedID = "item1"
        state.workspaceLineNumbers = .relative
        func labels(_ state: CanvasState) -> [String] {
            WorkspaceLayout().draw(snapshot: snapshot, state: state, width: 700, height: 500,
                frames: [:]).commands.compactMap {
                    if case .rightText(_, let text, 11, _, true) = $0 { return text }
                    return nil
                }
        }
        #expect(labels(state) == ["1", "2", "1"])
        state.workspaceLineNumbers = .off
        #expect(labels(state).isEmpty)
    }

    @Test func globalStyleAndIndependentVisibilitySurviveReload() throws {
        var settings = try JSONDecoder().decode(
            UserSettings.self,
            from: Data(#"{"transcriptLineNumbers":"relative"}"#.utf8))
        for surface in [LineNumberSurface.workspace, .editor, .chat] {
            #expect(settings.lineNumbers(in: surface) == .relative)
        }
        settings.editorLineNumbers = false
        let restored = try JSONDecoder().decode(
            UserSettings.self,
            from: JSONEncoder().encode(settings))
        #expect(restored.lineNumbers(in: .editor) == .off)
        #expect(restored.lineNumbers(in: .workspace) == .relative)
        #expect(restored.lineNumbers(in: .chat) == .relative)
        settings.lineNumberMode = .off
        for surface in [LineNumberSurface.workspace, .editor, .chat] {
            #expect(settings.lineNumbers(in: surface) == .off)
        }
        #expect(settings.workspaceLineNumbers && settings.chatLineNumbers)
    }

    @Test func scrollingAnUnselectedPreviewKeepsAbsoluteNumbers() {
        let source = Array(repeating: "line", count: 1921).joined(separator: "\n")
        let layout = SourcePreviewLayout(source, path: "emit_c.z", width: 400)
        func labels(activeLine: Int?) -> [String] {
            var list = DisplayList(width: 400, height: 60)
            layout.draw(in: Rect(0, 0, 400, 60), scroll: 12 + 1526 * 20,
                lineNumbers: .relative, activeLine: activeLine, into: &list)
            return list.commands.compactMap {
                if case .rightText(_, let label, _, _, _) = $0 { return label }
                return nil
            }
        }
        #expect(labels(activeLine: nil) == ["1527", "1528", "1529"])
        #expect(labels(activeLine: 1527) == ["1", "1528", "1"])
        #expect(labels(activeLine: 1519) == ["7", "8", "9"])
    }

    @Test func sourcePreviewUsesRelativeNumbersAndReclaimsHiddenGutter() {
        let source = "one\ntwo\nthree\nfour"
        let layout = SourcePreviewLayout(source, path: "test.txt", width: 400)
        var list = DisplayList(width: 400, height: 400)
        layout.draw(
            in: Rect(0, 0, 400, 400), scroll: 0, lineNumbers: .relative,
            activeLine: 2, into: &list)
        let labels = list.commands.compactMap { command -> String? in
            if case .rightText(_, let text, _, _, _) = command { return text }
            return nil
        }
        #expect(labels == ["2", "1", "3", "1"])
        var hidden = DisplayList(width: 400, height: 400)
        UISourcePreview.draw(
            source, path: "test.txt", in: Rect(0, 0, 400, 400),
            lineNumbers: .off, into: &hidden)
        #expect(
            !hidden.commands.contains {
                if case .rightText = $0 { return true }
                return false
            })
        #expect(hidden.textDocuments.first?.lines.first?.rect.x == 16)
    }
}
