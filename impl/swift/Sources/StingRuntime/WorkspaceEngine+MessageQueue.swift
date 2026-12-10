import Foundation
import StingProtocol
import StingProviders

private enum QueueDiagnostic {
    static let startFailed = "Message could not be started."
    static let unavailable = "The queued message or its context is unavailable."
    static let modelRequired = "Connect a model before queuing messages."
    static let full = "The message queue is full."
    static let chatCreationFailed = "Couldn’t start a new conversation."
    static let resourceChatCreationFailed = "Couldn’t create a conversation for this resource."
    static let receiptsFull = "The message queue is full of active run receipts."
    static let alreadyStarted = "This message has already started."
    static let invalidDecisionContext = "Could not prepare the conversation for the decision model."
    static let decisionModelMissing = "No Decisions model is configured."
}

extension WorkspaceEngine {
    private func queueRoot(_ message: QueuedMessage) -> String {
        ConversationDestination.queueRoot(for: message, snapshot: state)
    }
    func activeQueueReply(root: String) -> ResourceNode? {
        let index = WorkspaceIndex(state)
        let isAgent = index.node(root)?.content.kind == .agent
        return state.nodes.last { node in
            guard node.status == .running, node.isChatMessage, node.actionCall == nil, operations[node.id] != nil else { return false }
            if isAgent, node.communications?.contains(where: { $0.kind == .reply && $0.source.resourceID == root }) == true {
                return true
            }
            return SessionIdentity.root(for: node.id, snapshot: state, index: index) == root
        }
    }
    func queued(_ id: String) -> QueuedMessage? {
        state.messageQueue?.first { $0.id == id }
    }
    func updateQueued(_ id: String, _ change: (inout QueuedMessage) -> Void) {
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
    func waitForMessageQueue() async {
        let token = UUID()
        await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume() }
                else { messageQueueWaiters[token] = continuation }
            }
        }, onCancel: {
            Task { await self.cancelQueueWait(token) }
        }, isolation: self)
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
                throw WorkspaceError.invalid(entry.detail ?? QueueDiagnostic.startFailed)
            }
            await waitForMessageQueue()
        }
    }

    func enqueueMessage(_ request: QueuedMessage, handoff: AgentCommunication? = nil) async throws -> String {
        guard state.node(request.parentID) != nil,
            !request.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            request.text.utf8.count <= 262_144,
            request.contextIDs.allSatisfy({ state.node($0) != nil })
        else { throw WorkspaceError.invalid(QueueDiagnostic.unavailable) }
        if handoff == nil, ChatCompactionCommand.matches(request.text) {
            return try await compactChat(request)
        }
        guard let provider = request.providerID, modelsAvailable(provider) else {
            throw WorkspaceError.invalid(QueueDiagnostic.modelRequired)
        }
        guard queued(request.id) == nil else { return request.id } // idempotent retries
        guard (state.messageQueue ?? []).filter({ !$0.status.isTerminal }).count < 64 else {
            throw WorkspaceError.invalid(QueueDiagnostic.full)
        }
        var entry = request
        entry.handoff = handoff // Only an authorized registry invocation supplies this record.
        entry.resultID = nil; entry.detail = nil; entry.decision = nil
        // Establish the session before publishing a queue entry. The source file
        // remains referenced material; all follow-ups share the chat's identity.
        if entry.startsNewConversation == true {
            guard let chat = try await apply(.create(parentID: entry.parentID,
                title: String(entry.text.prefix(65)), content: .conversation))
            else { throw WorkspaceError.invalid(QueueDiagnostic.chatCreationFailed) }
            entry.parentID = chat
        } else if SessionIdentity.root(for: entry.parentID, snapshot: state) == nil {
            let sourceID = entry.parentID
            if let existing = ConversationDestination.existing(for: sourceID, snapshot: state) {
                entry.parentID = existing
            } else {
                guard let chat = try await apply(.create(
                    parentID: sourceID, title: String(entry.text.prefix(65)), content: .conversation))
                else { throw WorkspaceError.invalid(QueueDiagnostic.resourceChatCreationFailed) }
                entry.parentID = chat
            }
            if state.node(sourceID)?.content != .workspace {
                entry.contextIDs = Array(Set(entry.contextIDs + [sourceID])).sorted()
            }
        }
        let root = queueRoot(entry)
        entry.continuationID = activeQueueReply(root: root)?.id
        let pending = (state.messageQueue ?? []).filter {
            !$0.status.isTerminal && queueRoot($0) == root
        }
        entry.predecessorID = pending.last { $0.action != .subtask }?.id
        let dispatchNow = (entry.action == nil || entry.action == .wait)
            && entry.continuationID == nil && pending.isEmpty
        if dispatchNow {
            entry.action = .wait
            entry.status = .running
        } else {
            entry.status = entry.action == nil ? .deciding : .waiting
        }
        entry.createdAt = handoff?.createdAt ?? Date(); entry.updatedAt = entry.createdAt
        entry.handoff?.mailboxBlockerID = pending.last(where: { $0.action != .subtask }).map { $0.resultID ?? $0.id } ?? entry.continuationID
        // Keep a bounded audit trail, without dropping any live requests.
        var history = state.messageQueue ?? []
        let referenced = Set(history.filter { !$0.status.isTerminal }.compactMap(\.predecessorID))
        if history.count >= 256 {
            guard let index = history.firstIndex(where: { receipt in
                receipt.status.isTerminal && !referenced.contains(receipt.id)
                    && state.node(receipt.handoff?.originOperationID)?.status != .running
            }) else { throw WorkspaceError.invalid(QueueDiagnostic.receiptsFull) }
            history.remove(at: index)
        }
        history.append(entry)
        state.messageQueue = history
        // The enqueue mutation already owns the gate. Start an idle chat here so
        // the first published queue record includes its reply and a retry sees it.
        if dispatchNow {
            do { try await startQueuedReply(entry, destination: entry.parentID) }
            catch { await failQueuedMessage(entry.id, error: error) }
        } else {
            scheduleQueuedMessage(entry.id)
            await publish(barrier: true)
        }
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
        guard let entry = queued(id), entry.handoff == nil, !entry.status.isTerminal, entry.resultID == nil,
            entry.status != .interrupting && entry.status != .running
        else { throw WorkspaceError.invalid(QueueDiagnostic.alreadyStarted) }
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
                            reason: QueueDiagnostic.invalidDecisionContext)
                    }
                } else {
                    decision = .init(action: .wait, source: .unavailable,
                        reason: QueueDiagnostic.decisionModelMissing)
                }
            }
            guard current(id, generation) != nil else { return }
            updateQueued(id) { $0.action = decision?.action ?? .wait; $0.decision = decision; $0.status = .waiting }
            // Idle requests proceed directly to the durable send below.
            if decision != nil { await publish() }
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
                        $0.id != id && (($0.status == .running && $0.resultID == nil)
                                || ($0.status == .interrupting && preceding.contains($0.id)))
                            && queueRoot($0) == root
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
            try await mutate {
                guard self.current(id, generation) != nil else { throw CancellationError() }
                // Another sender can acquire the mutation gate after the mailbox wakes.
                if entry.handoff != nil, self.activeQueueReply(root: root) != nil {
                    self.updateQueued(id) { $0.status = .waiting }
                    self.scheduleQueuedMessage(id)
                    return
                }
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
                try await self.startQueuedReply(entry, destination: destination)
            }
        } catch {
            guard current(id, generation) != nil else { return }
            await failQueuedMessage(id, error: error)
        }
    }

    private func startQueuedReply(_ entry: QueuedMessage, destination: String) async throws {
        _ = try await apply(.send(parentID: destination, text: entry.text,
            providerID: entry.providerID, contextIDs: entry.contextIDs,
            approvalMode: entry.approvalMode, options: entry.options,
            conversationParentID: entry.conversationParentID), trafficSender: entry.handoff?.source,
            trafficOrigin: entry.handoff?.originOperationID, trafficRoot: entry.handoff?.rootOperationID, queueEntry: entry)
    }

    private func failQueuedMessage(_ id: String, error: any Error) async {
        updateQueued(id) {
            $0.status = error is CancellationError ? .cancelled : .failed
            $0.detail = error.localizedDescription
        }
        await publish(barrier: true)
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
                + (references.isEmpty ? "" : AgentPrompt.referenceSeparator + references))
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
                switch node.status {
                case .complete: $0.status = .complete
                case .cancelled: $0.status = .cancelled
                default: $0.status = .failed
                }
                if $0.status == .failed { $0.detail = node.output }
            }
        }
        wakeMessageQueue()
    }
}
