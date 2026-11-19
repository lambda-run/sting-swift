import Foundation
import Testing
import StingProtocol
import StingRender

struct PaneArrangementTests {
    @Test func conversationalSelectorsMoveAndResizeRealPanes() throws {
        var canvas = CanvasState()
        canvas.sidebar = false
        canvas.setNavigationVisible(true)
        try canvas.arrange(
            PaneArrangement(changes: [
                .init(operation: .move, pane: "sidebar", position: .right, ratio: 0.2),
                .init(operation: .move, pane: "chat", target: "tree", position: .bottom),
                .init(operation: .resize, pane: "chat", axis: .vertical, ratio: 0.6),
            ]), chatPaneID: "main")
        let frames = canvas.panes.frames(in: Rect(0, 0, 1200, 900))
        let nav = try #require(frames["navigation"])
        let chat = try #require(frames["main"])
        let tree = try #require(frames["tree"])
        #expect(nav.x > chat.x && nav.x > tree.x)
        #expect(abs(nav.width - 239.6) < 1)
        #expect(chat.y > tree.y)
        #expect(abs(chat.height / tree.height - 1.5) < 0.01)
        #expect(canvas.panes.leaves.count == 4)
    }

    @Test func failedBatchLeavesOriginalLayoutAndVisibilityIntact() throws {
        var canvas = CanvasState()
        canvas.setNavigationVisible(true)
        let original = PaneLayoutMemory(state: canvas)
        #expect(throws: (any Error).self) {
            try canvas.arrange(
                PaneArrangement(changes: [
                    .init(operation: .hide, pane: "navigation"),
                    .init(
                        operation: .move, pane: "missing-pane", target: "tree", position: .bottom),
                ]))
        }
        #expect(PaneLayoutMemory(state: canvas) == original)
    }

    @Test func hiddenSidebarCanBeMovedAndSavedWithoutAffectingResources() throws {
        var canvas = CanvasState()
        canvas.setNavigationVisible(true)
        canvas.setNavigationVisible(false)
        let resources = canvas.panes.leaves.filter { $0.content == .resource }
        try canvas.arrange(
            PaneArrangement(changes: [
                .init(operation: .move, pane: "navigation", position: .bottom)
            ]))
        #expect(canvas.hiddenNavigation.isEmpty)
        #expect(canvas.panes.leaves.filter { $0.content == .resource } == resources)
        let saved = try JSONDecoder().decode(
            PaneLayoutMemory.self, from: JSONEncoder().encode(PaneLayoutMemory(state: canvas)))
        #expect(saved.panes == canvas.panes)
    }

    @Test func portableRequestValidatesBeforeItReachesTheDesktop() throws {
        let valid = #"[{"operation":"move","pane":"navigation","position":"right","ratio":0.2}]"#
        let arrangement = try PaneArrangement.parse(valid)
        let request = HostRequest(operationID: "test", kind: .arrange(arrangement))
        let decoded = try JSONDecoder().decode(
            HostRequest.self, from: JSONEncoder().encode(request))
        if case .arrange(let restored) = decoded.kind {
            #expect(restored == arrangement)
        } else {
            Issue.record("Layout request did not round-trip")
        }
        for invalid in [
            "[]", #"[{"operation":"hide","pane":"resource"}]"#,
            #"[{"operation":"move","pane":"tree","position":"center"}]"#,
            #"[{"operation":"resize","pane":"tree","axis":"horizontal","ratio":2}]"#,
        ] {
            #expect(throws: (any Error).self) { try PaneArrangement.parse(invalid) }
        }
    }
}
