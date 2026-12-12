import Foundation
import StingProtocol

private enum ToolStreamDiagnostic {
    static let streamTooLarge = "Model stream exceeds 8 MiB"
    static let plainTextProvider = "LocalModel returns a plain-text reply."
    static let incompleteResponse = "The provider reported a non-completed response. Your message is saved; check the connection and try again."
    static let invalidIndex = "Invalid tool-call index"
    static let invalidBatch = "Too many or oversized tool calls"
    static let incompleteTurn = "Model stream ended before a complete turn; no actions were executed."
    static let incompleteToolBlock = "Claude tool block did not finish"
    static let invalidIdentity = "Missing or duplicate tool-call identity"
    static let missingArguments = "Missing tool arguments"
    static let invalidArguments = "Tool arguments must be a JSON object"
    static let continuationTooLarge = "Provider continuation exceeds 4 MiB"
    static func earlyStop(_ reason: String) -> String {
        "Model turn ended before completion: \(reason)"
    }
}

/// A tool call becomes executable only after the provider finishes the whole turn.
public struct ToolStreamDecoder {
    private let style: ProxyStyle
    private let apiKey: String
    private var chatContinuation: ChatCompletions.Continuation?
    private var httpStatus: Int?
    private var requestID: String?
    private var complete = false
    private var items: [Int: [String: Any]] = [:]
    private var arguments: [Int: String] = [:]
    private var closedBlocks = Set<Int>()
    private var finalItems: [[String: Any]]?
    private var completedItems = Set<Int>()
    private var byteCount = 0
    private var streamedText = ""
    private var completedParts: [Int: [Int: [String: Any]]] = [:]
    private var eventCounts: [String: Int] = [:]
    private var completionStatus = "absent"

