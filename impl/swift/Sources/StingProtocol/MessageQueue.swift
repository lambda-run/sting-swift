import Foundation

public enum ChatCompactionCommand {
    public static func matches(_ text: String) -> Bool {
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return command == "/compact" || command == "/compaction"
    }
}

public enum MessageQueueAction: String, Codable, CaseIterable, Sendable {
    case update, wait, interrupt, subtask
    public var title: String { rawValue.capitalized }
    public var detail: String {
        switch self {
        case .update: "Add to the current task at its next model turn."
        case .wait: "Start after the current task and earlier messages."
        case .interrupt: "Stop the current run, then handle this message."
        case .subtask: "Run in a separate linked chat."
        }
    }
}

public struct MessageQueueDecision: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable { case model, unavailable, timeout, invalid, failed }
    public var action: MessageQueueAction
    public var source: Source
    public var reason: String
    public var modelID: String?
    public var seconds: Double?
    public var confidence: Double?
    public var probabilities: [String: Double]?
    public var isFallback: Bool { source != .model }
    public init(action: MessageQueueAction, source: Source, reason: String,
        modelID: String? = nil, seconds: Double? = nil) {
        self.action = action; self.source = source; self.reason = reason
        self.modelID = modelID; self.seconds = seconds
    }
}

public struct QueuedMessage: Codable, Identifiable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case deciding, waiting, updating, interrupting, running, applied, complete, failed, cancelled
        public var isTerminal: Bool {
            [.applied, .complete, .failed, .cancelled].contains(self)
        }
        public var isPending: Bool {
            [.deciding, .waiting, .updating, .interrupting].contains(self)
        }
    }
    public var id: String
    public var handoff: AgentCommunication?
    /// The first model message from a blank composer owns a new conversation under parentID.
    public var startsNewConversation: Bool?
    public var parentID: String
    public var text: String
    public var providerID: String?
    public var contextIDs: [String]
    public var approvalMode: ApprovalMode?
    public var options: InferenceOptions?
    public var conversationParentID: String?
    /// Nil requests a decision from the configured Decisions model.
    public var action: MessageQueueAction?
    public var status: Status
    public var continuationID: String?
    public var predecessorID: String?
    public var resultID: String?
    public var detail: String?
    public var decision: MessageQueueDecision?
    public var createdAt: Date
    public var updatedAt: Date
    public init(
        id: String = UUID().uuidString, parentID: String, text: String, providerID: String?,
        contextIDs: [String] = [], approvalMode: ApprovalMode? = nil,
        options: InferenceOptions? = nil, conversationParentID: String? = nil,
        action: MessageQueueAction? = .wait, startsNewConversation: Bool? = nil
    ) {
        self.id = id; self.parentID = parentID; self.text = text; self.providerID = providerID
        self.contextIDs = contextIDs; self.approvalMode = approvalMode; self.options = options
        self.conversationParentID = conversationParentID; self.action = action
        self.startsNewConversation = startsNewConversation
        status = action == nil ? .deciding : .waiting
        createdAt = Date(); updatedAt = createdAt
    }
    public var label: String {
        switch status {
        case .deciding: "Deciding…"
        case .waiting: (action?.title ?? "Wait") + (decision?.isFallback == true ? " · fallback" : "")
        case .updating: "Update · pending"
        case .interrupting: "Interrupt · stopping"
        case .running: action == .subtask ? "Subtask · running" : "Running"
        case .applied: "Update · applied"
        case .complete: "Done"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        }
    }
}
