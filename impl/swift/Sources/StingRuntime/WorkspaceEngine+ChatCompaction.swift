import Foundation
import StingProtocol

private let compactionReceiptIDPrefix = "compaction-"

extension WorkspaceEngine {
    func compactChat(_ request: QueuedMessage) async throws -> String {
        let index = WorkspaceIndex(state)
        guard let selected = index.node(request.parentID), UUID(uuidString: request.id) != nil else {
            throw WorkspaceError.compactionChatRequired
        }
        let receiptID = compactionReceiptIDPrefix + request.id
        if let receipt = index.node(receiptID) {
            guard receipt.isCompactionReceipt == true else {
                throw WorkspaceError.messageIDInUse
            }
            return receiptID
        }
        guard request.startsNewConversation != true,
            let destination = ConversationDestination.existing(for: selected.id, snapshot: state, index: index)
        else { throw WorkspaceError.compactionMessagesRequired }
        let branch = selected.isChatMessage ? selected.id : destination
        let parent = ConversationContinuation.parent(for: branch, snapshot: state)
        guard let tip = index.node(parent) else { throw WorkspaceError.chatUnavailable }
        if tip.status == .running || index.children(of: tip.id).contains(where: { $0.isChatMessage && $0.status == .running }) {
            throw WorkspaceError.compactionReplyRunning
        }
        let turns = conversationHistory(through: tip, index: index, includeMeeting: false)
        let result = tip.isCompactionReceipt == true ? turns : ChatContextCompaction.completed(turns)
        let before = ChatContextCompaction.byteCount(turns)
        let after = ChatContextCompaction.byteCount(result)
        let body = WorkspaceChatReceipt.compactionBody(before: before, after: after)
        let command = ResourceNode(parentID: tip.id, title: request.text.trimmingCharacters(in: .whitespacesAndNewlines), content: .message(role: .user, body: request.text))
        var receipt = ResourceNode(id: receiptID, parentID: command.id, title: WorkspaceChatReceipt.author,
            content: .message(role: .assistant, body: body), status: .complete)
        receipt.isCompactionReceipt = true
        state.nodes += [command, receipt]
        await publish(barrier: true)
        return receipt.id
    }

    /// Reapply branch checkpoints to the current saved messages so that later edits are respected.
    func conversationHistory(through tip: ResourceNode, index: WorkspaceIndex, includeMeeting: Bool = true) -> [ModelTurn] {
        let ancestry = index.ancestors(of: tip.id) + [tip]
        // Branch from Message attaches a conversation directly to the selected
        // turn. Keep its ancestors, never its siblings or later replies.
        // Independent sub-conversations and agents still start fresh histories.
        let root = ancestry.indices.last { i in
            let node = ancestry[i]
            if node.content.kind == .agent { return true }
            guard node.content.kind == .conversation else { return false }
            return i == 0 || !ancestry[i - 1].isChatMessage || ancestry[i - 1].meetingSource != nil
        }
        let path = ancestry[(root ?? 0)...]
        let commands = Set(path.filter { $0.isCompactionReceipt == true }.compactMap(\.parentID))
        let messageIDs = Set(path.filter { $0.content.kind == .message }.map(\.id))
        var history: [ModelTurn] = []
        var newTurns = false
        for node in path {
            if node.isCompactionReceipt == true {
                if newTurns { history = ChatContextCompaction.completed(history) }
                newTurns = false
                continue
            }
            guard !commands.contains(node.id), node.meetingSource == nil, node.actionCall == nil,
                case .message(let role, let body) = node.content else { continue }
            if let turns = node.modelTurns, !turns.isEmpty {
                history += turns
            } else {
                guard !body.isEmpty, role != .assistant || node.status != .failed else { continue }
                let references = (node.contextIDs ?? []).filter { !messageIDs.contains($0) }.compactMap(index.node)
                history.append(ModelTurn(role: role, content: AgentPrompt.historyContent(body, references: references)))
            }
            newTurns = true
        }
        if includeMeeting, let meeting = path.first, meeting.content == .conversation, meeting.meetingSource != nil,
            let transcript = MeetingAIContext.transcript(for: meeting.id, in: state) {
            history.insert(ModelTurn(role: .user, content: transcript), at: 0)
        }
        return history
    }
}
