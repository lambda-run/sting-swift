import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

private struct TaskTeamModel: ModelProvider {
    var mutationTarget: String?
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let system = request.messages.filter { $0.role == .system }.map(\.content).joined(
                separator: "\n")
            func teammate(_ name: String) -> String {
                system.components(separatedBy: "\n").first { $0.hasPrefix(name + ": ") }.map {
                    String($0.dropFirst(name.count + 2))
                } ?? "missing"
            }
            if system.contains("You are the Coordinator") {
                let calls = request.messages.flatMap(\.toolCalls)
                if calls.count < 2 {
                    let name = calls.isEmpty ? "Builder" : "Reviewer"
                    continuation.yield(
                        .toolCall(
                            ActionCall(
                                id: "handoff-\(calls.count)", name: "agent_send",
                                arguments: [
                                    "resourceID": .string(teammate(name)),
                                    "text": .string("Inspect the evidence for this task"),
                                ])))
                } else {
                    continuation.yield(.text("Team completed and reviewed the task."))
                }
            } else if system.contains("You are the Builder"), let mutationTarget,
                request.messages.last?.role != .tool
            {
                continuation.yield(
                    .toolCall(
                        ActionCall(
                            id: "rename", name: "resource_rename",
                            arguments: [
                                "resourceID": .string(mutationTarget), "title": .string("Updated"),
                            ])))
            } else {
                continuation.yield(.text("Actual task evidence from the assigned role."))
            }
            continuation.finish()
        }
    }
}

