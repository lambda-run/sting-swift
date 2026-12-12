import Testing
import Foundation
import StingProtocol
import StingRuntime
import StingRender

struct RenderTests {
    @Test func readableControlNamesSurviveWireEncodingWithoutChangingDispatch() throws {
        var list = DisplayList(width: 300, height: 100)
        ModelControls(efforts: [.low, .high], speeds: [], options: InferenceOptions(effort: .low))
            .draw(width: 300, into: &list)
        let decoded = try JSONDecoder().decode(DisplayList.self, from: JSONEncoder().encode(list))
        let hit = try #require(
            decoded.hits.first(where: { $0.action == .effort && $0.value == "1.0" }))
        #expect(hit.accessibility.label == "Thinking")
        #expect(hit.accessibility.valueDescription == "Low" && hit.slider?.value == 1)
        let legacy = Data(
            #"{"rect":{"x":0,"y":0,"width":20,"height":20},"action":"select","value":"resource-id"}"#
                .utf8)
        let old = try JSONDecoder().decode(HitRegion.self, from: legacy)
        #expect(old.value == "resource-id" && old.accessibility.label == nil)
    }
    @Test func footerEngravingIsCenteredAndOnlyGlowsOnHover() throws {
        var state = CanvasState()
        state.inscriptionPath = "inscription.png"
        for width in [800.0, 1200, 2000] {
            let ordinary = WorkspaceLayout().draw(
                snapshot: .init(), state: state, width: width, height: 600, frames: [:])
            let hit = try #require(ordinary.hits.first(where: { $0.action == .inscription }))
            #expect(abs(hit.rect.x + hit.rect.width / 2 - width / 2) < 0.1)
            #expect(!ordinary.commands.contains { if case .imageGlow = $0 { true } else { false } })
            var hovered = state
            hovered.inscriptionHovered = true
            let glow = WorkspaceLayout().draw(
                snapshot: .init(), state: hovered, width: width, height: 600, frames: [:])
            #expect(
                glow.commands.contains {
                    if case .imageGlow(_, let path, _, _) = $0 {
                        path == "inscription.png"
                    } else {
                        false
                    }
                })
        }
    }
    @Test func nestedPanesStayInsideViewportAndCloseWithoutDeletingResources() {
        let first = Pane(id: "a", resourceID: "resource")
        let tree = PaneTree.leaf(first).splitting(
            "a", axis: .horizontal, new: Pane(id: "b", resourceID: "resource")
        )
        .splitting("b", axis: .vertical, new: Pane(id: "c", resourceID: "other"))
        let frames = tree.frames(in: Rect(0, 0, 1000, 600))
        #expect(frames.count == 3)
        for frame in frames.values {
            #expect(frame.x >= 0 && frame.y >= 0)
            #expect(frame.x + frame.width <= 1000 && frame.y + frame.height <= 600)
            #expect(frame.width > 0 && frame.height > 0)
        }
        #expect(tree.removing("b")?.leaves.map(\.id) == ["a", "c"])
        #expect(tree.removing("b")?.leaves.first?.resourceID == "resource")
    }
    @Test func inspectorToggleRestoresItsOriginalSplitAndPreservesNewPanes() {
        let tree = Pane(id: "tree", content: .tree), detail = Pane(id: "detail"),
            inspector = Pane(id: "inspect", content: .inspector)
        let arrangements: [PaneTree] = [
            .split(
                .horizontal, 0.73, .split(.vertical, 0.4, .leaf(tree), .leaf(detail)),
                .leaf(inspector)),
            .split(
                .vertical, 0.6, .split(.horizontal, 0.8, .leaf(tree), .leaf(inspector)),
                .leaf(detail)),
        ]
        for original in arrangements {
            var canvas = CanvasState()
            canvas.panes = original
            for _ in 0..<3 {
                canvas.setInspectorVisible(false)
                #expect(canvas.panes.leaves.map(\.id) == ["tree", "detail"])
                canvas.setInspectorVisible(true)
                #expect(canvas.panes == original)
            }
            canvas.setInspectorVisible(false)
            canvas.panes = canvas.panes.splitting("tree", axis: .vertical, new: Pane(id: "new"))
            canvas.setInspectorVisible(true)
            #expect(Set(canvas.panes.leaves.map(\.id)) == ["tree", "detail", "new", "inspect"])
        }
    }
    @Test func interruptedPaneMotionStartsAtVisibleFrame() {
        var motion = PaneMotion()
        motion.retarget(["a": Rect(0, 0, 1000, 600)], time: 0)
        motion.retarget(["a": Rect(0, 0, 500, 600)], time: 1)
        motion.update(time: 1.12)
        let visible = motion.current["a"]!
        motion.retarget(["a": Rect(0, 0, 700, 600)], time: 1.12)
        #expect(motion.current["a"] == visible)
        motion.update(time: 2)
        #expect(motion.current["a"]?.width == 700)
    }
    @Test func displayListRoundTripsAndIsRepeatable() throws {
        let snapshot = WorkspaceSnapshot(nodes: [
            ResourceNode(id: "r", title: "Root", content: .folder)
        ])
        let state = CanvasState()
        let layout = WorkspaceLayout()
        let frames = state.panes.frames(in: layout.workspaceRect(width: 1400, height: 900))
        let a = layout.draw(
            snapshot: snapshot, state: state, width: 1400, height: 900, frames: frames)
        let b = layout.draw(
            snapshot: snapshot, state: state, width: 1400, height: 900, frames: frames)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        #expect(try encoder.encode(a) == encoder.encode(b))
        let restored = try JSONDecoder().decode(DisplayList.self, from: encoder.encode(a))
        #expect(restored.hits.count == a.hits.count)
        let row = try #require(a.hits.first { $0.action == .select && $0.value == "r" })
        #expect(
            restored.hit(x: row.rect.x + row.rect.width / 2, y: row.rect.y + row.rect.height / 2)?
                .value == "r")
    }
    @Test func markdownRendersInsideItsAssignedViewport() {
        let rect = Rect(100, 200, 350, 240)
        var list = DisplayList(width: 1000, height: 800)
        MarkdownRenderer().draw(
            markdown: "# Title\n\n- One\n- Two\n```swift\nlet x = 1\n```", in: rect, into: &list)
        guard case .clip(let viewport)? = list.commands.first,
            case .unclip? = list.commands.last
        else {
            Issue.record("Expected drawing commands wrapped in a viewport clip")
            return
        }
        #expect(viewport == rect)
        #expect(list.commands.count > 2)
        let wrapped = MarkdownRenderer.wrap("abcdefghijk", width: 30, size: 12)
        #expect(wrapped.count > 1 && wrapped.joined() == "abcdefghijk")
    }
    @Test func routingResolvesCommandsWithoutTreatingAllProseAsShell() {
        #expect(InputRouter.route("echo hello") == .shell)
        #expect(InputRouter.route("/bin/ls -la") == .shell)
        #expect(InputRouter.route("please explain the architecture") == .model)
        #expect(InputRouter.route("write a story", path: "/usr/bin") == .model)
        #expect(InputRouter.route("what is this", path: "/usr/bin") == .model)
        #expect(InputRouter.route("!what is this", path: "/usr/bin") == .shell)
        #expect(InputRouter.route("!my-custom-alias") == .shell)
        for request in [
            "ls please", "ls please?", "ls -la please", "ls for me", "pwd and explain the result",
        ] {
            #expect(InputRouter.route(request) == .model)
        }
        for command in [
            "ls -la", "ls 'please'", "ls \"please\"", "ls -- please", "ls ./please", "echo please",
            "grep please file", "!ls please",
        ] {
            #expect(InputRouter.route(command) == .shell)
        }
    }
    @Test func referencesSurviveRename() async throws {
        let engine = try WorkspaceEngine()
        let resource = try #require(
            await engine.send(.create(parentID: nil, title: "Processes", content: .folder)))
        try await engine.send(
            .send(parentID: resource, text: "Inspect @Processes", contextIDs: [resource]))
        try await engine.send(.rename(id: resource, title: "Jobs"))
        let snapshot = await engine.snapshot()
        #expect(snapshot.nodes.contains { $0.contextIDs == [resource] })
        #expect(snapshot.node(resource)?.title == "Jobs")
    }
    @Test func everyPaneKindClosesAndRemainingPaneReclaimsItsSpace() {
        let tree = Pane(id: "tree", content: .tree),
            inspector = Pane(id: "inspector", content: .inspector)
        let panes = PaneTree.split(.horizontal, 0.75, .leaf(tree), .leaf(inspector))
        let bounds = Rect(0, 0, 1200, 800)
        let remaining = panes.removing(inspector.id)!
        #expect(remaining.frames(in: bounds)[tree.id] == bounds)
        #expect(remaining.removing(tree.id) == nil)
        #expect(PaneTree.empty.frames(in: bounds).isEmpty)
        #expect(PaneTree.empty.splitting("", axis: .vertical, new: tree).leaves == [tree])
    }
    @Test func removalCopyNamesChatsAndOnlyMentionsRelevantConsequences() {
        let chat = ResourceNode(id: "c", title: "Discussion", content: .conversation)
        let message = ResourceNode(
            id: "m", parentID: "c", title: "Hello", content: .message(role: .user, body: "Hello"))
        let prompt = RemovalPrompt(node: chat, snapshot: WorkspaceSnapshot(nodes: [chat, message]))
        #expect(prompt.title == "Delete chat?")
        #expect(prompt.action == "Delete 2 items")
        #expect(prompt.message.contains("1 message"))
        #expect(!prompt.message.contains("Files") && !prompt.message.contains("Running"))
    }

}
