import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

private struct TubeTestModel: ModelProvider {
    var target: String?
    var call: ActionCall?
    var delay: Duration = .zero
    var answerIncoming = false
    var failure: String?
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await Task.sleep(for: delay)
                    if let failure { throw WorkspaceError.invalid(failure) }
                    if request.messages.last?.role == .tool {
                        let result = request.messages.last?.toolResults.first
                        var evidence = "missing result"
                        if case .object(let fields) = result?.content {
                            evidence = fields["content"]?.string ?? evidence
                        }
                        continuation.yield(
                            .text(
                                result?.isError == true
                                    ? "Handoff failed" : ("Received: " + evidence)))
                    } else if answerIncoming, request.messages.last?.content == "Inspect the routing" {
                        continuation.yield(.text("Verified recipient evidence"))
                    } else if let call {
                        continuation.yield(.toolCall(call))
                    } else if let target {
                        continuation.yield(
                            .toolCall(
                                ActionCall(
                                    id: "handoff", name: "agent_send",
                                    arguments: [
                                        "resourceID": .string(target),
                                        "text": .string("Inspect the routing"),
                                    ])))
                    } else {
                        continuation.yield(.text("Verified recipient evidence"))
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private struct DelegateAndJoinModel: ModelProvider {
    let targets: [String]
    var supportsTools: Bool { true }

    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { stream in
            defer { stream.finish() }
            let results = request.messages.last?.toolResults ?? []
            if results.isEmpty {
                for (index, target) in targets.enumerated() {
                    stream.yield(.toolCall(ActionCall(id: "dispatch-\(index)", name: BuiltinAction.agentDelegate.rawValue,
                        arguments: ["resourceID": .string(target), "text": .string("Independent check")])))
                }
            } else if results.first?.callID == "join" {
                stream.yield(.text(results.first?.isError == true ? "Join rejected" : "Joined"))
            } else {
                let handles = results.compactMap { result -> ActionValue? in
                    guard case .object(let fields) = result.content else { return nil }
                    return fields["operationID"]
                }
                stream.yield(.toolCall(ActionCall(id: "join", name: BuiltinAction.agentJoin.rawValue,
                    arguments: ["operationIDs": .array(handles)])))
            }
        }
    }
}

struct AgentTubeTests {
    private func finish(_ engine: WorkspaceEngine, _ id: String) async throws -> ResourceNode {
        for _ in 0..<500 {
            if let node = await engine.snapshot().node(id), node.status != .running { return node }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Agent did not finish")
    }
    private func waitFor(_ engine: WorkspaceEngine, _ predicate: (WorkspaceSnapshot) -> Bool)
        async throws -> WorkspaceSnapshot
    {
        for _ in 0..<500 {
            let snapshot = await engine.snapshot()
            if predicate(snapshot) { return snapshot }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Expected activity did not arrive")
    }
    private func approveHandoff(_ engine: WorkspaceEngine, run: String) async throws {
        let pending = try await waitFor(engine) { snapshot in
            snapshot.hostRequests?.contains { $0.operationID == run } == true
        }
        let request = try #require(pending.hostRequests?.first { $0.operationID == run })
        guard case .approval(_, let call, _) = request.kind, call.name == BuiltinAction.agentSend.rawValue else {
            throw WorkspaceError.invalid("Expected an agent handoff approval")
        }
        try await engine.answerHostRequest(id: request.id, approved: true)
    }
    @Test func actualHandoffReturnsRecipientEvidenceAndPreservesOwnership() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("state.json"),
            engine = try WorkspaceEngine(file: file)
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let recipient = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Reviewer", content: .agent(provider: "recipient")))
        )
        let caller = try #require(
            await engine.send(
                .create(parentID: workspace, title: "Builder", content: .agent(provider: "caller")))
        )
        await engine.configureModel(id: "recipient", provider: TubeTestModel())
        await engine.configureModel(id: "caller", provider: TubeTestModel(target: recipient))
        let run = try #require(
            await engine.send(
                .send(
                    parentID: caller, text: "Delegate a review", providerID: "caller",
                    approvalMode: .automatic)))
        try await approveHandoff(engine, run: run)
        let reply = try await finish(engine, run)
        #expect(reply.content.text == "Received: Verified recipient evidence")
        let snapshot = await engine.snapshot(), index = WorkspaceIndex(snapshot)
        let handoff = try #require(
            snapshot.nodes.first { $0.communications?.first?.kind == .handoff })
        let record = try #require(handoff.communications?.first)
        #expect(record.source.resourceID == caller)
        #expect(record.destination.resourceID == recipient)
        #expect(record.originOperationID == run)
        #expect(record.rootOperationID == run)
        #expect(snapshot.node(recipient)?.parentID == workspace)
        #expect(index.ancestors(of: handoff.id).contains { $0.id == recipient })
        let graph = try #require(AgentTubeGraph.project(snapshot, index: index)[workspace])
        #expect(graph.messages.contains { $0.communication.kind == .toolResult })
        #expect(graph.messages.filter(\.active).isEmpty)
        #expect(ConversationDocument.roots(in: snapshot).contains { $0.id == recipient })
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: file), saved = await restored.snapshot()
        let persisted = try WireCodec.decoder().decode(
            ResourceNode.self, from: WireCodec.encoder().encode(handoff))
        #expect(saved.node(handoff.id)?.communications == persisted.communications)
        #expect(
            AgentTubeGraph.project(saved, index: WorkspaceIndex(saved))[workspace]?.totalCount
                == graph.totalCount)
        await restored.shutdown()
    }
    @Test func delegateStartsIndependentRecipientsBeforeJoinAndCollectsTheirEvidence() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        var targets: [String] = []
        for title in ["Builder", "Reviewer"] {
            targets.append(try #require(await engine.send(.create(parentID: workspace, title: title, content: .agent(provider: "worker")))))
        }
        await engine.configureModel(id: "worker", provider: TubeTestModel(delay: .milliseconds(300)))
        await engine.configureModel(id: "caller", provider: DelegateAndJoinModel(targets: targets))
        let run = try #require(await engine.send(.send(parentID: workspace, text: "Run both checks",
            providerID: "caller", approvalMode: .yolo)))
        let reply = try await finish(engine, run)
        #expect(reply.content.text == "Joined")
        let snapshot = await engine.snapshot()
        let deliveries = try #require(snapshot.messageQueue?.filter { $0.handoff?.originOperationID == run })
        let children = deliveries.compactMap { snapshot.node($0.resultID) }
        #expect(children.count == 2)
        #expect(children.allSatisfy { $0.firstOutputAt != nil && $0.status == .complete })
        let lastStart = try #require(children.map(\.createdAt).max())
        let firstFinish = try #require(children.map(\.updatedAt).min())
        #expect(lastStart < firstFinish)
        let call = try #require(snapshot.children(of: run).first { $0.agentJoin != nil })
        let join = try #require(call.agentJoin)
        #expect(join.deliveries == deliveries.map(\.id))
        #expect(join.settledAt != nil)
        guard case .array(let outcomes) = call.actionResult?.content else {
            Issue.record("Missing joined outcomes")
            return
        }
        #expect(outcomes.compactMap { outcome -> String? in
            guard case .object(let fields) = outcome else { return nil }
            return fields["content"]?.string
        } == ["Verified recipient evidence", "Verified recipient evidence"])
        await engine.shutdown()
    }

    @Test func joinPreservesPartialFailuresAndMailboxOrder() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let worker = try #require(await engine.send(.create(parentID: workspace, title: "Worker", content: .agent(provider: "worker"))))
        let offline = try #require(await engine.send(.create(parentID: workspace, title: "Offline", content: .agent(provider: "offline"))))
        await engine.configureModel(id: "worker", provider: TubeTestModel(delay: .milliseconds(100)))
        await engine.configureModel(id: "offline", provider: TubeTestModel(failure: "Worker disconnected"))
        await engine.configureModel(id: "caller", provider: DelegateAndJoinModel(targets: [worker, offline, worker]))
        let run = try #require(await engine.send(.send(parentID: workspace, text: "Check the three assignments",
            providerID: "caller", approvalMode: .yolo)))
        #expect(try await finish(engine, run).content.text == "Joined")
        let snapshot = await engine.snapshot()
        let join = try #require(snapshot.children(of: run).first { $0.agentJoin != nil })
        guard case .array(let outcomes) = join.actionResult?.content else {
            Issue.record("Missing outcomes")
            return
        }
        let results = outcomes.compactMap { outcome -> [String: ActionValue]? in
            if case .object(let fields) = outcome { return fields }
            return nil
        }
        #expect(results.compactMap { $0["status"]?.string } == ["complete", "failed", "complete"])
        let first = try #require(snapshot.node(results.first?["responseID"]?.string))
        let last = try #require(snapshot.node(results.last?["responseID"]?.string))
        #expect(first.updatedAt <= last.createdAt)
        #expect(results.contains { $0["content"]?.string?.contains("Worker disconnected") == true })
        await engine.shutdown()
    }

    @Test func restartClosesOpenJoinsWithoutReplayingDelegation() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let target = try #require(await engine.send(.create(parentID: workspace, title: "Reviewer", content: .agent(provider: "worker"))))
        await engine.configureModel(id: "worker", provider: TubeTestModel(delay: .seconds(30)))
        await engine.configureModel(id: "caller", provider: DelegateAndJoinModel(targets: [target]))
        let run = try #require(await engine.send(.send(parentID: workspace, text: "Check", providerID: "caller", approvalMode: .yolo)))
        let active = try await waitFor(engine) { snapshot in snapshot.children(of: run).contains { $0.agentJoin != nil } }
        let call = try #require(active.children(of: run).first { $0.agentJoin != nil })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("state.json")
        try WireCodec.encoder().encode(active).write(to: file)
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: file)
        let snapshot = await restored.snapshot()
        #expect(snapshot.node(call.id)?.agentJoin?.settledAt != nil)
        let persisted = try WireCodec.decoder().decode(WorkspaceSnapshot.self, from: Data(contentsOf: file))
        #expect(persisted.node(call.id)?.agentJoin?.settledAt != nil)
        #expect(snapshot.messageQueue?.allSatisfy { $0.status == .cancelled } == true)
        #expect(snapshot.nodes.count == active.nodes.count)
        #expect(snapshot.nodes.allSatisfy { $0.status != .running })
        await restored.shutdown()
    }

    @Test func declinedHandoffDoesNotRunRecipient() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let target = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Reviewer", content: .agent(provider: "recipient")))
        )
        await engine.configureModel(id: "recipient", provider: TubeTestModel())
        await engine.configureModel(id: "caller", provider: TubeTestModel(target: target))
        let run = try #require(
            await engine.send(
                .send(parentID: workspace, text: "Review", providerID: "caller", approvalMode: .ask)
            ))
        let pending = try await waitFor(engine) { $0.hostRequests?.isEmpty == false }
        let request = try #require(pending.hostRequests?.first)
        let graph = try #require(
            AgentTubeGraph.project(pending, index: WorkspaceIndex(pending))[workspace])
        #expect(graph.messages.contains { $0.waitingForApproval })
        try await engine.answerHostRequest(id: request.id, approved: false)
        #expect(try await finish(engine, run).content.text == "Handoff failed")
        #expect(await engine.snapshot().children(of: target).isEmpty)
        await engine.shutdown()
    }
    @Test func selfDelegationAndCrossWorkspaceAreRejectedBeforeApproval() async throws {
        for foreign in [false, true] {
            let engine = try WorkspaceEngine(),
                workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
            let other = try #require(
                await engine.send(.create(parentID: nil, title: "Other", content: .workspace)))
            let caller = try #require(
                await engine.send(
                    .create(
                        parentID: workspace, title: "Builder", content: .agent(provider: "caller")))
            )
            let target =
                foreign
                ? try #require(
                    await engine.send(
                        .create(
                            parentID: other, title: "Elsewhere",
                            content: .agent(provider: "recipient")))) : caller
            await engine.configureModel(id: "recipient", provider: TubeTestModel())
            await engine.configureModel(id: "caller", provider: TubeTestModel(target: target))
            let run = try #require(
                await engine.send(
                    .send(
                        parentID: caller, text: "Review", providerID: "caller", approvalMode: .ask))
            )
            #expect(try await finish(engine, run).content.text == "Handoff failed")
            let snapshot = await engine.snapshot()
            #expect(snapshot.hostRequests?.isEmpty != false)
            #expect(
                !snapshot.nodes.contains {
                    $0.communications?.contains { $0.kind == .handoff } == true
                })
            await engine.shutdown()
        }
    }
    @Test func busyAgentsQueueWorkAndCancellationIsScopedToItsCaller() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let target = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Reviewer", content: .agent(provider: "recipient")))
        )
        await engine.configureModel(id: "recipient", provider: TubeTestModel(delay: .seconds(30)))
        await engine.configureModel(id: "caller", provider: TubeTestModel(target: target))
        let run = try #require(
            await engine.send(
                .send(
                    parentID: workspace, text: "Review", providerID: "caller",
                    approvalMode: .automatic)))
        // Tool-call traffic can be published before the recipient starts. Wait
        // for its reply operation before asserting that the agent is busy.
        func isRecipientRun(_ node: ResourceNode) -> Bool {
            node.status == .running
                && node.communications?.contains {
                    $0.kind == .reply && $0.source.resourceID == target
                        && $0.originOperationID == run
                } == true
        }
        try await approveHandoff(engine, run: run)
        let running = try await waitFor(engine) { $0.nodes.contains(where: isRecipientRun) }
        let child = try #require(running.nodes.first(where: isRecipientRun))
        let other = try #require(await engine.send(
            .create(parentID: workspace, title: "Second caller", content: .agent(provider: "caller"))))
        let concurrent = try #require(await engine.send(
            .send(parentID: other, text: "Delegate again", providerID: "caller", approvalMode: .ask)))
        try await approveHandoff(engine, run: concurrent)
        let waiting = try await waitFor(engine) { snapshot in
            snapshot.messageQueue?.contains { $0.handoff?.originOperationID == concurrent && $0.status == .waiting } == true
        }
        let pending = try #require(waiting.messageQueue?.first { $0.handoff?.originOperationID == concurrent })
        let handoff = try #require(pending.handoff)
        #expect(handoff.mailboxBlockerID == child.id)
        let graph = try #require(AgentTubeGraph.project(waiting, index: WorkspaceIndex(waiting))[workspace])
        #expect(graph.message(handoff.id)?.statusTitle == "Queued")
        #expect(graph.traceSpanID(for: handoff.id) == handoff.id)
        #expect(graph.trace?.entries.contains { $0.span.id == handoff.id && $0.span.open } == true)
        _ = try await engine.send(.cancel(id: concurrent))
        #expect(try await finish(engine, concurrent).status == .cancelled)
        #expect(await engine.snapshot().messageQueue?.first { $0.id == pending.id }?.status == .cancelled)
        #expect(await engine.snapshot().node(child.id)?.status == .running)
        _ = try await engine.send(.cancel(id: run))
        #expect(try await finish(engine, child.id).status == .cancelled)
        #expect(await engine.snapshot().hostRequests?.isEmpty != false)
        await engine.shutdown()
    }
    @Test func unrelatedRunsWaitingForEachOthersMailboxesDetectTheCycle() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let a = try #require(await engine.send(.create(parentID: workspace, title: "A", content: .agent(provider: "a"))))
        let b = try #require(await engine.send(.create(parentID: workspace, title: "B", content: .agent(provider: "b"))))
        await engine.configureModel(id: "a", provider: TubeTestModel(target: b, answerIncoming: true))
        await engine.configureModel(id: "b", provider: TubeTestModel(target: a, answerIncoming: true))
        let first = try #require(await engine.send(.send(parentID: a, text: "Review B", providerID: "a", approvalMode: .ask)))
        let second = try #require(await engine.send(.send(parentID: b, text: "Review A", providerID: "b", approvalMode: .ask)))
        try await approveHandoff(engine, run: first)
        _ = try await waitFor(engine) { snapshot in snapshot.children(of: first).contains { $0.agentJoin != nil } }
        try await approveHandoff(engine, run: second)
        #expect(try await finish(engine, second).content.text == "Handoff failed")
        #expect(try await finish(engine, first).content.text == "Received: Verified recipient evidence")
        let snapshot = await engine.snapshot()
        #expect(snapshot.children(of: second).contains { $0.actionResult?.content.string?.contains("Agent wait cycle") == true })
        #expect(snapshot.messageQueue?.allSatisfy { $0.status.isTerminal } == true)
        await engine.shutdown()
    }

    @Test func cycleIsStoppedAndDelegationDoesNotInheritAutomaticMutationApproval() async throws {
        let engine = try WorkspaceEngine(),
            workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let a = try #require(
            await engine.send(
                .create(parentID: workspace, title: "A", content: .agent(provider: "a"))))
        let b = try #require(
            await engine.send(
                .create(parentID: workspace, title: "B", content: .agent(provider: "b"))))
        await engine.configureModel(id: "a", provider: TubeTestModel(target: b))
        await engine.configureModel(id: "b", provider: TubeTestModel(target: a))
        let cycle = try #require(
            await engine.send(
                .send(parentID: a, text: "Cycle", providerID: "a", approvalMode: .automatic)))
        try await approveHandoff(engine, run: cycle)
        #expect(try await finish(engine, cycle).content.text == "Received: Handoff failed")
        let stopped = await engine.snapshot()
        let records: [AgentCommunication] = stopped.nodes.flatMap { $0.communications ?? [] }
        let handoffCount = records.filter { $0.kind == .handoff }.count
        #expect(handoffCount == 1)
        #expect(stopped.hostRequests?.isEmpty != false)
        await engine.configureModel(
            id: "b",
            provider: TubeTestModel(
                call: ActionCall(
                    id: "rename", name: "resource_rename",
                    arguments: ["resourceID": .string(b), "title": .string("Changed")])))
        let parent = try #require(
            await engine.send(
                .send(parentID: a, text: "Review", providerID: "a", approvalMode: .automatic)))
        try await approveHandoff(engine, run: parent)
        let waiting = try await waitFor(engine) { $0.hostRequests?.isEmpty == false }
        let approval = try #require(waiting.hostRequests?.first)
        #expect(approval.operationID != parent)
        #expect(waiting.node(b)?.title == "B")
        _ = try await engine.send(.cancel(id: parent))
        _ = try await waitFor(engine) { snapshot in
            snapshot.hostRequests?.isEmpty != false
                && !snapshot.nodes.contains { $0.status == .running }
        }
        #expect(await engine.snapshot().node(b)?.title == "B")
        await engine.shutdown()
    }
    @Test func graphUsesEvidenceScopesHistoryAndKeepsRunningEvents() throws {
        let workspace = ResourceNode(id: "w", title: "Work", content: .workspace)
        let agent = ResourceNode(
            id: "a", parentID: "w", title: "Builder", content: .agent(provider: "model"))
        let endpoint = AgentEndpoint(
            id: "agent:a:model", resourceID: "a", name: "Builder", kind: .agent, providerID: "model"
        )
        let person = AgentTraffic.person(workspaceID: "w")
        var nodes = [
            workspace, agent,
            ResourceNode(
                id: "prose", parentID: "w", title: "Mention",
                content: .note(body: "@Reviewer sent @Builder a message")),
        ]
        for i in 0..<240 {
            var message = ResourceNode(
                id: "m\(i)", parentID: "a", title: "Reply",
                content: .message(role: .assistant, body: "Payload \(i)"),
                status: i == 0 ? .running : .complete)
            message.communications = [
                AgentCommunication(
                    id: "e\(i)", source: endpoint, destination: person, kind: .reply,
                    createdAt: Date(timeIntervalSince1970: Double(i)), rootOperationID: message.id)
            ]
            nodes.append(message)
        }
        let snapshot = WorkspaceSnapshot(nodes: nodes), index = WorkspaceIndex(snapshot)
        let graph = try #require(AgentTubeGraph.project(snapshot, index: index)["w"])
        #expect(graph.messages.count == 200)
        #expect(graph.totalCount == 240)
        #expect(graph.messages.contains { $0.id == "e0" && $0.active })
        #expect(!graph.messages.contains { $0.resourceID == "prose" })
        #expect(graph.station(endpoint.id)?.status == .running)
        var map = TubeMapState()
        map.reconcile(graph, now: 100)
        let original = map.positions
        var changed = graph
        changed.stations.append(
            TubeStation(
                endpoint: AgentEndpoint(id: "new", resourceID: "new", name: "New", kind: .agent)))
        map.reconcile(changed, now: 101)
        for (id, position) in original { #expect(map.positions[id] == position) }
        let rect = Rect(0, 0, 850, 500), viewport = AgentTubeLayout.viewport(in: rect)
        var list = DisplayList(width: 850, height: 500)
        AgentTubeLayout.draw(graph, state: map, now: 110, reduceMotion: true, in: rect, into: &list)
        for hit in list.hits where [.tubeMessage, .tubeStation, .tubeRoute].contains(hit.action) {
            #expect(hit.rect.x >= viewport.x && hit.rect.y >= viewport.y)
            #expect(hit.rect.x + hit.rect.width <= viewport.x + viewport.width)
            #expect(hit.rect.y + hit.rect.height <= viewport.y + viewport.height)
        }
        let complete = AgentTubeGraph(
            workspaceID: "w", stations: graph.stations,
            messages: graph.messages.filter { !$0.active })
        var still = TubeMapState()
        still.reconcile(complete, now: 100)
        #expect(!still.animates(complete, now: 110))
        #expect(still.positions.count == complete.stations.count)
    }
    @Test func oldDocumentsDefaultToTreeAndTrafficIsOptional() throws {
        #expect(
            try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8))
                .navigationPresentation == .tree)
        var settings = UserSettings()
        settings.navigationPresentation = .tube
        #expect(
            try JSONDecoder().decode(UserSettings.self, from: JSONEncoder().encode(settings))
                .navigationPresentation == .tube)
        let node = ResourceNode(title: "Legacy", content: .conversation)
        #expect(
            try WireCodec.decoder().decode(
                ResourceNode.self, from: WireCodec.encoder().encode(node)
            ).communications == nil)
    }
}
