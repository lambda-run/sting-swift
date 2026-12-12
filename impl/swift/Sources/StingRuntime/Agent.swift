import Foundation
import StingProtocol
import StingProviders

private enum AgentDiagnostic {
    static let runAlreadyActive = "Agent run already active."
    static let responseTooLarge = "Response exceeds 256 KiB"
    static let invalidToolBatch = "Duplicate or excessive tool calls"
    static let repeatedOrUnavailableTool = "Repeated action ID or tools unavailable"
    static func invalidTool(_ name: String) -> String {
        "Invalid or duplicate agent tool: \(name)"
    }
    static func missingFollowUp(after count: Int) -> String {
        "The model finished \(count) action(s) but returned no follow-up message. Your message and action results are saved."
    }
}

public enum AgentEvent: Sendable {
    case model(ModelEvent)
    case turn(ModelTurn)
    case actionStarted(ActionCall)
    case actionFinished(ActionResult)
}

public struct AgentTool: Sendable {
    public let spec: ActionSpec
    public let validate: ActionRegistry.Preflight
    public let invoke: ActionRegistry.Handler
    public init(_ spec: ActionSpec, validate: @escaping ActionRegistry.Preflight = { _, _ in },
                invoke: @escaping ActionRegistry.Handler) {
        self.spec = spec
        self.validate = validate
        self.invoke = invoke
    }
}