struct TaskFlowTests {
    private func wait(_ engine: WorkspaceEngine, until predicate: (WorkspaceSnapshot) -> Bool)
        async throws -> WorkspaceSnapshot
    {
        for _ in 0..<500 {
            let snapshot = await engine.snapshot()
            if predicate(snapshot) { return snapshot }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Task state did not arrive")
    }

    @Test func spawningOneAgentQueuesOneFirstRunAndReusesItsIdentityOnRetry() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let project = try #require(
            await engine.send(.create(parentID: workspace, title: "Build Tools", content: .project(path: "/tmp"))))
        let note = try #require(
            await engine.send(.create(parentID: project, title: "Review", content: .note(body: "Lint"))))
        let before = await engine.snapshot()
        #expect(
            AgentSpawn.destination(for: note, snapshot: before, index: WorkspaceIndex(before))?.id
                == project)

        await engine.configureModel(id: "team", provider: TaskTeamModel())
        let spawn = AgentSpawn(
            parentID: project, name: " CI reviewer ", providerID: "team", objective: "Review lint")
        let agent = try #require(await engine.send(.spawnAgent(spawn)))
        #expect(try await engine.send(.spawnAgent(spawn)) == agent)
        let done = try await wait(engine) { snapshot in
            (snapshot.messageQueue ?? []).contains { $0.parentID == agent && $0.status == .complete }
        }
        #expect(done.node(agent)?.parentID == project)
        #expect(done.node(agent)?.title == "CI reviewer")
        #expect(done.node(agent)?.content == .agent(provider: "team"))
        let requests = (done.messageQueue ?? []).filter { $0.parentID == agent }
        #expect(requests.count == 1)
        #expect(requests.first?.text == "Review lint")
        #expect(requests.first?.contextIDs == [project])
        #expect(done.node(requests.first?.resultID)?.content.text == "Actual task evidence from the assigned role.")
        let index = WorkspaceIndex(done)
        let flows = AgentTubeGraph.projectTasks(done, index: index, includeWorkspaceActivity: true)
        let standalone = try #require(flows[workspace])
        #expect(standalone.taskID == nil)
        #expect(standalone.trace?.entries.contains { $0.span.id == (requests.first?.resultID ?? "") + ":reply" } == true)
        #expect(TaskFlowLayout.scopes(snapshot: done, graphs: flows).contains { $0.id == workspace })
        await engine.shutdown()
    }

    @Test func aFailedInitialRequestLeavesNoAgentAndAnIdleAgentCreatesNoQueueEntry() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let failed = AgentSpawn(
            parentID: workspace, name: "Reviewer", providerID: "team", objective: "Review lint")
        await #expect(throws: WorkspaceError.self) { try await engine.send(.spawnAgent(failed)) }
        let rejected = await engine.snapshot()
        #expect(rejected.node(failed.id.uuidString) == nil)
        #expect(rejected.messageQueue?.isEmpty != false)

        await engine.configureModel(id: "team", provider: TaskTeamModel())
        let idle = AgentSpawn(parentID: workspace, name: "Reviewer", providerID: "team", objective: nil)
        let id = try #require(await engine.send(.spawnAgent(idle)))
        let saved = await engine.snapshot()
        #expect(saved.node(id)?.status == .idle)
        #expect(saved.messageQueue?.isEmpty != false)
        await engine.shutdown()
    }

    @Test func startingTasksCreatesRealTeamsAndIsolatesTheirTraffic() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.configureModel(id: "team", provider: TaskTeamModel())
        var taskIDs: [String] = []
        for goal in ["Investigate voice routing", "Review data reporting"] {
            taskIDs.append(
                try #require(
                    await engine.send(
                        .startTask(parentID: workspace, objective: goal, providerID: "team"))))
        }
        let
            snapshot = try await wait(engine) { s in
                taskIDs.allSatisfy { s.node($0)?.status == .complete }
            }, index = WorkspaceIndex(snapshot)
        let graphs = AgentTubeGraph.projectTasks(snapshot, index: index)
        #expect(graphs.count == 2)
        for taskID in taskIDs {
            let root = try #require(snapshot.node(taskID)), task = try #require(root.task)
            #expect(task.agents.count == 3)
            #expect(
                snapshot.node(task.activeOperationID)?.content.text
                    == "Team completed and reviewed the task.")
            let graph = try #require(graphs[taskID])
            #expect(graph.taskID == taskID && graph.workspaceID == workspace)
            #expect(graph.messages.filter { $0.communication.kind == .handoff }.count == 2)
            for event in graph.messages {
                #expect(AgentTask.owner(of: event.resourceID, index: index)?.id == taskID)
                for endpoint in [event.communication.source, event.communication.destination]
                where endpoint.kind == .agent {
                    #expect(task.agents[endpoint.resourceID] != nil)
                }
            }
            var map = TubeMapState()
            map.reconcile(graph, now: 100)
            map.fit(in: Rect(0, 0, 900, 280))
            #expect(map.worldSize.y * map.zoom <= 280.01)
            let roleIDs = Dictionary(
                uniqueKeysWithValues: graph.stations.compactMap { station in
                    station.role.map { ($0, station.id) }
                })
            let coordinatorID = try #require(roleIDs[.coordinator]),
                builderID = try #require(roleIDs[.builder]),
                reviewerID = try #require(roleIDs[.reviewer])
            for size in [Rect(0, 0, 600, 350), Rect(0, 0, 1100, 600)] {
                map.fit(in: size)
                let routes = AgentTubeLayout.routes(graph, state: map, in: size)
                let work = try #require(
                    routes.first {
                        Set([$0.source, $0.destination]) == Set([coordinatorID, builderID])
                    })
                let review = try #require(
                    routes.first {
                        Set([$0.source, $0.destination]) == Set([coordinatorID, reviewerID])
                    })
                #expect(work.points.count == 2 && work.points.first?.x == work.points.last?.x)
                #expect(review.points.count == 2 && review.points.first?.y == review.points.last?.y)
                for route in routes {
                    for (a, b) in zip(route.points, route.points.dropFirst()) {
                        let dx = abs(b.x - a.x), dy = abs(b.y - a.y)
                        #expect(dx < 0.001 || dy < 0.001 || abs(dx - dy) < 0.001)
                    }
                }
            }
            var details = DisplayList(width: 650, height: 600)
            AgentTubeInspector.drawTask(
                root, snapshot: snapshot, in: Rect(0, 0, 650, 600), scroll: 0, into: &details)
            #expect(
                details.hits.contains {
                    $0.action == .tubeOpenResource && $0.value == task.activeOperationID
                })
            let trace = TaskTraceLayout.entries(graph: graph, index: index, now: Date())
            #expect(trace.count == 3)
            #expect(trace.allSatisfy { $0.duration >= 0 && $0.tokens == nil })
            let coordinator = try #require(trace.first { $0.title == "Coordinator" })
            #expect(coordinator.children.filter { $0.title.hasPrefix("Waiting for ") }.count == 2)
            let waterfall = try #require(graph.trace)
            for name in ["Builder", "Reviewer"] {
                let child = try #require(waterfall.entries.first { $0.span.name == name })
                #expect(child.span.parent == coordinator.message.id)
                #expect(child.depth == 1)
            }
            var flow = CanvasState()
            flow.selectedTaskID = root.id
            flow.tubeGraphs = [root.id: graph]
            flow.tubeMap = map
            for showTrace in [true, false] {
                flow.taskTraceVisible = showTrace
                var display = DisplayList(width: 700, height: 600)
                TaskFlowLayout.draw(snapshot: snapshot, index: index, state: flow,
                                    in: Rect(0, 0, 700, 600), into: &display)
                #expect(display.hits.filter { $0.action == .taskTracePanel }.map(\.value) == ["trace", "transit"])
                #expect(display.hits.contains { $0.action == .tubeStation } == !showTrace)
                #expect(display.hits.contains { $0.action == .tubeMessage })
            }
            let handoff = try #require(graph.messages.first { $0.communication.kind == .handoff })
            flow.tubeMap.selectedMessage = handoff.id
            let selectedTrace = try #require(TaskTraceLayout.presentation(graph, state: flow, now: Date()))
            let selectedRow = try #require(selectedTrace.entries.first { $0.span.id == selectedTrace.selected })
            #expect(selectedRow.span.id == handoff.id)
            #expect(selectedRow.span.name == handoff.communication.destination.name + " mailbox")
            #expect(selectedRow.span.parent == coordinator.message.id)
            #expect(waterfall.annotations.contains { $0.id == coordinator.message.id && $0.label == "First text" })
            flow.taskTraceCollapsed = [coordinator.message.id]
            let collapsed = try #require(TaskTraceLayout.presentation(graph, state: flow, now: Date()))
            #expect(collapsed.visibleRows.count == 1)
            #expect(graph.messages.filter(\.auxiliary).count == 4)
            #expect(!graph.stations.contains { $0.endpoint.name == "Send to agent" })
        }
        var state = CanvasState()
        state.expanded = Set(snapshot.nodes.map(\.id))
        let rows = WorkspaceLayout().rows(snapshot: snapshot, state: state, index: index)
        #expect(
            !rows.contains { $0.0.task != nil || AgentTask.owner(of: $0.0.id, index: index) != nil }
        )
        var before = snapshot
        for i in before.nodes.indices
        where AgentTask.owner(of: before.nodes[i].id, index: index) != nil {
            before.nodes[i].status = .running
        }
        var inbox = NotificationInbox()
        inbox.recordTransitions(from: before, to: snapshot)
        #expect(inbox.notices.count == taskIDs.count)
        await engine.shutdown()
    }
    @Test func taskShowsDelegatedApprovalAndStopCancelsEntireTeam() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let note = try #require(
            await engine.send(
                .create(parentID: workspace, title: "Original", content: .note(body: "Evidence"))))
        await engine.configureModel(id: "team", provider: TaskTeamModel(mutationTarget: note))
        let task = try #require(
            await engine.send(
                .startTask(parentID: workspace, objective: "Review this note", providerID: "team")))
        let waiting = try await wait(engine) { $0.hostRequests?.isEmpty == false }
        #expect(
            AgentTask.status(
                of: try #require(waiting.node(task)), snapshot: waiting,
                index: WorkspaceIndex(waiting)) == "Waiting for approval")
        #expect(waiting.node(note)?.title == "Original")
        var inbox = NotificationInbox()
        inbox.recordTransitions(from: WorkspaceSnapshot(), to: waiting)
        let request = try #require(inbox.orderedNotices.first)
        #expect(inbox.badge == .approvals(1))
        #expect(waiting.approvalPrompt(for: request) != nil)
        _ = try await engine.send(.cancel(id: task))
        let stopped = try await wait(engine) {
            $0.node(task)?.status == .cancelled && $0.hostRequests?.isEmpty != false
        }
        inbox.recordTransitions(from: waiting, to: stopped)
        #expect(!inbox.badge.needsDecision)
        #expect(inbox.decisionIDs(selected: [request.id], reviewing: request.id).isEmpty)
        #expect(stopped.approvalPrompt(for: request) == nil)
        let children = stopped.descendants(of: task)
        #expect(!stopped.nodes.contains { children.contains($0.id) && $0.status == .running })
        #expect(stopped.node(note)?.title == "Original")
        await engine.shutdown()
    }
    @Test func waterfallPartitionsOverlappingWaitsWithoutPaintingWorkUnderneath() throws {
        let agent = AgentEndpoint(id: "a", resourceID: "a", name: "Coordinator", kind: .agent)
        let person = AgentTraffic.person(workspaceID: "w")
        var run = ResourceNode(
            id: "run", parentID: "a", title: "Reply",
            content: .message(role: .assistant, body: "Done"), status: .complete)
        run.updatedAt = Date(timeIntervalSince1970: 150)
        run.communications = [
            AgentCommunication(
                id: "reply", source: agent, destination: person, kind: .reply,
                createdAt: Date(timeIntervalSince1970: 100), rootOperationID: "run")
        ]
        var nodes = [
            ResourceNode(id: "w", title: "Workspace", content: .workspace),
            ResourceNode(
                id: "a", parentID: "w", title: "Coordinator", content: .agent(provider: "model")),
            run,
        ]
        for (i, start, end) in [(0, 110.0, 125.0), (1, 120.0, 135.0)] {
            var call = ResourceNode(
                id: "call\(i)", parentID: "run", title: "Delegate", content: .note(body: ""),
                status: .complete)
            call.actionCall = ActionCall(
                id: call.id, name: "agent_send", arguments: ["resourceID": .string("a")])
            let tool = AgentTraffic.tool(call, workspaceID: "w")
            call.communications = [
                AgentCommunication(
                    id: "call-event\(i)", source: agent, destination: tool, kind: .toolCall,
                    createdAt: Date(timeIntervalSince1970: start), rootOperationID: "run"),
                AgentCommunication(
                    id: "result\(i)", source: tool, destination: agent, kind: .toolResult,
                    createdAt: Date(timeIntervalSince1970: end), rootOperationID: "run"),
            ]
            nodes.append(call)
        }
        let snapshot = WorkspaceSnapshot(nodes: nodes), index = WorkspaceIndex(snapshot)
        let graph = try #require(AgentTubeGraph.project(snapshot, index: index)["w"])
        var overview = CanvasState()
        overview.taskTraceCollapsed = TaskTraceLayout.initiallyCollapsed(graph)
        let folded = try #require(TaskTraceLayout.presentation(graph, state: overview, now: Date()))
        #expect(folded.visibleRows.map { folded.entries[$0].span.id } == ["reply"])
        let entry = try #require(
            TaskTraceLayout.entries(graph: graph, index: index, now: Date()).first)
        let spans = TaskTraceLayout.spans(entry)
        #expect(spans.map { Int($0.end.timeIntervalSince($0.start)) } == [10, 15, 10, 15])
        #expect(spans.map(\.waiting) == [false, true, true, false])
        for (a, b) in zip(spans, spans.dropFirst()) { #expect(a.end == b.start) }
        #expect(spans.first?.start == entry.start && spans.last?.end == entry.end)
        var canvas = CanvasState()
        canvas.tubeMap.selectedMessage = "reply"
        for width in [360.0, 900.0] {
            let rect = Rect(0, 0, width, 250)
            var list = DisplayList(width: width, height: 250)
            TaskTraceLayout.draw(
                graph: graph, state: canvas, in: rect, now: Date(), into: &list)
            #expect(list.commands.contains {
                if case .centerText(_, "No failures", _, _, _) = $0 { return true }
                return false
            })
            #expect(list.commands.contains {
                if case .fill(_, let ink) = $0 { return ink == .selected.opacity(0.65) }
                return false
            })
            #expect(!list.commands.contains {
                if case .text(_, "Duration", _, _, _) = $0 { return true }
                if case .rounded(_, _, .raised) = $0 { return true }
                return false
            })
            #expect(list.hits.filter { $0.action == .tubeMessage }.count == 3)
            for hit in list.hits {
                #expect(
                    hit.rect.x >= 0 && hit.rect.y >= 0 && hit.rect.x + hit.rect.width <= width
                        && hit.rect.y + hit.rect.height <= 250)
            }
        }
    }
    @Test func taskProtocolRoundTripsAndRejectsUnconnectedProviderWithoutCreatingResources()
        async throws
    {
        let command = WorkspaceCommand.startTask(
            parentID: "workspace", objective: "Build", providerID: "model", contextIDs: ["file"])
        let decoded = try WireCodec.decoder().decode(
            WorkspaceCommand.self, from: WireCodec.encoder().encode(command))
        guard case .startTask(_, let objective, _, let contexts, _, _) = decoded else {
            Issue.record("Wrong decoded command")
            return
        }
        #expect(objective == "Build" && contexts == ["file"])
        let engine = try WorkspaceEngine(), initial = await engine.snapshot()
        await #expect(throws: (any Error).self) {
            try await engine.send(
                .startTask(
                    parentID: initial.primaryWorkspace!.id, objective: "Build",
                    providerID: "missing"))
        }
        #expect(await engine.snapshot().nodes.count == initial.nodes.count)
        #expect(InputRouter.route("talk to the reviewer", prefersModel: true) == .model)
        #expect(InputRouter.route("!printf test", prefersModel: true) == .shell)
        await engine.shutdown()
    }
}