    /// Payload-free metadata: unknown wire values are bucketed, never logged verbatim.
    public var diagnosticSummary: String {
        let counts = eventCounts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(
            separator: ",")
        return
            "style=\(style.rawValue) complete=\(complete) status=\(completionStatus) bytes=\(byteCount) textBytes=\(streamedText.utf8.count) items=\(finalItems?.count ?? items.count) events=[\(counts)]"
    }
    public init(style: ProxyStyle, apiKey: String = "") {
        self.style = style
        self.apiKey = apiKey
    }
    init(endpoint: ProxyEndpoint) {
        self.init(style: endpoint.style, apiKey: endpoint.apiKey)
        chatContinuation = endpoint.chatDialect.map {
            ChatCompletions.Continuation(dialect: $0, model: endpoint.model)
        }
    }
    public mutating func setResponseMetadata(statusCode: Int?, requestID: String?) {
        httpStatus = statusCode
        self.requestID = requestID
    }
    public mutating func markDone() { if style == .openAI { complete = true } }
    public mutating func consume(_ data: Data) throws -> [ModelEvent] {
        byteCount += data.count
        guard byteCount <= 8 * 1024 * 1024 else {
            throw WorkspaceError.invalid(ToolStreamDiagnostic.streamTooLarge)
        }
        guard let event = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let eventType = (event[ModelField.type.rawValue] as? String).flatMap(
            ModelStreamEvent.init(rawValue:))
        eventCounts[eventType?.rawValue ?? "unknown", default: 0] += 1
        if let response = event[ModelField.response.rawValue] as? [String: Any],
            let status = response[ModelField.status.rawValue] as? String
        {
            completionStatus = ModelResponseStatus(rawValue: status)?.rawValue ?? "unknown"
        }
        var events = try ProxyModelProvider.decodeEvent(
            data, style: style, apiKey: apiKey, httpStatus: httpStatus, requestID: requestID)
        for event in events { if case .text(let text) = event { streamedText += text } }
        switch style {
        case .chatJimmy:
            throw WorkspaceError.invalid(ToolStreamDiagnostic.plainTextProvider)
        case .responses:
            let
                type = (event[ModelField.type.rawValue] as? String).flatMap(
                    ModelStreamEvent.init(rawValue:)),
                index = event[ModelField.outputIndex.rawValue] as? Int ?? 0
            if (type == .responseOutputItemAdded || type == .responseOutputItemDone),
                let item = event[ModelField.item.rawValue] as? [String: Any]
            {
                items[index] = item
            }
            if type == .responseOutputItemDone { completedItems.insert(index) }
            if type == .responseFunctionCallArgumentsDelta {
                arguments[index, default: ""] += event[ModelField.delta.rawValue] as? String ?? ""
            }
            if type == .responseFunctionCallArgumentsDone {
                arguments[index] = event[ModelField.arguments.rawValue] as? String ?? ""
            }
            let contentIndex = event[ModelField.contentIndex.rawValue] as? Int ?? 0
            if type == .responseOutputTextDone,
                let text = event[ModelField.text.rawValue] as? String
            {
                completedParts[index, default: [:]][contentIndex] = [
                    ModelField.type.rawValue: ModelItemType.outputText.rawValue,
                    ModelField.text.rawValue: text,
                ]
            }
            if type == .responseRefusalDone,
                let refusal = event[ModelField.refusal.rawValue] as? String
            {
                completedParts[index, default: [:]][contentIndex] = [
                    ModelField.type.rawValue: ModelItemType.refusal.rawValue,
                    ModelField.refusal.rawValue: refusal,
                ]
            }
            if type == .responseContentPartDone,
                let part = event[ModelField.part.rawValue] as? [String: Any]
            {
                completedParts[index, default: [:]][contentIndex] = part
            }
            if type == .responseCompleted {
                if let response = event[ModelField.response.rawValue] as? [String: Any] {
                    if let status = response[ModelField.status.rawValue] as? String,
                        status != ModelResponseStatus.completed.rawValue
                    {
                        throw WorkspaceError.invalid(
                            ToolStreamDiagnostic.incompleteResponse
                        )
                    }
                    finalItems = response[ModelField.output.rawValue] as? [[String: Any]]
                }
                complete = true
            }
        case .openAI:
            for choice in event[ModelField.choices.rawValue] as? [[String: Any]] ?? []
            where (choice[ModelField.index.rawValue] as? Int ?? 0) == 0 {
                if let reason = choice[ModelField.finishReason.rawValue] as? String {
                    guard
                        [ModelStopReason.stop, .toolCalls].contains(where: { $0.rawValue == reason }
                        )
                    else {
                        throw WorkspaceError.invalid(
                            ToolStreamDiagnostic.earlyStop(reason))
                    }
                    complete = true
                }
                if let delta = choice[ModelField.delta.rawValue] as? [String: Any] {
                    if chatContinuation?.dialect == .morph,
                        let reasoning = delta[ModelField.reasoningContent.rawValue] as? String, !reasoning.isEmpty {
                        let previous = chatContinuation?.reasoning ?? ""
                        chatContinuation?.reasoning = previous + reasoning
                    }
                    for call in delta[ModelField.toolCalls.rawValue] as? [[String: Any]] ?? [] {
                        let index = try chatToolIndex(call)
                        var item = items[index] ?? [:]
                        if let id = call[ModelField.id.rawValue] as? String {
                            item[ModelField.id.rawValue] = id
                            if chatContinuation?.dialect == .gemini,
                                let extra = call[ModelField.extraContent.rawValue] as? [String: Any],
                                let google = extra["google"] as? [String: Any],
                                let signature = google[ModelField.thoughtSignature.rawValue] as? String {
                                var signatures = chatContinuation?.thoughtSignatures ?? [:]
                                signatures[id] = signature
                                chatContinuation?.thoughtSignatures = signatures
                            }
                        }
                        if let function = call[ModelField.function.rawValue] as? [String: Any] {
                            if let name = function[ModelField.name.rawValue] as? String {
                                item[ModelField.name.rawValue] =
                                    (item[ModelField.name.rawValue] as? String ?? "") + name
                            }
                            arguments[index, default: ""] +=
                                function[ModelField.arguments.rawValue] as? String ?? ""
                        }
                        items[index] = item
                    }
                }
            }
        case .anthropic:
            let
                type = (event[ModelField.type.rawValue] as? String).flatMap(
                    ModelStreamEvent.init(rawValue:)),
                index = event[ModelField.index.rawValue] as? Int ?? 0
            if type == .contentBlockStart,
                let block = event[ModelField.contentBlock.rawValue] as? [String: Any]
            {
                items[index] = block
            }
            if type == .contentBlockDelta,
                let delta = event[ModelField.delta.rawValue] as? [String: Any]
            {
                switch (delta[ModelField.type.rawValue] as? String).flatMap(
                    ModelStreamEvent.init(rawValue:))
                {
                case .inputJsonDelta:
                    arguments[index, default: ""] +=
                        delta[ModelField.partialJson.rawValue] as? String ?? ""
                case .textDelta:
                    append(
                        delta[ModelField.text.rawValue] as? String ?? "", field: .text, index: index
                    )
                case .thinkingDelta:
                    append(
                        delta[ModelField.thinking.rawValue] as? String ?? "", field: .thinking,
                        index: index)
                case .signatureDelta:
                    append(
                        delta[ModelField.signature.rawValue] as? String ?? "", field: .signature,
                        index: index)
                default: break
                }
            }
            if type == .messageDelta,
                let delta = event[ModelField.delta.rawValue] as? [String: Any],
                let reason = delta[ModelField.stopReason.rawValue] as? String
            {
                guard
                    [ModelStopReason.endTurn, .toolUse, .stopSequence].contains(where: {
                        $0.rawValue == reason
                    })
                else {
                    throw WorkspaceError.invalid(ToolStreamDiagnostic.earlyStop(reason))
                }
            }
            if type == .contentBlockStop {
                closedBlocks.insert(index)
                if items[index]?[ModelField.type.rawValue] as? String == ModelField.thinking.rawValue {
                    events.append(.thinkingSummaryEnded)
                }
            }
            if type == .messageStop { complete = true }
        }
        guard items.count <= ActionCall.maximumPerTurn, arguments.values.allSatisfy({ $0.utf8.count <= ActionCall.maximumArgumentBytes }) else {
            throw WorkspaceError.invalid(ToolStreamDiagnostic.invalidBatch)
        }
        return events
    }
    private func chatToolIndex(_ call: [String: Any]) throws -> Int {
        if let index = call[ModelField.index.rawValue] as? Int,
            (0..<ActionCall.maximumPerTurn).contains(index) {
            return index
        }
        // Gemini streams whole calls, one per event, without a fragment index.
        // An indexless partial delta cannot safely be assigned to a tool.
        if call[ModelField.index.rawValue] == nil,
            chatContinuation?.dialect == .gemini,
            let id = call[ModelField.id.rawValue] as? String, !id.isEmpty,
            let function = call[ModelField.function.rawValue] as? [String: Any],
            let name = function[ModelField.name.rawValue] as? String, !name.isEmpty,
            function[ModelField.arguments.rawValue] is String {
            let next = (items.keys.max() ?? -1) + 1
            if next < ActionCall.maximumPerTurn { return next }
        }
        throw WorkspaceError.invalid(ToolStreamDiagnostic.invalidIndex)
    }
    private mutating func append(_ value: String, field: ModelField, index: Int) {
        guard var item = items[index] else { return }
        item[field.rawValue] = (item[field.rawValue] as? String ?? "") + value
        items[index] = item
    }
    public func finish() throws -> [ModelEvent] {
        guard complete else {
            throw WorkspaceError.invalid(
                ToolStreamDiagnostic.incompleteTurn)
        }
        if style == .anthropic,
            items.contains(where: {
                ($0.value[ModelField.type.rawValue] as? String).flatMap(
                    ModelItemType.init(rawValue:)) == .toolUse && !closedBlocks.contains($0.key)
            })
        {
            throw WorkspaceError.invalid(ToolStreamDiagnostic.incompleteToolBlock)
        }
        var native = finalItems ?? items.keys.sorted().compactMap { items[$0] }
        if style == .responses, finalItems?.isEmpty == true,
            completionStatus == ModelResponseStatus.completed.rawValue
        {
            // ChatGPT plan streams can send the authoritative completed items
            // before a terminal envelope whose output is empty. Keep only done
            // items, and require explicit completion for executable calls.
            native = completedItems.sorted().compactMap { index in
                guard let item = items[index] else { return nil }
                if item[ModelField.type.rawValue] as? String == ModelItemType.functionCall.rawValue,
                    item[ModelField.status.rawValue] as? String
                        != ModelResponseStatus.completed.rawValue
                {
                    return nil
                }
                return item
            }
        }
        if finalItems == nil {
            for (offset, index) in items.keys.sorted().enumerated() {
                if let json = arguments[index], !json.isEmpty {
                    if style == .anthropic {
                        native[offset][ModelField.input.rawValue] =
                            try JSONSerialization.jsonObject(with: Data(json.utf8))
                    } else {
                        native[offset][ModelField.arguments.rawValue] = json
                    }
                }
            }
        }
        var result: [ModelEvent] = [], seen = Set<String>()
        let itemText = Self.text(in: native, style: style)
        let partText = completedParts.sorted { $0.key < $1.key }.flatMap { output in
            output.value.sorted { $0.key < $1.key }.map { Self.text(in: $0.value) }
        }.joined()
        // Completed text can also be recovered from individual part events.
        let completedItemText = Self.text(
            in: completedItems.sorted().compactMap { items[$0] }, style: style)
        let finalText =
            !itemText.isEmpty ? itemText : (!partText.isEmpty ? partText : completedItemText)
        // Some endpoints send text only in completed output items. Reconcile
        // with deltas rather than losing that reply or duplicating streamed text.
        if finalText.hasPrefix(streamedText), finalText.count > streamedText.count {
            result.append(.text(String(finalText.dropFirst(streamedText.count))))
        }
        for item in native {
            let type = (item[ModelField.type.rawValue] as? String).flatMap(
                ModelItemType.init(rawValue:))
            guard style == .openAI || type == .functionCall || type == .toolUse else { continue }
            let id =
                item[style == .responses ? ModelField.callId.rawValue : ModelField.id.rawValue]
                as? String ?? ""
            let name = item[ModelField.name.rawValue] as? String ?? ""
            guard !id.isEmpty, !name.isEmpty, seen.insert(id).inserted else {
                throw WorkspaceError.invalid(ToolStreamDiagnostic.invalidIdentity)
            }
            if style == .openAI {
                guard let arguments = item[ModelField.arguments.rawValue] as? String else {
                    throw WorkspaceError.invalid(ToolStreamDiagnostic.missingArguments)
                }
                let call = ChatCompletions.Call(id: id, name: name, arguments: arguments)
                result.append(.toolCall(try call.action()))
                continue
            }
            let value: Any
            if style == .anthropic {
                value = item[ModelField.input.rawValue] ?? [:]
            } else {
                guard let json = item[ModelField.arguments.rawValue] as? String,
                    json.utf8.count <= ActionCall.maximumArgumentBytes
                else { throw WorkspaceError.invalid(ToolStreamDiagnostic.missingArguments) }
                value = try JSONSerialization.jsonObject(with: Data(json.utf8))
            }
            let data = try JSONSerialization.data(withJSONObject: value, options: .fragmentsAllowed)
            guard data.count <= ActionCall.maximumArgumentBytes,
                case .object(let object) = try JSONDecoder().decode(ActionValue.self, from: data)
            else { throw WorkspaceError.invalid(ToolStreamDiagnostic.invalidArguments) }
            result.append(.toolCall(ActionCall(id: id, name: name, arguments: object)))
        }
        if let continuation = chatContinuation,
            continuation.reasoning != nil || continuation.thoughtSignatures != nil {
            let data = try JSONEncoder().encode(continuation)
            guard data.count <= 4 * 1024 * 1024 else {
                throw WorkspaceError.invalid(ToolStreamDiagnostic.continuationTooLarge)
            }
            let item = try JSONDecoder().decode(ActionValue.self, from: data)
            result.append(.providerItems(format: .openAI, items: [item]))
        } else if style != .openAI, !native.isEmpty {
            let data = try JSONSerialization.data(withJSONObject: native)
            guard data.count <= 4 * 1024 * 1024 else {
                throw WorkspaceError.invalid(ToolStreamDiagnostic.continuationTooLarge)
            }
            result.append(
                .providerItems(
                    format: style, items: try JSONDecoder().decode([ActionValue].self, from: data)))
        }
        return result
    }
    private static func text(in part: [String: Any]) -> String {
        switch (part[ModelField.type.rawValue] as? String).flatMap(ModelItemType.init(rawValue:)) {
        case .outputText: return part[ModelField.text.rawValue] as? String ?? ""
        case .refusal: return part[ModelField.refusal.rawValue] as? String ?? ""
        default: return ""
        }
    }
    private static func text(in items: [[String: Any]], style: ProxyStyle) -> String {
        items.flatMap { item -> [String] in
            let type = (item[ModelField.type.rawValue] as? String).flatMap(
                ModelItemType.init(rawValue:))
            if style == .responses, type == .message {
                return (item[ModelField.content.rawValue] as? [[String: Any]] ?? []).compactMap {
                    part in
                    Self.text(in: part)
                }
            }
            if style == .anthropic, type == .text {
                return [item[ModelField.text.rawValue] as? String ?? ""]
            }
            return []
        }.joined()
    }
}
