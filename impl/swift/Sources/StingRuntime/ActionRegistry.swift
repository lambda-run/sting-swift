import Foundation
import StingProtocol
import StingProviders

private enum ActionDiagnostic {
    static let invalidCall = "Invalid call ID or arguments"
    static let cancelled = "Action cancelled."
    static let registryClosed = "Action registry is shut down."
    static let reusedCallID = "Call ID reused with different arguments or context"
    static let argumentsTooLarge = "Action arguments exceed 128 KiB."
    static let declined = "User declined this action. Do not retry without a new user request."
    static let outputTooLarge = "Action output exceeds 1 MiB."
    static let invalidCommand = "Invalid Bash command."
    static let commandDirectoryRequired = "Specify a directory when targeting another resource."
    static let pinOutsideConversation = "Only pin outputs in the current conversation."
    static let missingPinState = "Missing pin state."
    static let invalidQuestion = "Enter a LocalModel question of at most 32768 bytes."
    static let fileChanged = "The file changed; read it again before editing."
    static let initialMessageTooLong = "An initial message must not exceed 32768 bytes."
    static let modelRequired = "Select a model before starting work in the new thread."
    static let chatCreationFailed = "The conversation was not created."
    static let commandStartFailed = "Command did not start."
    static let missingCommandOutput = "Missing command output."
    static let resourceOutsideWorkspace = "Resource is outside the active workspace."
    static let missingResourceIDs = "Missing resource IDs."
    static let selectionTooLarge = "Select a smaller group to remove."
    static let activeBranch = "Cannot remove the conversation branch performing this action."
    static let runningWork = "Stop running work before removing it."
    static let unsupportedRemoval = "This action only removes saved chats, notes and inactive history. Use the workspace controls for files and machines."
    static func invalidName(_ name: String) -> String {
        "Duplicate or invalid action name: \(name)"
    }
    static func unknownAction(_ name: String) -> String {
        "Unknown action: \(name)"
    }
}

/// Resolve omitted shell arguments before scope checks and approval.
private enum ChatCommand {
    static let bashPrefix = "/bin/bash -o pipefail -c "

    static func resolve(_ arguments: [String: ActionValue], context: ActionContext) throws -> [String: ActionValue] {
        var resolved = arguments
        let resource = ActionField.resourceID.rawValue, directory = ActionField.directory.rawValue
        let command = ActionField.command.rawValue, wait = ActionField.waitForOutput.rawValue
        let owner = context.ownerID ?? context.workspaceID
        let target = arguments[resource]?.string
        let path = arguments[directory]?.string
        if target == nil && path == nil {
            guard let script = arguments[command]?.string,
                !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                script.utf8.count <= 32_768, !script.contains("\0")
            else { throw WorkspaceError.invalid(ActionDiagnostic.invalidCommand) }
            resolved[command] = .string(bashPrefix + SSHCommandProvider.quote(script))
            if resolved[wait] == nil || resolved[wait] == .null { resolved[wait] = .bool(true) }
        }
        guard path != nil || target == nil || target == owner else {
            throw WorkspaceError.invalid(ActionDiagnostic.commandDirectoryRequired)
        }
        resolved[resource] = .string(target ?? owner)
        resolved[directory] = .string(path ?? context.shellDirectory ?? ".")
        return resolved
    }
}

