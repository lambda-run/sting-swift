import Foundation

public struct ModelThinkingSummary: Codable, Equatable, Sendable {
    public var text: String
    public var isStreaming: Bool
    public init(text: String = "", isStreaming: Bool = false) {
        self.text = text
        self.isStreaming = isStreaming
    }
}

/// Instructions in a LocalModel HTTP request. Older recordings may include a separate synthetic user instruction.
public struct LocalModelPrompt: Codable, Equatable, Sendable {
    public let systemPrompt: String
    public let toolInstruction: String?
    public let lastInput: String?
    public init(systemPrompt: String, toolInstruction: String?, lastInput: String? = nil) {
        self.lastInput = lastInput
        self.systemPrompt = systemPrompt
        self.toolInstruction = toolInstruction
    }
}

public struct AgentRoundPrompt: Codable, Equatable, Sendable {
    public var preparedAt: Date?
    public let instructions: [ModelTurn]
    public let userPrompt: String?
    public let toolResultIDs: [String]
    public let availableTools: [String]
    public init(messages: [ModelTurn], tools: [String]) {
        preparedAt = Date()
        instructions = messages.filter { $0.role.isInstruction }
        userPrompt = messages.last(where: { $0.role == .user })?.content
        toolResultIDs = messages.last?.toolResults.map(\.callID) ?? []
        availableTools = tools
    }
}

/// Portable turns, with optional provider-owned continuation items that are never rendered as text.
public struct ModelTurn: Codable, Sendable, Equatable {
    public let role: MessageRole
    public let content: String
    public let toolCalls: [ActionCall]
    public let toolResults: [ActionResult]
    public let providerFormat: ProviderFormat?
    public let providerItems: [ActionValue]?
    public init(
        role: MessageRole, content: String = "", toolCalls: [ActionCall] = [],
        toolResults: [ActionResult] = [], providerFormat: ProviderFormat? = nil,
        providerItems: [ActionValue]? = nil
    ) {
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolResults = toolResults
        self.providerFormat = providerFormat
        self.providerItems = providerItems
    }
}

public extension ModelTurn {
    /// Old/interrupted transcripts may end before a tool's result was saved.
    /// Complete those calls before sending another user turn to any provider.
    static func completingToolResults(_ turns: [ModelTurn]) -> [ModelTurn] {
        var result: [ModelTurn] = [], pending: [ActionCall] = []
        func finishPending() {
            guard !pending.isEmpty else { return }
            result.append(
                ModelTurn(
                    role: .tool,
                    toolResults: pending.map {
                        ActionResult(
                            callID: $0.id,
                            content: .string(
                                "No completed result was recorded for this interrupted action. Check its current status before retrying."
                            ),
                            isError: true, failure: .cancelled)
                    }))
            pending = []
        }
        for turn in turns {
            if turn.role == .tool {
                let ids = Set(pending.map(\.id))
                let matching = turn.toolResults.filter { ids.contains($0.callID) }
                if !matching.isEmpty {
                    result.append(ModelTurn(role: .tool, toolResults: matching))
                    let completed = Set(matching.map(\.callID))
                    pending.removeAll { completed.contains($0.id) }
                }
                continue
            }
            finishPending()
            result.append(turn)
            pending = turn.toolCalls
        }
        finishPending()
        return result
    }
}

public enum ResourceViewKind: String, CaseIterable, Codable, Sendable {
    case automatic, text, markdown, image, hex, chart, csv
}

public struct HostRequest: Codable, Sendable, Identifiable {
    public enum Kind: Codable, Sendable {
        case approval(spec: ActionSpec, call: ActionCall, workspaceID: String)
        case present(resourceID: String, view: ResourceViewKind)
        case arrange(PaneArrangement)
    }
    public let id: String
    public let operationID: String
    public let kind: Kind
    public init(id: String = UUID().uuidString, operationID: String, kind: Kind) {
        self.id = id
        self.operationID = operationID
        self.kind = kind
    }
}

extension WorkspaceSnapshot {
    package func approvalPrompt(for notice: WorkspaceNotice) -> ApprovalPrompt? {
        guard notice.isPending, let request = approval(for: notice.key),
            case .approval(let spec, let call, _) = request.kind
        else { return nil }
        return ApprovalPrompt(
            spec: spec, call: call, operationID: request.operationID, snapshot: self)
    }

    package func approval(for key: NoticeKey) -> HostRequest? {
        hostRequests?.first {
            guard case .approval = $0.kind else { return false }
            return key == .approval($0.id)
        }
    }
}
