import Foundation
import StingProtocol

extension WorkspaceEngine {
    func applyTaskChat(_ request: QueuedMessage) async throws -> String {
        guard let command = TaskChatCommand.parse(request.text), UUID(uuidString: request.id) != nil,
            state.node(request.parentID) != nil, request.text.utf8.count <= 65_536
        else { throw WorkspaceError.invalidTaskChatCommand }
        let receiptID = "task-chat-" + request.id
        if let previous = state.node(receiptID) {
            guard let message = state.node(previous.parentID),
                message.content == .message(role: .user, body: request.text) else {
                throw WorkspaceError.taskChatRequestIDInUse
            }
            return previous.id
        }

        let result = try await performTaskCommand(command, request: request, queueID: receiptID)
        let reply: String
        switch result {
        case .open(let id): return id
        case .message(let body, _): reply = body
        }
        let currentTask = AgentTask.owner(of: request.parentID, index: WorkspaceIndex(state))
        let parent: String
        if request.startsNewConversation == true || SessionIdentity.root(for: request.parentID, snapshot: state) == nil {
            let scope = currentTask?.parentID ?? request.parentID
            let chat = ResourceNode(parentID: scope, title: "Task commands", content: .conversation)
            state.nodes.append(chat)
            parent = chat.id
        } else {
            parent = ConversationContinuation.parent(for: request.parentID, snapshot: state)
        }
        let message = ResourceNode(parentID: parent, title: String(request.text.prefix(65)),
            content: .message(role: .user, body: request.text))
        let response = ResourceNode(id: receiptID, parentID: message.id, title: WorkspaceChatReceipt.author,
            content: .message(role: .assistant, body: reply), status: .complete)
        state.nodes += [message, response]
        await publish(barrier: true)
        return response.id
    }

    private enum TaskCommandResult {
        case message(String, taskID: String?)
        case open(String)
    }

    private func performTaskCommand(
        _ command: TaskChatCommand, request: QueuedMessage, queueID: String
    ) async throws -> TaskCommandResult {
        let index = WorkspaceIndex(state)
        let workspace = AgentTraffic.workspace(for: request.parentID, index: index)
        let currentTask = AgentTask.owner(of: request.parentID, index: index)
        func task(_ id: String?) throws -> ResourceNode {
            let target = id.flatMap(index.node) ?? (id == nil ? currentTask : nil)
            guard let target, target.task != nil,
                AgentTraffic.workspace(for: target.id, index: index) == workspace else {
                throw WorkspaceError.workspaceTaskRequired
            }
            return target
        }
        func coordinator(_ target: ResourceNode) throws -> ResourceNode {
            guard let node = index.node(target.task?.coordinatorID), case .agent = node.content else {
                throw WorkspaceError.taskCoordinatorUnavailable
            }
            return node
        }
        func summary(_ node: ResourceNode) -> String {
            let execution = node.task?.isolation.map { $0.title + " VM" } ?? "Workspace"
            return "\(node.title) · \(AgentTask.status(of: node, snapshot: state, index: index)) · \(execution) · `\(node.id)`"
        }

        let reply: String
        var resultID: String?
        switch command {
        case .invalid, .help:
            let help = """
                - `/task start <objective>` starts a team in the current workspace.
                - `/task start --vm freestyle <objective>` or `/task start --vm boat <objective>` starts a team in a disposable VM. Connect a provider in Settings > VM Providers.
                - `/task list` shows recent tasks and their IDs.
                - `/task status [id]` shows the current status and latest response.
                - `/task open [id]` opens the coordinator’s chat.
                - `/task stop [id]` stops the task and its queued work.
                - `/task continue <id> <message>` sends a follow-up to the coordinator.
                """
            reply = command == .invalid ? "Check the command syntax.\n\n" + help : help
        case .list:
            let tasks = state.nodes.reversed().lazy.filter {
                $0.task != nil && AgentTraffic.workspace(for: $0.id, index: index) == workspace
            }.prefix(20)
            reply = tasks.isEmpty ? "There are no tasks in this workspace."
                : tasks.map { "- " + summary($0) }.joined(separator: "\n")
        case .status(let id):
            let target = try task(id)
            resultID = target.id
            let latest = index.node(target.task?.activeOperationID)
            let body = latest.map { [$0.content.text, $0.output].filter { !$0.isEmpty }.joined(separator: "\n") } ?? ""
            reply = summary(target) + (body.isEmpty ? "" : "\n\n" + String(body.prefix(4_000)))
        case .open(let id):
            let target = try task(id)
            return .open(try index.node(target.task?.activeOperationID)?.id ?? coordinator(target).id)
        case .stop(let id):
            let target = try task(id)
            resultID = target.id
            let hasPending = (state.messageQueue ?? []).contains {
                !$0.status.isTerminal && AgentTask.owner(of: $0.parentID, index: index)?.id == target.id
            }
            if target.status == .running || hasPending {
                _ = try await apply(.cancel(id: target.id))
                reply = "Stopped \(target.title)."
            } else {
                reply = summary(target)
            }
        case .resume(let id, let text):
            let target = try task(id)
            resultID = target.id
            let recipient = try coordinator(target)
            guard case .agent(let provider) = recipient.content else {
                throw WorkspaceError.taskModelUnavailable
            }
            let references = Array(Set(request.contextIDs + (target.task?.contextIDs ?? [])))
                .filter { index.node($0) != nil }
            _ = try await enqueueMessage(QueuedMessage(
                id: queueID, parentID: recipient.id, text: text, providerID: provider,
                contextIDs: references, approvalMode: request.approvalMode,
                options: request.options, action: .wait))
            reply = "Sent a follow-up to \(target.title). Open its chat with `/task open \(id)`."
        case .start(let objective, let isolation):
            guard let provider = request.providerID else {
                throw WorkspaceError.taskStartModelRequired
            }
            let parent = currentTask?.parentID ?? request.parentID
            let references = Array(Set(request.contextIDs + [parent])).sorted()
            guard let id = try await apply(.startTask(
                parentID: parent, objective: objective, providerID: provider,
                contextIDs: references, approvalMode: request.approvalMode ?? .ask, isolation: isolation))
            else { throw WorkspaceError.taskStartFailed }
            resultID = id
            let started = isolation.map { "Starting a task in a \($0.title) VM." } ?? "Started a task."
            reply = started + " Open its chat with `/task open \(id)`."
        }

        return .message(reply, taskID: resultID)
    }