/// All side effects need host authorization based on our registration, never model-supplied flags.
public actor ActionRegistry {
    public typealias Handler =
        @Sendable ([String: ActionValue], ActionContext) async throws -> ActionValue
    public typealias ResolveArguments = @Sendable ([String: ActionValue], ActionContext) throws -> [String: ActionValue]
    public typealias Preflight =
        @Sendable ([String: ActionValue], ActionContext) async throws -> Void
    public typealias Authorizer = @Sendable (ActionSpec, ActionCall, ActionContext) async -> Bool
    private struct Entry: Sendable {
        let spec: ActionSpec
        let resolve: ResolveArguments
        let preflight: Preflight
        let handler: Handler
    }
    private var entries: [String: Entry] = [:]
    private let authorize: Authorizer
    private struct Pending: Sendable {
        let fingerprint: Data
        let token: UUID
        let task: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<ActionResult, Never>]
        var cancelling = false
    }
    private struct Completed: Sendable {
        let fingerprint: Data
        let result: ActionResult
    }
    /// Encode field boundaries and the complete context, including authorization
    /// origin. Replays may share work only when they describe the same invocation.
    private struct InvocationIdentity: Encodable {
        let call: ActionCall
        let context: ActionContext
    }
    private var pending: [String: Pending] = [:]
    private var completed: [String: Completed] = [:]
    private var order: [String] = []
    private var isShuttingDown = false
    public init(authorize: @escaping Authorizer = { spec, _, _ in spec.effect == .read }) {
        self.authorize = authorize
    }
    public nonisolated static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 64 && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
    }
    public func register(
        _ spec: ActionSpec, resolve: @escaping ResolveArguments = { arguments, _ in arguments },
        validate: @escaping Preflight = { _, _ in }, handler: @escaping Handler
    ) throws {
        guard Self.validName(spec.name),
            entries[spec.name] == nil
        else { throw WorkspaceError.invalid(ActionDiagnostic.invalidName(spec.name)) }
        entries[spec.name] = Entry(spec: spec, resolve: resolve, preflight: validate, handler: handler)
    }
    public func catalog() -> [ActionSpec] {
        entries.values.map(\.spec).sorted { $0.name < $1.name }
    }
    /// Callers waiting for a result; zero does not imply handler cleanup is finished.
    public func activeCallerCount(for callID: String) -> Int { pending[callID]?.waiters.count ?? 0 }
    /// Remains true while a cancelled handler is still cleaning up.
    public func isInFlight(_ callID: String) -> Bool { pending[callID] != nil }

    public func invoke(_ call: ActionCall, context: ActionContext) async -> ActionResult {
        let call = entries[call.name] == nil ? call.canonical : call
        guard !Task.isCancelled else { return Self.cancelled(call.id) }
        guard !isShuttingDown else { return Self.closed(call.id) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard
            let fingerprint = try? encoder.encode(InvocationIdentity(call: call, context: context)),
            !call.id.isEmpty
        else {
            return ActionResult(
                callID: call.id, content: .string(ActionDiagnostic.invalidCall), isError: true)
        }
        let waiterID = UUID()
        let result = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                // Cancellation can arrive before the handler has been installed.
                guard !Task.isCancelled else {
                    continuation.resume(returning: Self.cancelled(call.id))
                    return
                }
                guard !isShuttingDown else {
                    continuation.resume(returning: Self.closed(call.id))
                    return
                }
                if let value = completed[call.id] {
                    continuation.resume(
                        returning: value.fingerprint == fingerprint
                            ? value.result : Self.conflict(call.id))
                    return
                }
                if var value = pending[call.id] {
                    guard value.fingerprint == fingerprint else {
                        continuation.resume(returning: Self.conflict(call.id))
                        return
                    }
                    guard !value.cancelling else {
                        continuation.resume(returning: Self.cancelled(call.id))
                        return
                    }
                    value.waiters[waiterID] = continuation
                    pending[call.id] = value
                    return
                }
                let token = UUID()
                let task = Task {
                    let result = await execute(call, context: context)
                    finish(call.id, token: token, result: result)
                }
                pending[call.id] = Pending(
                    fingerprint: fingerprint, token: token, task: task,
                    waiters: [waiterID: continuation])
            }
        } onCancel: {
            Task { await self.cancelWaiter(waiterID, for: call.id) }
        }
        return Task.isCancelled ? Self.cancelled(call.id) : result
    }

    /// Stops the shared action and releases every caller. Handler cancellation is cooperative.
    public func cancel(_ callID: String) {
        guard var value = pending[callID] else { return }
        let waiters = Array(value.waiters.values)
        value.waiters.removeAll()
        value.cancelling = true
        pending[callID] = value
        value.task.cancel()
        for waiter in waiters { waiter.resume(returning: Self.cancelled(callID)) }
    }

    /// Permanently closes this registry and joins cleanup, including slow handlers.
    public func shutdown() async {
        isShuttingDown = true
        let tasks = pending.values.map(\.task)
        for id in Array(pending.keys) { cancel(id) }
        for task in tasks { await task.value }
    }

    private func cancelWaiter(_ waiterID: UUID, for callID: String) {
        guard var value = pending[callID], let waiter = value.waiters.removeValue(forKey: waiterID)
        else { return }
        if value.waiters.isEmpty {
            value.cancelling = true
            value.task.cancel()
        }
        pending[callID] = value
        waiter.resume(returning: Self.cancelled(callID))
    }

    private func finish(_ callID: String, token: UUID, result: ActionResult) {
        guard let value = pending[callID], value.token == token else { return }
        let terminal = value.cancelling ? Self.cancelled(callID) : result
        pending.removeValue(forKey: callID)
        completed[callID] = Completed(fingerprint: value.fingerprint, result: terminal)
        order.append(callID)
        if order.count > 512 { completed.removeValue(forKey: order.removeFirst()) }
        for waiter in value.waiters.values { waiter.resume(returning: terminal) }
    }

    private static func cancelled(_ callID: String) -> ActionResult {
        ActionResult(
            callID: callID, content: .string(ActionDiagnostic.cancelled), isError: true,
            failure: .cancelled)
    }
    private static func closed(_ callID: String) -> ActionResult {
        ActionResult(
            callID: callID, content: .string(ActionDiagnostic.registryClosed), isError: true,
            failure: .failed)
    }
    private static func conflict(_ callID: String) -> ActionResult {
        ActionResult(
            callID: callID, content: .string(ActionDiagnostic.reusedCallID),
            isError: true, failure: .failed)
    }
    private func execute(_ call: ActionCall, context: ActionContext) async -> ActionResult {
        do {
            guard let entry = entries[call.name] else {
                throw WorkspaceError.invalid(ActionDiagnostic.unknownAction(call.name))
            }
            guard try JSONEncoder().encode(call.arguments).count <= ActionCall.maximumArgumentBytes else {
                throw WorkspaceError.invalid(ActionDiagnostic.argumentsTooLarge)
            }
            try entry.spec.validate(call.arguments)
            let call = ActionCall(id: call.id, name: call.name, arguments: try entry.resolve(call.arguments, context))
            try Task.checkCancellation()
            try await entry.preflight(call.arguments, context)
            try Task.checkCancellation()
            guard await authorize(entry.spec, call, context) else {
                try Task.checkCancellation()
                return ActionResult(
                    callID: call.id,
                    content: .string(
                        ActionDiagnostic.declined),
                    isError: true, failure: .denied)
            }
            try Task.checkCancellation()
            try await entry.preflight(call.arguments, context)
            try Task.checkCancellation()
            var invocation = context
            invocation.invocationID = call.id
            let result = try await ChangeOrigin.$current.withValue(context.origin) {
                try await entry.handler(call.arguments, invocation)
            }
            try Task.checkCancellation()
            guard try JSONEncoder().encode(result).count <= 1_048_576 else {
                throw WorkspaceError.invalid(ActionDiagnostic.outputTooLarge)
            }
            return ActionResult(callID: call.id, content: result)
        } catch {
            if error is CancellationError || Task.isCancelled { return Self.cancelled(call.id) }
            return ActionResult(
                callID: call.id, content: .string(error.localizedDescription), isError: true,
                failure: .failed)
        }
    }
}

