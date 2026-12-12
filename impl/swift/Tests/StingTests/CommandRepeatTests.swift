import Testing
import StingProtocol
import StingRender

struct CommandRepeatTests {
    @Test func ddUsesTheVisiblePaneEvenWhenTheSameFileIsSelectedInTheTree() throws {
        let index = WorkspaceIndex(WorkspaceSnapshot(nodes: [
            ResourceNode(id: "source", title: "main.z", content: .textFile(path: "/main.z", body: "one\ntwo"))
        ]))
        let tree = Pane(id: "tree", content: .tree)
        let source = Pane(id: "editor", resourceID: "source")
        var state = CanvasState()
        state.panes = .split(.horizontal, 0.5, .leaf(tree), .leaf(source))
        state.selectedID = "source"
        state.activePane = source.id
        #expect(state.deleteTarget(for: .removeLine, index: index) == .documentLines)
        #expect(state.deleteTarget(for: .remove, index: index) == nil)
        state.activePane = tree.id
        #expect(state.deleteTarget(for: .removeLine, index: index) == .treeRows)
        #expect(state.deleteTarget(for: .deleteTextLine, index: index) == nil)
    }

    @Test func successfulColonQuitBecomesTheRepeatableCommand() throws {
        var state = CommandRepeatState()
        state.recordBufferClose(try #require(BufferCommand(input: ":q")))
        #expect(state.replay()?.bufferCommand == .quit)
        #expect(state.replay(count: 3)?.count == 3)
        state.recordBufferClose(.quit, count: 3)
        #expect(state.replay()?.count == 3)
        state.record(.bufferCommand)
        state.recordBufferClose(.next)
        state.recordBufferClose(.previous)
        state.recordBufferClose(.write)
        #expect(state.replay()?.bufferCommand == .quit)
        state.record(.split)
        #expect(state.replay()?.bufferCommand == nil)
        #expect(state.replay()?.id == .split)
    }

    @Test func bufferRepeatPreservesIntentWithoutMultiplyingSaveOrCloseAll() {
        var state = CommandRepeatState()
        state.recordBufferClose(.writeQuit)
        #expect(state.replay(count: 5)?.bufferCommand == .writeQuit)
        #expect(state.replay(count: 5)?.count == 1)
        state.recordBufferClose(.forceQuitAll)
        #expect(state.replay(count: 5)?.bufferCommand == .forceQuitAll)
        #expect(state.replay(count: 5)?.count == 1)
    }
    @Test func dotAndCountsUseTheNormalKeymapAndRespectInputFocus() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        var keys = NormalKeyState()
        #expect(registry.resolve(".", scope: .normal) == .repeatLast)
        #expect(keys.consume("3", registry: registry) == nil)
        let repeatKey = keys.consume(".", registry: registry)
        #expect(repeatKey?.id == .repeatLast && repeatKey?.count == 3 && repeatKey?.explicitCount == true)
        #expect(CommandFocusPolicy.allows(.repeatLast, in: .workspace))
        #expect(!CommandFocusPolicy.allows(.repeatLast, in: .textInput))
        #expect(!CommandFocusPolicy.allows(.repeatLast, in: .dialog))
    }

    @Test func motionsSearchAndUndoPreserveTheLastChangeAndItsCount() {
        var state = CommandRepeatState()
        state.record(.next)
        #expect(state.replay() == nil)
        state.record(.removeLine, count: 2)
        for command in [CommandID.next, .previous, .collapse, .expand, .firstRow, .search, .undo, .repeatLast] {
            state.record(command)
        }
        #expect(state.replay()?.id == .removeLine && state.replay()?.count == 2)
        #expect(state.replay(count: 3)?.count == 3)
        state.record(.splitDown)
        #expect(state.replay()?.id == .splitDown && state.replay()?.count == 1)
    }

    @Test func repeatedDialogsDoNotMultiplyAndCountsStayBounded() {
        var state = CommandRepeatState()
        state.record(.rename, count: 5)
        #expect(state.replay(count: 10)?.count == 1)
        state.record(.remove, count: 3)
        #expect(state.replay()?.id == .removeLine && state.replay()?.count == 3)
        #expect(state.replay(count: 999_999)?.count == 128)
    }

    @Test func passiveSelectionUpdatesStaySilentAndExplicitTreePreviewsReuseOneTab() {
        var policy = ResourcePreviewPolicy()
        var pane = Pane(id: "buffers", resourceID: "existing")
        let original = pane.tabs
        for id in ["file-a", "folder", "file-b", "existing", "file-a"] {
            policy.navigate(to: id)
            if policy.shouldPreview(id) { pane.open(id, preview: true) }
        }
        #expect(pane.tabs == original)
        let open = policy.shouldPreview("file-a", explicit: true)
        #expect(open)
        if open { pane.open("file-a", preview: true) }
        #expect(pane.tabs.count == 2 && pane.activeTab?.isPreview == true)
        policy.navigate(to: "file-b")
        let silent = policy.shouldPreview("file-b")
        #expect(!silent && pane.resourceID == "file-a")
        if policy.shouldPreview("file-b", explicit: true) { pane.open("file-b", preview: true) }
        #expect(
            pane.tabs.count == 2 && pane.resourceID == "file-b" && pane.tabs.first == original.first
        )
        let programmatic = policy.shouldPreview("new-programmatic-resource")
        #expect(programmatic)
    }
}