    func registerTaskActions(in registry: ActionRegistry) async throws {
        let id = "taskID", text = ActionField.text.rawValue, vm = "vmProvider"
        try await registry.register(
            ActionSpec(name: BuiltinAction.taskStart.rawValue,
                description: "Start a Coordinator, Builder and Reviewer for an objective explicitly requested by the user. Omit vmProvider for the workspace, or use freestyle or boat when the user selects that provider. A VM uses the connected account and is discarded after the run.",
                effect: .network, fields: [text: .string], optionalFields: [vm: .string])
        ) { arguments, context in
            let provider: TaskVMProvider?
            if let value = arguments[vm]?.string {
                guard let selected = TaskVMProvider(rawValue: value) else {
                    throw WorkspaceError.invalidTaskVMProvider
                }
                provider = selected
            } else {
                provider = nil
            }
            return try await self.invokeTaskTool(.start(arguments[text]!.string!, provider), context: context)
        }
        try await registry.register(
            ActionSpec(name: BuiltinAction.taskList.rawValue,
                description: "List recent tasks, their IDs, status, and execution environment in this workspace.",
                effect: .read, fields: [:])
        ) { _, context in
            try await self.invokeTaskTool(.list, context: context)
        }
        try await registry.register(
            ActionSpec(name: BuiltinAction.taskStatus.rawValue,
                description: "Check the current status and latest response of a task. Use an exact task ID from task_list or omit it inside that task.",
                effect: .read, fields: [:], optionalFields: [id: .string])
        ) { arguments, context in
            try await self.invokeTaskTool(.status(arguments[id]?.string), context: context)
        }
        try await registry.register(
            ActionSpec(name: BuiltinAction.taskStop.rawValue,
                description: "Stop a task and cancel its pending work. Use an exact task ID from task_list.",
                effect: .workspaceWrite, fields: [id: .string])
        ) { arguments, context in
            try await self.invokeTaskTool(.stop(arguments[id]!.string!), context: context)
        }
        try await registry.register(
            ActionSpec(name: BuiltinAction.taskContinue.rawValue,
                description: "Send a new message to a task’s coordinator. A busy coordinator queues it. Use an exact task ID from task_list.",
                effect: .workspaceWrite, fields: [id: .string, text: .string])
        ) { arguments, context in
            try await self.invokeTaskTool(.resume(arguments[id]!.string!, arguments[text]!.string!), context: context)
        }
    }

    private func invokeTaskTool(_ command: TaskChatCommand, context: ActionContext) async throws -> ActionValue {
        try await mutate {
            guard let owner = context.ownerID,
                let reply = try? self.scopedResource(owner, workspace: context.workspaceID),
                reply.status == .running, let provider = reply.modelProviderID,
                let session = SessionIdentity.root(for: owner, snapshot: self.state) else {
                throw WorkspaceError.taskChatRequired
            }
            let currentTask = AgentTask.owner(of: owner, index: WorkspaceIndex(self.state))
            if currentTask != nil {
                switch command {
                case .start, .stop, .resume:
                    throw WorkspaceError.taskManagementChatRequired
                default: break
                }
            }
            let request = QueuedMessage(parentID: session, text: "", providerID: provider,
                contextIDs: self.state.node(reply.parentID)?.contextIDs ?? [],
                approvalMode: context.approvalMode)
            let result = try await self.performTaskCommand(command, request: request, queueID: request.id)
            guard case .message(let text, let id) = result else {
                throw WorkspaceError.invalidTaskToolResult
            }
            return .object(["text": .string(text), "taskID": id.map(ActionValue.string) ?? .null])
        }
    }
}
