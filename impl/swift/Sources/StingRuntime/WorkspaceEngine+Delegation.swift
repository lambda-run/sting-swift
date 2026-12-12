import Foundation
import StingProtocol

private enum DelegationText {
    static let sendDescription = "Send a concrete task to an existing workspace agent and wait for its reply."
    static let delegateDescription = "Enqueue work for an existing workspace agent and return its operationID. Dispatch independent work before calling \(BuiltinAction.agentJoin.rawValue)."
    static let joinDescription = "Wait for all listed delegations owned by this run and return an outcome for each, in request order."
    static let invalidMessage = "Agent messages must contain 1–32768 bytes of text."
    static let invalidJoin = "Join requires distinct delegation IDs owned by this active run."
    static func incomplete(detail: String) -> String {
        "Agent handoff did not complete. " + detail
    }
    static func waitCycle(_ chain: [String]) -> String {
        "Agent wait cycle: " + chain.joined(separator: " → ")
    }
}

extension WorkspaceEngine {
    func registerDelegationActions(in registry: ActionRegistry) async throws {
        let resource = ActionField.resourceID.rawValue
        let text = ActionField.text.rawValue
        for action in [BuiltinAction.agentSend, .agentDelegate] {
            let description =
                action == .agentSend
                ? DelegationText.sendDescription
                : DelegationText.delegateDescription
            try await registry.register(
                ActionSpec(
                    name: action.rawValue, description: description,
                    effect: .network, fields: [resource: .string, text: .string]),
                validate: { args, context in
                    _ = try await self.validateAgentHandoff(
                        to: args[resource]!.string!, context: context)
                    try Self.validateHandoffText(args[text]!.string!)
                }
            ) { args, context in
                let id = try await self.delegate(
                    to: args[resource]!.string!, text: args[text]!.string!, context: context)
                if action == .agentSend {
                    return try await self.receiveHandoff(id, context: context)
                }
                return .object([ActionField.operationID.rawValue: .string(id)])
            }
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.agentJoin.rawValue,
                description:
                    DelegationText.joinDescription,
                effect: .read, fields: [ActionField.operationIDs.rawValue: .stringArray])
        ) { args, context in
            .array(
                try await self.join(
                    args[ActionField.operationIDs.rawValue]!.strings!, context: context))
        }
    }

    private static func validateHandoffText(_ text: String) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            text.utf8.count <= 32_768
        else { throw WorkspaceError.invalid(DelegationText.invalidMessage) }
    }

    private func delegate(to target: String, text: String, context: ActionContext) async throws
        -> String
    {
        try await mutate {
            let (reply, provider) = try self.validateAgentHandoff(to: target, context: context)
            let index = WorkspaceIndex(self.state)
            let destination = AgentTraffic.agent(
                for: target, providerID: provider, snapshot: self.state, index: index)
            let request = QueuedMessage(
                parentID: target, text: text, providerID: provider,
                contextIDs: (AgentTask.owner(of: target, index: index)?.task?.contextIDs ?? [])
                    .filter { index.node($0) != nil },
                approvalMode: .ask)
            var handoff = AgentCommunication(
                id: request.id + ":handoff", source: reply.source,
                destination: destination, kind: .handoff, rootOperationID: reply.rootOperationID,
                originOperationID: context.ownerID)
            handoff.deliveryID = request.id
            return try await self.enqueueMessage(request, handoff: handoff)
        }
    }

    private func receiveHandoff(_ id: String, context: ActionContext) async throws -> ActionValue {
        do {
            let outcomes = try await join([id], context: context)
            guard case .object(let result) = outcomes[0],
                result[ActionField.status.rawValue]
                    == .string(QueuedMessage.Status.complete.rawValue)
            else {
                throw WorkspaceError.invalid(
                    DelegationText.incomplete(detail: queued(id)?.detail ?? ""))
            }
            return outcomes[0]
        } catch {
            try? await mutate { try await self.cancelQueuedMessage(id: id) }
            throw error
        }
    }

    /// A queued delivery depends on its FIFO predecessor and the agent's occupied slot.
    /// A running reply can itself depend on deliveries. Both edges participate in cycle checks.
    private func waitChain(from id: String, to owner: String, visited: inout Set<String>)
        -> [String]?
    {
        if id == owner { return [owner] }
        guard visited.insert(id).inserted else { return nil }
        var dependencies: [String] = []
        if let entry = queued(id), !entry.status.isTerminal {
            if let run = entry.resultID {
                dependencies.append(run)
            } else {
                let index = WorkspaceIndex(state)
                let root = ConversationDestination.queueRoot(
                    for: entry, snapshot: state, index: index)
                let preceding = (state.messageQueue ?? []).prefix { $0.id != entry.id }
                if let predecessor = preceding.last(where: {
                    !$0.status.isTerminal && $0.action != .subtask
                        && ConversationDestination.queueRoot(for: $0, snapshot: state, index: index)
                            == root
                }) {
                    dependencies.append(predecessor.id)
                }
                if let active = activeQueueReply(root: root) {
                    dependencies.append(active.id)
                }
            }
        } else if state.node(id)?.status == .running {
            for node in state.children(of: id) where node.agentJoin?.settledAt == nil {
                dependencies += node.agentJoin?.deliveries ?? []
            }
        }
        for next in dependencies {
            if let chain = waitChain(from: next, to: owner, visited: &visited) {
                return [id] + chain
            }
        }
        return nil
    }

    private func join(_ ids: [String], context: ActionContext) async throws -> [ActionValue] {
        guard let owner = context.ownerID, let invocation = context.invocationID,
            case .model = context.origin, state.node(owner)?.status == .running,
            !ids.isEmpty, ids.count <= 32, Set(ids).count == ids.count,
            ids.allSatisfy({ queued($0)?.handoff?.originOperationID == owner }),
            let callNode = state.children(of: owner).first(where: {
                $0.actionCall?.id == invocation
            }),
            let position = state.nodes.firstIndex(where: { $0.id == callNode.id })
        else {
            throw WorkspaceError.invalid(
                DelegationText.invalidJoin)
        }
        for id in ids {
            var visited = Set<String>()
            if let chain = waitChain(from: id, to: owner, visited: &visited) {
                throw WorkspaceError.invalid(
                    DelegationText.waitCycle([owner] + chain))
            }
        }
        state.nodes[position].agentJoin = AgentJoinInterval(deliveries: ids)
        await publish(barrier: true)
        do {
            while !ids.allSatisfy({ queued($0)?.status.isTerminal == true }) {
                try Task.checkCancellation()
                guard state.node(owner)?.status == .running, ids.allSatisfy({ queued($0) != nil })
                else { throw CancellationError() }
                await waitForMessageQueue()
            }
            try Task.checkCancellation()
            let outcomes = try ids.map { id -> ActionValue in
                guard let entry = queued(id), let handoff = entry.handoff else {
                    throw CancellationError()
                }
                let reply = entry.resultID.flatMap { state.node($0) }
                let content =
                    entry.status == .complete
                    ? reply?.content.text ?? "" : entry.detail ?? reply?.output ?? ""
                // Bound the aggregate result as well as each individual reply.
                let bytes = content.utf8.prefix(min(32_768, 192_000 / ids.count))
                return .object([
                    ActionField.operationID.rawValue: .string(id),
                    ActionField.resourceID.rawValue: .string(handoff.destination.resourceID),
                    ActionField.responseID.rawValue: reply.map { .string($0.id) } ?? .null,
                    ActionField.status.rawValue: .string(entry.status.rawValue),
                    ActionField.content.rawValue: .string(String(decoding: bytes, as: UTF8.self)),
                    ActionField.truncated.rawValue: .bool(bytes.count < content.utf8.count),
                ])
            }
            await settleJoin(callNode.id)
            return outcomes
        } catch {
            await settleJoin(callNode.id)
            throw error
        }
    }

    private func settleJoin(_ id: String) async {
        if let index = state.nodes.firstIndex(where: { $0.id == id }),
            state.nodes[index].agentJoin?.settledAt == nil
        {
            state.nodes[index].agentJoin?.settledAt = Date()
            await publish(barrier: true)
        }
    }

    func cancelOwnedDelegations(of owner: String) async {
        let entries = (state.messageQueue ?? []).filter {
            !$0.status.isTerminal && $0.handoff?.originOperationID == owner
        }
        for entry in entries { try? await cancelQueuedMessage(id: entry.id) }
    }
}