/// Stable per conversation or saved agent. Each run has its own transcript, model and authorization context.
public actor Agent {
    public static let emptyResponseMessage =
        "The model returned no reply or action. Your message is saved. Send it again to retry."
    public enum Phase: String, Sendable { case preparing, streaming, callingTool }
    public nonisolated let id: String
    public init(id: String) { self.id = id }
    private final class Run {
        let model: any ModelProvider
        var messages: [ModelTurn]
        var phase = Phase.preparing
        init(model: any ModelProvider, messages: [ModelTurn]) { self.model = model; self.messages = messages }
    }
    private var active: [String: Run] = [:]
    private var registered: [String: AgentTool] = [:]
    public var runs: [String: Phase] { active.mapValues { $0.phase } }
    public func register(_ tool: AgentTool) throws {
        guard BuiltinAction.resolve(tool.spec.name) == nil, ActionRegistry.validName(tool.spec.name),
              registered[tool.spec.name] == nil else { throw WorkspaceError.invalid(AgentDiagnostic.invalidTool(tool.spec.name)) }
        registered[tool.spec.name] = tool
    }
    public func run(
        messages: [ModelTurn], model: any ModelProvider, visionModel: (any ModelProvider)? = nil, registry: ActionRegistry,
        context: ActionContext, options: InferenceOptions = InferenceOptions(),
        shellDirectory: String = ".", decisionModel: (any ModelProvider)? = nil, objective: String? = nil,
        serverTools: [AgentTool] = [], includeRegisteredTools: Bool = true, runID: String? = nil,
        takeUpdates: @escaping @Sendable () async -> [ModelTurn] = { [] },
        emit: @escaping @Sendable (AgentEvent) async -> Void
    ) async throws {
        let extensions = (includeRegisteredTools ? Array(registered.values) : []) + serverTools
        let runID = runID ?? context.ownerID ?? UUID().uuidString
        guard active[runID] == nil else { throw WorkspaceError.invalid(AgentDiagnostic.runAlreadyActive) }
        let run = Run(model: model, messages: messages)
        active[runID] = run
        defer { active.removeValue(forKey: runID) }
        var seen = Set<String>(), previousInput = 0, previousOutput = 0
        for tool in extensions { try await registry.register(tool.spec, validate: tool.validate, handler: tool.invoke) }
        var progress = AgentProgress(collectsReviewEvidence: decisionModel != nil)
        var budget = AgentRunBudget()
        func intent(_ turn: ModelTurn) -> String {
            turn.content.components(separatedBy: AgentPrompt.referenceSeparator).first ?? ""
        }
        let goal = objective ?? messages.last(where: { $0.role == .user }).map(intent) ?? ""
        func reviewGoal() -> String {
            let updates = run.messages.dropFirst(messages.count).filter { $0.role == .user }.suffix(2)
            return ([String(goal.prefix(2400))] + updates.map { String(intent($0).prefix(500)) })
                .joined(separator: "\n\n")
        }
        let catalog = await registry.catalog()
        var executionContext = context
        executionContext.shellDirectory = shellDirectory
        while true {
            try Task.checkCancellation()
            run.phase = .preparing
            try await budget.review(progress, goal: reviewGoal(), model: decisionModel)
            run.messages += await takeUpdates()
            budget.startRound()
            var text = "", calls: [ActionCall] = [], format: ProviderFormat?, items: [ActionValue]?,
                input = 0, output = 0
            let requestHistory = ChatContextCompaction.messages(run.messages)
            let includesImage = requestHistory.contains { turn in
                turn.toolResults.contains { ModelImage(result: $0) != nil }
            }
            let requestModel = includesImage ? (visionModel ?? run.model) : run.model
            let tools = await requestModel.supportsTools ? catalog : []
            let events: AsyncThrowingStream<ModelEvent, Error>
            if let last = run.messages.last, last.role == .user,
                run.messages.dropLast().last?.role != .user, AgentPrompt.asksForToolInventory(intent(last)) {
                events = AsyncThrowingStream { stream in
                    stream.yield(.text(AgentPrompt.toolInventory(tools)))
                    stream.finish()
                }
            } else {
                var request = ModelRequest(messages: progress.requestMessages(requestHistory), tools: tools, options: options)
                request.requestsThinkingSummary = true
                await emit(.model(.agentRoundPrompt(AgentRoundPrompt(messages: request.messages, tools: tools.map(\.name)))))
                events = requestModel.stream(request)
            }
            run.phase = .streaming
            for try await event in events {
                try Task.checkCancellation()
                switch event {
                case .text(let delta):
                    text += delta
                    guard text.utf8.count <= 262_144 else {
                        throw WorkspaceError.invalid(AgentDiagnostic.responseTooLarge)
                    }
                    await emit(.model(event))
                case .decodeRate: break // The connection pool attaches this to the request record.
                case .connectionUsage, .localModelPrompt, .agentRoundPrompt, .thinkingSummary, .thinkingSummaryEnded:
                    await emit(.model(event))
                case .usage(let i, let o):
                    input = max(input, i)
                    output = max(output, o)
                    await emit(
                        .model(
                            .usage(input: previousInput + input, output: previousOutput + output)))
                case .toolCall(let call):
                    guard calls.count < ActionCall.maximumPerTurn, !calls.contains(where: { $0.id == call.id }) else {
                        throw WorkspaceError.invalid(AgentDiagnostic.invalidToolBatch)
                    }
                    calls.append(tools.contains { $0.name == call.name } ? call : call.canonical)
                case .providerItems(let kind, let values):
                    format = kind
                    items = values
                }
            }
            try Task.checkCancellation()
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !calls.isEmpty
            else {
                let message =
                    seen.isEmpty
                    ? Self.emptyResponseMessage
                    : AgentDiagnostic.missingFollowUp(after: seen.count)
                throw WorkspaceError.invalid(message)
            }
            previousInput += input
            previousOutput += output
            if !calls.isEmpty {
                guard calls.allSatisfy({ call in tools.contains { $0.name == call.name } }),
                    calls.allSatisfy({ !seen.contains($0.id) }) else {
                    throw WorkspaceError.invalid(AgentDiagnostic.repeatedOrUnavailableTool)
                }
                try await budget.review(progress, goal: reviewGoal(), model: decisionModel, proposed: calls)
            }
            let turn = ModelTurn(
                role: .assistant, content: text, toolCalls: calls, providerFormat: format,
                providerItems: items)
            run.messages.append(turn)
            await emit(.turn(turn))
            if calls.isEmpty {
                let updates = await takeUpdates()
                if updates.isEmpty { return }
                run.messages += updates
                continue
            }
            var results: [ActionResult] = []
            for call in calls {
                try Task.checkCancellation()
                seen.insert(call.id)
                run.phase = .callingTool
                await emit(.actionStarted(call))
                let result = await registry.invoke(call, context: executionContext)
                await emit(.actionFinished(result))
                results.append(result)
                try Task.checkCancellation()
            }
            let resultTurn = ModelTurn(role: .tool, toolResults: results)
            run.messages.append(resultTurn)
            await emit(.turn(resultTurn))
            progress.record(calls: calls, results: results, update: text)
        }
    }
}