public extension WorkspaceEngine {
    func actionRegistry(
        includingConsultation: Bool = true,
        authorize: @escaping ActionRegistry.Authorizer = { spec, _, _ in spec.effect == .read }
    ) async throws -> ActionRegistry {
        let registry = ActionRegistry(authorize: authorize)
        try await WebFetch.register(in: registry)
        let scope: ActionRegistry.Preflight = { args, context in
            guard let id = args[ActionField.resourceID.rawValue]?.string else {
                throw WorkspaceError.missingResourceID
            }
            _ = try await self.scopedResource(id, workspace: context.workspaceID)
            if let owner = context.ownerID {
                _ = try await self.scopedResource(owner, workspace: context.workspaceID)
            }
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.chatPin.rawValue,
                description:
                    "Keep a chat message or command output visible above the scrolling conversation (pinned=true), or release your automatic pin (false). Use sparingly for live monitoring, a plan, or a reference needed across turns. One automatic pin per conversation; user pins and dismissals take priority. Use an exact resource ID from this conversation.",
                effect: .ui,
                fields: [
                    ActionField.resourceID.rawValue: .string, ActionField.pinned.rawValue: .boolean,
                ]),
            validate: { args, context in
                let id = args[ActionField.resourceID.rawValue]!.string!
                let node = try await self.scopedResource(id, workspace: context.workspaceID)
                let snapshot = await self.snapshot()
                guard ChatPin.supports(node), let owner = context.ownerID,
                    ChatPin.conversation(for: id, in: snapshot)
                        == ChatPin.conversation(for: owner, in: snapshot)
                else {
                    throw WorkspaceError.invalid(ActionDiagnostic.pinOutsideConversation)
                }
            }
        ) { args, context in
            let id = args[ActionField.resourceID.rawValue]!.string!
            guard case .bool(let pinned) = args[ActionField.pinned.rawValue] else {
                throw WorkspaceError.invalid(ActionDiagnostic.missingPinState)
            }
            _ = try await self.send(
                .setChatPin(id: id, pinned: pinned, automatic: context.origin != .keyboard))
            return .object([
                ActionField.resourceID.rawValue: .string(id),
                ActionField.pinned.rawValue: .bool(pinned),
            ])
        }
        if includingConsultation {
            try await registry.register(ActionSpec(
                name: BuiltinAction.askLocalModel.rawValue,
                description: "Ask the configured LocalModel connection one text question and return its reply. This sends the text to a hosted service. Include relevant context in the question when the user asks to consult this model.",
                effect: .network, fields: [ActionField.text.rawValue: .string]),
                validate: { args, _ in
                    guard let text = args[ActionField.text.rawValue]?.string,
                        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        text.utf8.count <= 32_768 else {
                        throw WorkspaceError.invalid(ActionDiagnostic.invalidQuestion)
                    }
                    guard await self.modelsAvailable(LocalModel.route) else {
                        throw WorkspaceError.invalid(WorkspaceAgentDiagnostic.localModelDisconnected)
                    }
                }
            ) { args, context in
                .string(try await self.askLocalModel(args[ActionField.text.rawValue]!.string!, context: context, authorize: authorize))
            }
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.resourceRead.rawValue,
                description:
                    "Read one resource within the active workspace. Numeric metrics include explicit source units, canonical values and dimension exponents in metricReports (resource and subtree scopes). Computed columns include measurement metadata when their units are recognized. Text files report their on-disk encoding. Preserve it when editing. For utf8BOM use utf-8-sig in Python when reading or writing CSV headers. Local image files return image contents for visual inspection and an inline chat preview.",
                effect: .read, fields: [ActionField.resourceID.rawValue: .string]), validate: scope
        ) { args, context in
            let node = try await self.scopedResource(
                args[ActionField.resourceID.rawValue]!.string!, workspace: context.workspaceID)
            if let image = try await self.readResourceImage(node) {
                return .object([
                    ActionField.id.rawValue: .string(node.id),
                    ActionField.title.rawValue: .string(node.title),
                    ActionField.content.rawValue: .string(
                        "Image contents attached for visual inspection. The image is displayed inline in this chat."
                    ), ActionField.image.rawValue: image.value,
                ])
            }
            let reading = try await self.readResourceText(node)
            let text = reading.text
            let snapshot = await self.snapshot(), index = WorkspaceIndex(snapshot)
            let columns = try (node.computedColumns ?? []).map { column -> ActionValue in
                var object = try JSONDecoder().decode(
                    ActionValue.self, from: JSONEncoder().encode(column))
                if case .object(var fields) = object {
                    if let report = column.report(on: node, index: index) {
                        fields[ActionField.measurement.rawValue] = try JSONDecoder().decode(
                            ActionValue.self, from: JSONEncoder().encode(report))
                    }
                    if let text = column.textValue {
                        fields[ActionField.value.rawValue] = .string(text)
                    } else if let value = column.value(on: node, index: index) {
                        fields[ActionField.value.rawValue] = .number(value)
                    }
                    object = .object(fields)
                }
                return object
            }
            let reports = try JSONDecoder().decode(
                ActionValue.self,
                from: JSONEncoder().encode([
                    ActionField.resource.rawValue: node.metrics.reports, ActionField.subtree.rawValue: index.aggregate(node.id).reports,
                ]))
            var result: [String: ActionValue] = [
                ActionField.id.rawValue: .string(node.id),
                ActionField.title.rawValue: .string(node.title),
                ActionField.content.rawValue: .string(String(text.prefix(32_768))),
                ActionField.truncated.rawValue: .bool(reading.truncated || text.count > 32_768),
                ActionField.output.rawValue: .string(String(node.output.prefix(32_768))),
                ActionField.status.rawValue: .string(node.status.rawValue),
                ActionField.columns.rawValue: .array(columns), ActionField.metricReports.rawValue: reports,
            ]
            if let encoding = reading.encoding {
                result[ActionField.encoding.rawValue] = .string(encoding.rawValue)
            }
            return .object(result)
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.resourceDiscover.rawValue,
                description:
                    "Read real directory entries on a local or configured SSH resource, then return its children with parent IDs, paths, and remote machine identity. Walk a tree by passing each returned directory ID to this tool; use the returned parent ID to go up. Use this before resource_list when a directory or SSH machine has not been expanded. The Mac row groups connections and shortcuts; its / child is the real local filesystem root.",
                effect: .read, fields: [ActionField.resourceID.rawValue: .string]), validate: scope
        ) { args, context in
            let node = try await self.scopedResource(
                args[ActionField.resourceID.rawValue]!.string!, workspace: context.workspaceID)
            try await self.discover(node.id)
            let children = await self.snapshot().children(of: node.id)
            return .object([
                ActionField.resource.rawValue: Self.navigationSummary(node),
                ActionField.children.rawValue: .array(
                    children.prefix(300).map(Self.navigationSummary)),
                ActionField.truncated.rawValue: .bool(children.count > 300),
            ])
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.resourceRename.rawValue,
                description: "Rename a resource without moving or editing its file.",
                effect: .workspaceWrite, commandID: .rename,
                fields: [
                    ActionField.resourceID.rawValue: .string, ActionField.title.rawValue: .string,
                ]), validate: scope
        ) { args, context in
            let node = try await self.scopedResource(
                args[ActionField.resourceID.rawValue]!.string!, workspace: context.workspaceID)
            _ = try await self.send(
                .rename(id: node.id, title: args[ActionField.title.rawValue]!.string!))
            return .object([ActionField.renamed.rawValue: .string(node.id)])
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.resourceRemove.rawValue,
                description:
                    "Remove saved chats, notes, or completed command history by exact resource IDs obtained from resource_list. Submit the whole selection in one call for one undo. Rejects files, machines, workspaces, running work, and the current conversation branch. Returns the actual removed items; undo is available in Sting.",
                effect: .workspaceWrite, commandID: .remove,
                fields: [ActionField.resourceIDs.rawValue: .stringArray]),
            validate: { args, context in
                _ = try await self.removalPlan(args, context: context)
            }
        ) { args, context in
            try await self.removeSavedResources(args, context: context)
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.fileEdit.rawValue,
                description:
                    "Replace a text file after checking its original contents. Approval policy classifies the exact edit; supports undo.",
                effect: .fileWrite, commandID: .save,
                fields: [
                    ActionField.resourceID.rawValue: .string,
                    ActionField.originalText.rawValue: .string,
                    ActionField.replacement.rawValue: .string,
                ]), validate: scope
        ) { args, context in
            let node = try await self.scopedResource(
                args[ActionField.resourceID.rawValue]!.string!, workspace: context.workspaceID)
            guard let document = try await self.openDocument(node.id),
                document.originalText == args[ActionField.originalText.rawValue]!.string!
            else { throw WorkspaceError.invalid(ActionDiagnostic.fileChanged) }
            _ = try await self.saveDocument(
                document, text: args[ActionField.replacement.rawValue]!.string!)
            return .object([ActionField.saved.rawValue: .string(node.id)])
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.sshConnect.rawValue,
                description:
                    "Start a real SSH check against a configured machine. Returns an operation ID; read its status to confirm completion.",
                effect: .network, commandID: .connect,
                fields: [ActionField.resourceID.rawValue: .string]), validate: scope
        ) { args, context in
            let node = try await self.scopedResource(
                args[ActionField.resourceID.rawValue]!.string!, workspace: context.workspaceID)
            guard case .machine(let host) = node.content, !host.isLocal else {
                throw WorkspaceError.sshMachineRequired
            }
            let id = try await self.send(
                .run(
                    parentID: context.ownerID ?? node.id,
                    command: "printf 'Connected to '; hostname; uname -s", directory: ".",
                    executionTargetID: node.id))
            return .object([
                ActionField.operationID.rawValue: .string(id ?? ""),
                ActionField.status.rawValue: .string("started"),
            ])
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.resourceList.rawValue,
                description: "List immediate children of a resource in the active workspace.",
                effect: .read, fields: [ActionField.resourceID.rawValue: .string]), validate: scope
        ) { args, context in
            let node = try await self.scopedResource(
                args[ActionField.resourceID.rawValue]!.string!, workspace: context.workspaceID)
            let children = await self.snapshot().children(of: node.id)
            return .object([
                ActionField.resource.rawValue: Self.navigationSummary(node),
                ActionField.children.rawValue: .array(
                    children.prefix(300).map(Self.navigationSummary)),
                ActionField.truncated.rawValue: .bool(children.count > 300),
            ])
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.commandRun.rawValue,
                description:
                    "Pass command alone to run Bash in the chat working directory and return output and exit status. Supply resourceID and directory to target a terminal. Directory paths belong to that machine; use '.' for an SSH home directory. Approve for me classifies this exact action as L1, L2, or L3; uncertain, destructive, production and remote changes require approval. An asynchronous command returns an operation ID; read its status and output before claiming success.",
                effect: .process,
                fields: [ActionField.command.rawValue: .string],
                optionalFields: [ActionField.resourceID.rawValue: .string, ActionField.directory.rawValue: .string,
                    ActionField.waitForOutput.rawValue: .boolean]), resolve: ChatCommand.resolve, validate: scope
        ) { args, context in
            let target = try await self.commandTarget(
                args[ActionField.resourceID.rawValue]!.string!, context: context)
            let command = args[ActionField.command.rawValue]!.string!
            let requested = try await self.scopedResource(
                args[ActionField.resourceID.rawValue]!.string!, workspace: context.workspaceID)
            let parent =
                requested.execution?.isSession == true
                ? requested.id : (context.ownerID ?? requested.id)
            let directory = args[ActionField.directory.rawValue]!.string!
            if args[ActionField.waitForOutput.rawValue] == .bool(true) {
                return try await self.runCommandWithOutput(command, parent: parent, directory: directory, target: target)
            }
            let remote = await self.snapshot().node(target)?.content.isLocalMachine == false
            let id: String?
            if requested.execution?.isSession != true, !remote,
                ReadOnlyFindCommand.parse(command) != nil
            {
                id = try await self.send(
                    .run(
                        parentID: parent, command: command, directory: directory,
                        executionTargetID: target))
            } else {
                id = try await self.send(
                    .shell(
                        parentID: parent, command: command, directory: directory,
                        executionTargetID: target))
            }
            return .object([
                ActionField.operationID.rawValue: .string(id ?? ""),
                ActionField.status.rawValue: .string("started"),
            ])
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.shellStart.rawValue,
                description:
                    "Create a separate long-lived terminal in this conversation using the configured shell. Existing terminals keep running. Use the returned resource ID in \(BuiltinAction.commandRun.rawValue) to select this terminal explicitly; normal \(BuiltinAction.commandRun.rawValue) calls reuse the conversation's terminal.",
                effect: .process,
                fields: [
                    ActionField.resourceID.rawValue: .string,
                    ActionField.directory.rawValue: .string,
                ]), validate: scope
        ) { args, context in
            let target = try await self.commandTarget(
                args[ActionField.resourceID.rawValue]!.string!, context: context)
            let id = try await self.startIndependentShell(
                parent: context.ownerID ?? args[ActionField.resourceID.rawValue]!.string!,
                directory: args[ActionField.directory.rawValue]!.string!, targetID: target)
            return .object([
                ActionField.resourceID.rawValue: .string(id),
                ActionField.status.rawValue: .string("started"),
            ])
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.shellInput.rawValue,
                description:
                    "Send text to the running program in a terminal or command resource. Include a newline when submitting a line. This is program input, not a new shell command; do not send input to an idle terminal.",
                effect: .process,
                fields: [
                    ActionField.resourceID.rawValue: .string, ActionField.text.rawValue: .string,
                ]), validate: scope
        ) { args, _ in
            try await self.writeShellInput(
                resourceID: args[ActionField.resourceID.rawValue]!.string!,
                text: args[ActionField.text.rawValue]!.string!)
            return .object([ActionField.status.rawValue: .string("input sent")])
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.conversationCreate.rawValue,
                description:
                    "Create a thread. Use an empty resourceID for the current conversation, or the workspace root if no conversation is active. Use an exact resource ID only for an explicitly requested parent; the workspace ID explicitly means workspace root. If the user asks for work in the new thread, supply that initial message in text; otherwise use null. Returns the created resource ID and, when text is supplied, its started operation ID. Creation does not open a pane. Do not claim started work is complete.",
                effect: .workspaceWrite,
                fields: [
                    ActionField.resourceID.rawValue: .string, ActionField.title.rawValue: .string,
                ], optionalFields: [ActionField.text.rawValue: .string]),
            validate: { args, context in
                let requested = args[ActionField.resourceID.rawValue]!.string!
                _ = try await self.scopedResource(
                    requested.isEmpty ? context.workspaceID : requested,
                    workspace: context.workspaceID)
                if let owner = context.ownerID {
                    _ = try await self.scopedResource(owner, workspace: context.workspaceID)
                }
                if let parent = context.conversationParentID {
                    _ = try await self.scopedResource(parent, workspace: context.workspaceID)
                }
                if let text = args[ActionField.text.rawValue]?.string, text.utf8.count > 32_768 {
                    throw WorkspaceError.invalid(ActionDiagnostic.initialMessageTooLong)
                }
            }
        ) { args, context in
            let requested = args[ActionField.resourceID.rawValue]!.string!
            let snapshot = await self.snapshot()
            let parent = ConversationPlacement.parent(
                requestedID: requested, context: context, snapshot: snapshot)
            let text =
                args[ActionField.text.rawValue]?.string?.trimmingCharacters(
                    in: .whitespacesAndNewlines) ?? ""
            let provider =
                (snapshot.ancestors(of: context.ownerID ?? "")
                + [snapshot.node(context.ownerID)].compactMap { $0 }).last(where: {
                    $0.modelProviderID != nil
                })?.modelProviderID
            guard text.isEmpty || provider != nil else {
                throw WorkspaceError.invalid(
                    ActionDiagnostic.modelRequired)
            }
            let index = WorkspaceIndex(snapshot),
                fallback = FileManager.default.homeDirectoryForCurrentUser.path
            let requestedLocation = try CommandLocation.validated(
                resourceID: parent, index: index, localFallback: fallback)
            var inheritedLocation = try CommandLocation.validated(
                resourceID: context.ownerID ?? context.executionTargetID, index: index,
                localFallback: fallback)
            if inheritedLocation.targetID == nil, let target = context.executionTargetID {
                inheritedLocation = try CommandLocation.validated(
                    resourceID: target, index: index, localFallback: fallback)
            }
            let location = requestedLocation.targetID != nil ? requestedLocation : inheritedLocation
            let id = try await self.createConversation(
                parentID: parent, title: args[ActionField.title.rawValue]!.string!,
                location: location, workspaceID: context.workspaceID)
            guard let id else { throw WorkspaceError.invalid(ActionDiagnostic.chatCreationFailed) }
            var result: [String: ActionValue] = [
                ActionField.resourceID.rawValue: .string(id),
                ActionField.status.rawValue: .string("created"),
            ]
            if !text.isEmpty {
                do {
                    let operation = try await self.send(
                        .send(
                            parentID: id, text: text, providerID: provider,
                            approvalMode: context.approvalMode ?? .ask))
                    result[ActionField.operationID.rawValue] = .string(operation ?? "")
                    result[ActionField.status.rawValue] = .string("started")
                } catch {
                    result[ActionField.status.rawValue] = .string("created; initial message failed")
                    result[ActionField.output.rawValue] = .string(error.localizedDescription)
                }
            }
            return .object(result)
        }
        try await registerDelegationActions(in: registry)
        try await registerTaskActions(in: registry)
        try await registerColumnActions(in: registry)
        return registry
    }
    private func runCommandWithOutput(_ command: String, parent: String?, directory: String, target: String?) async throws -> ActionValue {
        guard let id = try await send(.run(parentID: parent, command: command, directory: directory, executionTargetID: target))
        else { throw WorkspaceError.invalid(ActionDiagnostic.commandStartFailed) }
        let task = operations[id]
        await withTaskCancellationHandler { await task?.value } onCancel: {
            Task { _ = try? await self.send(.cancel(id: id)) }
        }
        try Task.checkCancellation()
        guard let node = snapshot().node(id), let code = node.execution?.exitCode else {
            throw WorkspaceError.invalid(snapshot().node(id)?.output ?? ActionDiagnostic.missingCommandOutput)
        }
        return .object([ActionField.operationID.rawValue: .string(id), ActionField.exitCode.rawValue: .number(Double(code)), ActionField.output.rawValue: .string(node.output)])
    }

    func commandTarget(_ id: String, context: ActionContext) throws -> String? {
        let snapshot = snapshot(), index = WorkspaceIndex(snapshot)
        if let target = context.executionTargetID {
            _ = try scopedResource(target, workspace: context.workspaceID)
        }
        return try CommandLocation.actionTarget(
            resourceID: id, context: context, index: index,
            localFallback: FileManager.default.homeDirectoryForCurrentUser.path)
    }
    private static func navigationSummary(_ node: ResourceNode) -> ActionValue {
        var fields: [String: ActionValue] = [
            ActionField.id.rawValue: .string(node.id), ActionField.title.rawValue: .string(node.title),
            ActionField.kind.rawValue: .string(node.content.kind.rawValue), ActionField.status.rawValue: .string(node.status.rawValue),
            ActionField.parentID.rawValue: node.parentID.map(ActionValue.string) ?? .null,
        ]
        switch node.content {
        case .directory(let path), .project(let path), .artifact(let path), .textFile(let path, _):
            fields[ActionField.path.rawValue] = .string(path)
        default: break
        }
        if let remote = node.remoteFileSource {
            fields[ActionField.machineID.rawValue] = .string(remote.machineID)
            fields[ActionField.host.rawValue] = .string(remote.host.rawValue)
        } else if case .machine(let host) = node.content {
            fields[ActionField.machineID.rawValue] = .string(node.id)
            fields[ActionField.host.rawValue] = .string(host.rawValue)
        }
        return .object(fields)
    }
    func shellApprovalRequired(
        command: String, resourceID: String, context: ActionContext, policy: ApprovalMode
    ) -> Bool {
        do {
            let target = try commandTarget(resourceID, context: context)
            let remote = snapshot().node(target)?.content.isLocalMachine == false
            return policy.requiresShellApproval(command, remote: remote)
        } catch { return true }
    }
    func scopedResource(_ id: String, workspace: String) throws -> ResourceNode {
        let snapshot = snapshot()
        guard let node = snapshot.node(id),
            id == workspace || snapshot.ancestors(of: id).contains(where: { $0.id == workspace })
        else { throw WorkspaceError.invalid(ActionDiagnostic.resourceOutsideWorkspace) }
        return node
    }
}

