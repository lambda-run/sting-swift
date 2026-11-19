import Foundation
import StingProtocol
import StingProviders

public enum AgentEvent: Sendable {
    case model(ModelEvent)
    case turn(ModelTurn)
    case actionStarted(ActionCall)
    case actionFinished(ActionResult)
}

/// One serial action loop per model response. No partial tool arguments cross this boundary.
public enum AgentRunner {
    public static let emptyResponseMessage =
        "The model returned no reply or action. Your message is saved. Send it again to retry."
    public static func run(
        messages: [ModelTurn], model: any ModelProvider, visionModel: (any ModelProvider)? = nil, registry: ActionRegistry,
        context: ActionContext, options: InferenceOptions = InferenceOptions(),
        takeUpdates: @escaping @Sendable () async -> [ModelTurn] = { [] },
        emit: @escaping @Sendable (AgentEvent) async -> Void
    ) async throws {
        var history = messages, seen = Set<String>(), previousInput = 0, previousOutput = 0
        var progress = AgentProgress()
        let tools = model.supportsTools ? await registry.catalog() : []
        for _ in 0..<12 {
            try Task.checkCancellation()
            history += await takeUpdates()
            var text = "", calls: [ActionCall] = [], format: ProviderFormat?, items: [ActionValue]?,
                input = 0, output = 0
            let includesImage = history.contains { turn in
                turn.toolResults.contains { ModelImage(result: $0) != nil }
            }
            let requestModel = includesImage ? (visionModel ?? model) : model
            for try await event in requestModel.stream(
                ModelRequest(
                    messages: progress.requestMessages(history), tools: tools, options: options))
            {
                try Task.checkCancellation()
                switch event {
                case .text(let delta):
                    text += delta
                    guard text.utf8.count <= 262_144 else {
                        throw WorkspaceError.invalid("Response exceeds 256 KiB")
                    }
                    await emit(.model(event))
                case .connectionUsage: await emit(.model(event))
                case .usage(let i, let o):
                    input = max(input, i)
                    output = max(output, o)
                    await emit(
                        .model(
                            .usage(input: previousInput + input, output: previousOutput + output)))
                case .toolCall(let call):
                    guard calls.count < 32, !calls.contains(where: { $0.id == call.id }) else {
                        throw WorkspaceError.invalid("Duplicate or excessive tool calls")
                    }
                    calls.append(call)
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
                    ? emptyResponseMessage
                    : "The model finished \(seen.count) action(s) but returned no follow-up message. Your message and action results are saved."
                throw WorkspaceError.invalid(message)
            }
            previousInput += input
            previousOutput += output
            let turn = ModelTurn(
                role: .assistant, content: text, toolCalls: calls, providerFormat: format,
                providerItems: items)
            history.append(turn)
            await emit(.turn(turn))
            if calls.isEmpty {
                let updates = await takeUpdates()
                if updates.isEmpty { return }
                history += updates
                continue
            }
            guard model.supportsTools, seen.count + calls.count <= 32,
                calls.allSatisfy({ !seen.contains($0.id) })
            else { throw WorkspaceError.invalid("Repeated or excessive model actions") }
            var results: [ActionResult] = []
            for call in calls {
                try Task.checkCancellation()
                seen.insert(call.id)
                await emit(.actionStarted(call))
                let result = await registry.invoke(call, context: context)
                await emit(.actionFinished(result))
                results.append(result)
                try Task.checkCancellation()
            }
            let resultTurn = ModelTurn(role: .tool, toolResults: results)
            history.append(resultTurn)
            await emit(.turn(resultTurn))
            progress.record(calls: calls, results: results)
        }
        throw WorkspaceError.invalid(
            "Stopped after 12 model rounds. Start a new message to continue.")
    }
}
