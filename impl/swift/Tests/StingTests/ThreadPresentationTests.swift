import Testing
import StingRender
import StingProtocol

struct ThreadPresentationTests {
    @Test func newThreadCanBeCreatedWhileWritingWithoutEnteringDialogs() {
        #expect(CommandFocusPolicy.allows(.conversation, in: .textInput))
        #expect(CommandFocusPolicy.allows(.conversation, in: .workspace))
        #expect(!CommandFocusPolicy.allows(.conversation, in: .dialog))
    }
    @Test func openingChildUsesExistingPaneAndCanPreserveActiveDraftTab() throws {
        let pane = Pane(id: "chat", resourceID: "orchestrator")
        let original = PaneTree.leaf(pane)
        let foreground = original.opening(pane.id, resource: "child")
        #expect(foreground.leaves.count == 1)
        #expect(foreground.leaves.first?.resourceID == "child")
        #expect(foreground.leaves.first?.tabs.count == 2)
        let background = original.opening(pane.id, resource: "child", activate: false)
        #expect(background.leaves.count == 1)
        #expect(background.leaves.first?.resourceID == "orchestrator")
        #expect(background.leaves.first?.tabs.count == 2)
        let reopened = background.opening(pane.id, resource: "child")
        #expect(reopened.leaves.first?.tabs.count == 2)
        #expect(reopened.leaves.first?.resourceID == "child")
    }
}
