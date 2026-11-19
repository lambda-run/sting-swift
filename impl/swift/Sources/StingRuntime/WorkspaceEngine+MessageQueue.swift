import Foundation
import StingProtocol
import StingProviders

extension WorkspaceEngine {
    private func queueRoot(_ message: QueuedMessage) -> String {
        ConversationDestination.queueRoot(for: message, snapshot: state)
    }
    private func activeQueueReply(root: String) -> ResourceNode? {
        state.nodes.last {
            $0.status == .running && $0.isChatMessage && $0.actionCall == nil
                && operations[$0.id] != nil
                && SessionIdentity.root(for: $0.id, snapshot: state) == root
        }
    }
    private func queued(_ id: String) -> QueuedMessage? {
        state.messageQueue?.first { $0.id == id }
    }
    private func updateQueued(_ id: String, _ change: (inout QueuedMessage) -> Void) {
        guard let i = state.messageQueue?.firstIndex(where: { $0.id == id }) else { return }
        change(&state.messageQueue![i])
        state.messageQueue![i].updatedAt = Date()
        if state.messageQueue![i].status.isTerminal {
            messageQueueGenerations[id] = nil
            messageQueueTasks[id] = nil
        }
        wakeMessageQueue()
    }
    func wakeMessageQueue() {
        let waiters = Array(messageQueueWaiters.values)
        messageQueueWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }
    private func waitForMessageQueue() async {
        let token = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume() }
                else { messageQueueWaiters[token] = continuation }
            }
        } onCancel: {
            Task { await self.cancelQueueWait(token) }
        }
    }
    private func cancelQueueWait(_ token: UUID) {
        messageQueueWaiters.removeValue(forKey: token)?.resume()
    }

    func awaitQueuedMessageResult(_ id: String) async throws -> String? {
        while true {
            try Task.checkCancellation()
            guard let entry = queued(id) else { throw CancellationError() }
            if let result = entry.resultID { return result }
            if entry.status.isTerminal {
                if entry.status == .cancelled { throw CancellationError() }
                throw WorkspaceError.invalid(entry.detail ?? "Message could not be started.")
            }
            await waitForMessageQueue()
        }
    }

    func enqueueMessage(_ request: QueuedMessage) async throws -> String {
        guard state.node(request.parentID) != nil,
            !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            request.text.utf8.count <= 262_144,
            request.contextIDs.allSatisfy({ state.node($0) != nil })
        else { throw WorkspaceError.invalid("The queued message or its context is unavailable.") }
        guard let provider = request.providerID, modelsAvailable(provider) else {
            throw WorkspaceError.invalid("Connect a model before queuing messages.")
        }
        guard queued(request.id) == nil else { return request.id } // idempotent retries
        guard (state.messageQueue ?? []).filter({ !$0.status.isTerminal }).count < 64 else {
            throw WorkspaceError.invalid("The message queue is full.")
        }
        var entry = request
        entry.resultID = nil; entry.detail = nil; entry.decision = nil
        // Establish the session before publishing a queue entry. The source file
        // remains referenced material; all follow-ups share the chat's identity.
        if SessionIdentity.root(for: entry.parentID, snapshot: state) == nil {
            let sourceID = entry.parentID
            if let existing = ConversationDestination.existing(for: sourceID, snapshot: state) {
                entry.parentID = existing
            } else {
                guard let chat = try await apply(.create(
                    parentID: sourceID, title: String(entry.text.prefix(65)), content: .conversation))
                else { throw WorkspaceError.invalid("Couldn’t create a conversation for this resource.") }
                entry.parentID = chat
            }
            entry.contextIDs = Array(Set(entry.contextIDs + [sourceID])).sorted()
        }
        let root = queueRoot(entry)
        entry.continuationID = activeQueueReply(root: root)?.id
        entry.predecessorID = (state.messageQueue ?? []).last {
            !$0.status.isTerminal && $0.action != .subtask && queueRoot($0) == root
        }?.id
        entry.status = entry.action == nil ? .deciding : .waiting
        entry.createdAt = Date(); entry.updatedAt = entry.createdAt
        // Keep a bounded audit trail, without dropping any live requests.
        var history = state.messageQueue ?? []
        let referenced = Set(history.filter { !$0.status.isTerminal }.compactMap(\.predecessorID))
        if history.count >= 256, let index = history.firstIndex(where: {
            $0.status.isTerminal && !referenced.contains($0.id)
        }) {
            history.remove(at: index)
        }
        history.append(entry)
        state.messageQueue = history
        scheduleQueuedMessage(entry.id)
        await publish(barrier: true)
        return entry.id
    }

    private func scheduleQueuedMessage(_ id: String) {
        messageQueueTasks[id]?.cancel()
        let generation = UUID()
        messageQueueGenerations[id] = generation
        messageQueueTasks[id] = Task { [weak self] in
            await self?.runQueuedMessage(id, generation: generation)
        }
        wakeMessageQueue()
    }

    func routeQueuedMessage(id: String, action: MessageQueueAction) async throws {
        guard let entry = queued(id), !entry.status.isTerminal, entry.resultID == nil,
            entry.status != .interrupting && entry.status != .running
        else { throw WorkspaceError.invalid("This message has already started.") }
        for owner in Array(messageUpdates.keys) { messageUpdates[owner]?.removeAll { $0 == id } }
        updateQueued(id) { $0.action = action; $0.status = .waiting; $0.detail = nil; $0.decision = nil }
        scheduleQueuedMessage(id)
        await publish(barrier: true)
    }

    func cancelQueuedMessage(id: String) async throws {
        guard let entry = queued(id), !entry.status.isTerminal else { return }
        messageQueueTasks[id]?.cancel()
        messageQueueTasks[id] = nil; messageQueueGenerations[id] = nil
        for owner in Array(messageUpdates.keys) { messageUpdates[owner]?.removeAll { $0 == id } }
        updateQueued(id) { $0.status = .cancelled }
        if let result = entry.resultID, state.node(result)?.status == .running {
            _ = try await apply(.cancel(id: result))
        }
        await publish(barrier: true)
    }

    private func current(_ id: String, _ generation: UUID) -> QueuedMessage? {
        guard !Task.isCancelled, messageQueueGenerations[id] == generation,
            let entry = queued(id), !entry.status.isTerminal else { return nil }
        return entry
    }

    private func runQueuedMessage(_ id: String, generation: UUID) async {
        defer {
            if messageQueueGenerations[id] == generation { messageQueueTasks[id] = nil }
        }
        guard var entry = current(id, generation) else { return }
        let root = queueRoot(entry)
        if entry.action == nil {
            var decision: MessageQueueDecision?
            if let active = activeQueueReply(root: root) {
                if let model = defaultDecisionModel() {
                    let recent = (state.ancestors(of: active.id) + [active]).suffix(6).map { node in
                        var item = ["text": String(node.content.text.suffix(2000)),
                            "status": node.status.rawValue, "kind": node.content.kind.rawValue]
                        if case .message(let role, _) = node.content { item["role"] = role.rawValue }
                        return item
                    }
                    let actions = state.children(of: active.id).suffix(5).map {
                        ["action": $0.title, "status": $0.status.rawValue]
                    }
                    let waiting = (state.messageQueue ?? []).filter {
                        $0.id != id && !$0.status.isTerminal && queueRoot($0) == root
                    }.map { String($0.text.prefix(500)) }
                    let data: [String: Any] = ["incoming": String(entry.text.prefix(8000)),
                        "recent": recent, "operations": actions, "waiting": waiting]
                    if let json = try? JSONSerialization.data(withJSONObject: data) {
                        decision = await MessageQueueClassifier.evaluate(
                            context: String(decoding: json, as: UTF8.self), model: model)
                    } else {
                        decision = .init(action: .wait, source: .invalid,
                            reason: "Could not prepare the conversation for the decision model.")
                    }
                } else {
                    decision = .init(action: .wait, source: .unavailable,
                        reason: "No Decisions model is configured.")
                }
            }
            guard current(id, generation) != nil else { return }
            updateQueued(id) { $0.action = decision?.action ?? .wait; $0.decision = decision; $0.status = .waiting }
            await publish()
        }
        guard let fresh = current(id, generation) else { return }
        entry = fresh
        if entry.action == .update, let active = activeQueueReply(root: root) {
            updateQueued(id) { $0.status = .updating }
            messageUpdates[active.id, default: []].append(id)
            await publish(barrier: true)
            return
        }
        do {
            if entry.action == .interrupt {
                updateQueued(id) { $0.status = .interrupting }
                while current(id, generation) != nil {
                    let entries = state.messageQueue ?? []
                    let preceding = Set(entries.prefix { $0.id != id }.map(\.id))
                    let reserved = entries.contains {
                        $0.id != id && queueRoot($0) == root
                            && (($0.status == .running && $0.resultID == nil)
                                || ($0.status == .interrupting && preceding.contains($0.id)))
                    }
                    if !reserved { break }
                    await waitForMessageQueue()
                }
                guard current(id, generation) != nil else { return }
                if let active = activeQueueReply(root: root) {
                    entry.continuationID = active.id
                    let work = operations[active.id]
                    _ = try await mutate { try await self.apply(.cancel(id: active.id)) }
                    await work?.value // replacement cannot race the old worker's cleanup
                }
            }
            if entry.action != .subtask && entry.action != .interrupt {
                while current(id, generation) != nil {
                    if let active = activeQueueReply(root: root) { entry.continuationID = active.id }
                    let earlier = (state.messageQueue ?? []).prefix { $0.id != id }.contains {
                        !$0.status.isTerminal && $0.action != .subtask && queueRoot($0) == root
                    }
                    let interrupting = (state.messageQueue ?? []).contains {
                        $0.id != id && $0.status == .interrupting && queueRoot($0) == root
                    }
                    if !earlier && !interrupting && activeQueueReply(root: root) == nil { break }
                    await waitForMessageQueue()
                }
            }
            guard current(id, generation) != nil else { return }
            updateQueued(id) { $0.status = .running }
            let result: String? = try await mutate {
                guard self.current(id, generation) != nil else { throw CancellationError() }
                var destination = entry.parentID
                if entry.action == .subtask {
                    destination = try await self.apply(.create(
                        parentID: self.activeQueueReply(root: root)?.id ?? entry.parentID,
                        title: "Subtask: " + String(entry.text.prefix(55)), content: .conversation))
                        ?? entry.parentID
                } else {
                    destination = entry.continuationID ?? destination
                    // A higher-priority interrupt can finish before this waiter
                    // wakes. Continue its result even if we never observed it running.
                    if entry.continuationID != nil || entry.predecessorID != nil,
                        let latest = (self.state.messageQueue ?? []).compactMap({ queued -> ResourceNode? in
                            guard queued.id != id, queued.action != .subtask,
                                self.queueRoot(queued) == root,
                                let result = queued.resultID else { return nil }
                            return self.state.node(result)
                        }).max(by: { $0.createdAt < $1.createdAt }),
                        latest.createdAt >= (self.state.node(destination)?.createdAt ?? .distantPast) {
                        destination = latest.id
                    }
                    var previous = entry.predecessorID
                    var visited = Set<String>()
                    while let id = previous, visited.insert(id).inserted, let predecessor = self.queued(id) {
                        if let result = predecessor.resultID, predecessor.action != .subtask {
                            if (self.state.node(result)?.createdAt ?? .distantPast)
                                >= (self.state.node(destination)?.createdAt ?? .distantPast) {
                                destination = result
                            }
                            break
                        }
                        previous = predecessor.predecessorID
                    }
                }
                return try await self.apply(.send(
                    parentID: destination, text: entry.text, providerID: entry.providerID,
                    contextIDs: entry.contextIDs, approvalMode: entry.approvalMode,
                    options: entry.options, conversationParentID: entry.conversationParentID))
            }
            guard current(id, generation) != nil else {
                if let result {
                    // Cancellation may arrive during the send's persistence await, before resultID is attached.
                    let cleanup = Task { try? await self.send(.cancel(id: result)) }
                    _ = await cleanup.value
                }
                return
            }
            updateQueued(id) { $0.resultID = result }
            await reconcileMessageQueue()
            await publish(barrier: true)
        } catch {
            guard current(id, generation) != nil else { return }
            updateQueued(id) {
                $0.status = error is CancellationError ? .cancelled : .failed
                $0.detail = error.localizedDescription
            }
            await publish(barrier: true)
        }
    }

    func takeMessageUpdates(for owner: String) async -> [ModelTurn] {
        guard state.node(owner)?.status == .running else { return [] }
        let ids = messageUpdates.removeValue(forKey: owner) ?? []
        var turns: [ModelTurn] = []
        for id in ids {
            guard let entry = queued(id), entry.status == .updating else { continue }
            let references = entry.contextIDs.compactMap { state.node($0) }.map {
                "Resource: \($0.title) [\($0.id)]\n\(String($0.content.text.prefix(4000)))"
            }.joined(separator: "\n")
            let turn = ModelTurn(role: .user, content: entry.text
                + (references.isEmpty ? "" : "\n\nReferenced data:\n" + references))
            turns.append(turn)
            // Persist before acknowledging, so the update survives later failure/cancellation.
            if let i = state.nodes.firstIndex(where: { $0.id == owner }) {
                state.nodes[i].modelTurns = (state.nodes[i].modelTurns ?? []) + [turn]
            }
            updateQueued(id) { $0.status = .applied; $0.resultID = owner }
        }
        if !turns.isEmpty {
            if let i = state.nodes.firstIndex(where: { $0.id == owner }),
                case .message(let role, let body) = state.nodes[i].content,
                !body.isEmpty, !body.hasSuffix("\n\n") {
                state.nodes[i].content = .message(role: role, body: body + "\n\n")
            }
            await publish(barrier: true)
        }
        return turns
    }

    func reconcileMessageQueue() async {
        // A reply may finish between decision and delivery. Preserve the update as a follow-up.
        for owner in Array(messageUpdates.keys) where state.node(owner)?.status != .running {
            let pending = messageUpdates.removeValue(forKey: owner) ?? []
            for id in pending where queued(id)?.status == .updating {
                updateQueued(id) { $0.action = .wait; $0.status = .waiting }
                scheduleQueuedMessage(id)
            }
        }
        for entry in state.messageQueue ?? [] where entry.status == .running {
            guard let id = entry.resultID, let node = state.node(id), node.status != .running else { continue }
            updateQueued(entry.id) {
                $0.status = node.status == .complete ? .complete
                    : node.status == .cancelled ? .cancelled : .failed
                if $0.status == .failed { $0.detail = node.output }
            }
        }
        wakeMessageQueue()
    }
}
