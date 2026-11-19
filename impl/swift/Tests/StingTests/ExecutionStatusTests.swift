import Foundation
import Testing
import StingProtocol
import StingRender

struct ExecutionStatusTests {
    private var nodes: [ResourceNode] {
        [
            ResourceNode(id: "workspace", title: "Workspace", content: .workspace),
            ResourceNode(
                id: "local", parentID: "workspace", title: "Mac", content: .machine(host: .local)),
            ResourceNode(
                id: "server", parentID: "workspace", title: "Friendly name",
                content: .machine(host: "production")),
            ResourceNode(
                id: "chat", parentID: "local", title: "Local chat", content: .conversation),
            ResourceNode(
                id: "remote-chat", parentID: "server", title: "Remote chat", content: .conversation),
        ]
    }
    private func resolve(_ id: String?, nodes: [ResourceNode]) -> ExecutionStatus {
        let snapshot = WorkspaceSnapshot(nodes: nodes)
        return ExecutionStatus.resolve(
            resourceID: id, snapshot: snapshot, index: WorkspaceIndex(snapshot))
    }
    private func command(id: String, parent: String, target: String, status: NodeStatus = .running)
        -> ResourceNode
    {
        var node = ResourceNode(
            id: id, parentID: parent, title: "Command", content: .process(command: "pwd"),
            status: status)
        node.execution = ProcessExecution(targetID: target, directory: "/tmp")
        return node
    }

    @Test func labelsUseExecutionHostInsteadOfFriendlyResourceName() {
        #expect(resolve(nil, nodes: nodes) == .local)
        #expect(resolve("chat", nodes: nodes).label == "LOCAL · Sting daemon")
        #expect(resolve("remote-chat", nodes: nodes).label == "SSH · production")
        let moved = command(id: "moved", parent: "chat", target: "server", status: .complete)
        #expect(resolve("moved", nodes: nodes + [moved]) == .ssh("production"))
        let missing = command(id: "missing", parent: "chat", target: "removed-server")
        #expect(resolve("missing", nodes: nodes + [missing]) == .unavailable)
    }

    @Test func aiCommandOverridesLocalConversationOnlyWhileExecuting() {
        var running = command(id: "tool-command", parent: "chat", target: "server")
        #expect(resolve("chat", nodes: nodes + [running]) == .ssh("production"))
        #expect(resolve("remote-chat", nodes: nodes + [running]) == .ssh("production"))
        #expect(resolve("local", nodes: nodes + [running]) == .ssh("production"))
        running.status = .complete
        #expect(resolve("chat", nodes: nodes + [running]) == .local)
        let elsewhere = command(id: "elsewhere", parent: "remote-chat", target: "server")
        #expect(resolve("chat", nodes: nodes + [elsewhere]) == .local)
        let nested = ResourceNode(
            id: "nested-chat", parentID: "chat", title: "Independent chat", content: .conversation)
        let nestedCommand = command(id: "nested-command", parent: "nested-chat", target: "server")
        #expect(resolve("chat", nodes: nodes + [nested, nestedCommand]) == .local)
        var idleShell = command(id: "shell", parent: "chat", target: "server")
        idleShell.execution?.isSession = true
        #expect(resolve("chat", nodes: nodes + [idleShell]) == .local)
        #expect(resolve("shell", nodes: nodes + [idleShell]) == .ssh("production"))
    }

    @Test func simultaneousLocalAndRemoteCommandsDoNotClaimOneDestination() {
        let remote = command(id: "remote", parent: "chat", target: "server")
        let local = command(id: "local-command", parent: "chat", target: "local")
        #expect(resolve("chat", nodes: nodes + [remote, local]) == .multiple(2))
    }

    @Test func remoteReadIsVisibleAndCommandMetadataWinsOverToolArguments() {
        var read = ResourceNode(
            id: "read", parentID: "chat", title: "Read", content: .message(role: .tool, body: ""),
            status: .running)
        read.actionCall = ActionCall(
            id: "read", name: BuiltinAction.resourceRead.rawValue,
            arguments: [ActionField.resourceID.rawValue: .string("server")])
        #expect(resolve("chat", nodes: nodes + [read]) == .ssh("production"))
        read.actionCall = ActionCall(
            id: "run", name: BuiltinAction.commandRun.rawValue,
            arguments: [ActionField.resourceID.rawValue: .string("workspace")])
        let remote = command(id: "remote", parent: "read", target: "server")
        #expect(resolve("chat", nodes: nodes + [read, remote]) == .ssh("production"))
    }

    @Test func footerBadgeFollowsFocusAndDoesNotCoverEngravingOrPendingKeys() throws {
        let snapshot = WorkspaceSnapshot(nodes: nodes)
        for width in [800.0, 1040, 1400] {
            for pending in ["", "10g"] {
                var state = CanvasState()
                state.selectedID = "chat"
                state.executionResourceID = "remote-chat"
                state.pendingKeys = pending
                state.inscriptionPath = "inscription.png"
                let list = WorkspaceLayout().draw(
                    snapshot: snapshot, state: state, width: width, height: 700, frames: [:])
                let badge = try #require(list.hits.first { $0.action == .executionStatus })
                #expect(badge.value == "SSH · production")
                #expect(badge.rect.x >= state.outerPadding)
                #expect(badge.rect.x + badge.rect.width <= width - state.outerPadding)
                if let engraving = list.hits.first(where: { $0.action == .inscription }) {
                    #expect(engraving.rect.x + engraving.rect.width < badge.rect.x)
                }
                if !pending.isEmpty {
                    let text = try #require(
                        list.commands.compactMap { command -> Rect? in
                            if case .text(let rect, let value, _, _, _) = command, value == pending
                            {
                                return rect
                            }
                            return nil
                        }.first)
                    #expect(text.x == state.outerPadding + 84)
                    #expect(text.x + text.width < badge.rect.x)
                    if let engraving = list.hits.first(where: { $0.action == .inscription }) {
                        #expect(text.x + text.width < engraving.rect.x)
                    }
                }
            }
        }
    }
}