private extension WorkspaceEngine {
    func removalPlan(_ args: [String: ActionValue], context: ActionContext) throws
        -> RemovalSelection
    {
        guard let ids = args[ActionField.resourceIDs.rawValue]?.strings else {
            throw WorkspaceError.invalid(ActionDiagnostic.missingResourceIDs)
        }
        for id in ids { _ = try scopedResource(id, workspace: context.workspaceID) }
        if let owner = context.ownerID {
            _ = try scopedResource(owner, workspace: context.workspaceID)
        }
        let plan = try RemovalSelection(ids: ids, snapshot: snapshot())
        guard plan.nodes.count <= 10_000 else {
            throw WorkspaceError.invalid(ActionDiagnostic.selectionTooLarge)
        }
        guard !plan.nodes.contains(where: { $0.id == context.ownerID }) else {
            throw WorkspaceError.invalid(
                ActionDiagnostic.activeBranch)
        }
        for node in plan.nodes {
            guard node.status != .running else {
                throw WorkspaceError.invalid(ActionDiagnostic.runningWork)
            }
            switch node.content {
            case .workspace, .machine, .artifact, .textFile, .project, .directory:
                throw WorkspaceError.invalid(
                    ActionDiagnostic.unsupportedRemoval
                )
            default: break
            }
        }
        return plan
    }
    /// Revalidate after acquiring mutation ownership, including after approval.
    func removeSavedResources(_ args: [String: ActionValue], context: ActionContext) async throws
        -> ActionValue
    {
        try await mutate {
            try Task.checkCancellation()
            let plan = try removalPlan(args, context: context)
            let receipt: ActionValue = .object([
                ActionField.removed.rawValue: .array(
                    plan.roots.map {
                        .object([
                            ActionField.id.rawValue: .string($0.id),
                            ActionField.title.rawValue: .string($0.title),
                            ActionField.kind.rawValue: .string($0.content.kind.rawValue),
                        ])
                    }),
                ActionField.totalCount.rawValue: .number(Double(plan.nodes.count)),
                ActionField.undoable.rawValue: .bool(true),
            ])
            _ = try await apply(.removeMany(ids: Array(plan.selectedIDs)))
            return receipt
        }
    }
}
