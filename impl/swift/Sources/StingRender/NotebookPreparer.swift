import Foundation
import StingProtocol

/// Prepare immutable cell layouts away from MainActor. Metrics and watch samples
/// are absent from the content key unless a visible cell uses them.
public actor NotebookPreparer {
    private struct RecordKey: Equatable {
        let id: String
        let parentID: String?
        let title: String
        let participant: MessageParticipant?
        let content: NodeContent
        let output: String
        let replySeconds: Double?
        let thinkingSummary: ModelThinkingSummary?
        let modelRoundThinking: [Int: ModelThinkingSummary]?
        let replyUsage: [ConnectionUsage]?
        let modelFailure: ModelRequestFailure?
        let status: NodeStatus
        let modelTurns: [ModelTurn]?
        let modelRequestCount: Int
        let createdAt: Date
        let chatPin: ChatPin?
        let terminalSize: TerminalSize?
        let action: ActionPresentation?
        let actionElapsed: Double?
        var attachmentReferences: [ResourceNode]
        let referencedPin: ChatPin?
        init(_ node: ResourceNode, snapshot: WorkspaceSnapshot, index: WorkspaceIndex) {
            id = node.id
            parentID = node.parentID
            title = node.title
            participant = node.participant
            content = node.content
            output = node.output
            status = node.status
            createdAt = node.createdAt
            replySeconds = node.modelReplySeconds
            thinkingSummary = node.thinkingSummary
            modelRoundThinking = node.modelRoundThinking
            replyUsage = node.status == .running ? nil : node.connectionUsage
            modelFailure = node.modelFailure
            chatPin = node.chatPin
            referencedPin = node.actionCall?.arguments[ActionField.resourceID.rawValue]?.string
                .flatMap { index.node($0)?.chatPin }
            terminalSize = node.terminalSize
            modelTurns = node.modelTurns?.map {
                ModelTurn(role: $0.role, content: $0.content, toolCalls: $0.toolCalls)
            }
            modelRequestCount = node.agentRoundPrompts?.count ?? 0
            action =
                node.actionCall != nil || node.actionResult != nil
                ? ActionPresentation(node: node, snapshot: snapshot) : nil
            actionElapsed =
                action?.status == .operation(.complete)
                ? ActivityPresentation.elapsed(for: node, snapshot: snapshot) : nil
            attachmentReferences =
                (node.contextIDs ?? []).compactMap { index.node($0) }.filter {
                    $0.content.kind == .artifact || ResourceViewKind.preferred(for: $0) == .csv
                } + index.children(of: node.id).filter { $0.content.kind == .artifact || ResourceViewKind.preferred(for: $0) == .csv }
            if let target = node.actionCall?.arguments[ActionField.resourceID.rawValue]?.string.flatMap(index.node),
                ResourceViewKind.preferred(for: target) == .csv { attachmentReferences.append(target) }
        }
    }
    private var rootID: String?
    private var meetingSource: MeetingSource?
    private var meetingRecording: ResourceNode?
    private var key: [RecordKey] = []
    private var activityState = ActivityViewState()
    private var width: Double?
    private var lineNumbers = false
    private var notebook: Notebook?
    private var svgRevision = -1
    public private(set) var preparationCount = 0
    public init() {}
    public func prepare(
        root: ResourceNode, snapshot: WorkspaceSnapshot, index: WorkspaceIndex, width: Double,
        activityState: ActivityViewState = .init(), lineNumbers: Bool = false
    ) -> Notebook {
        let records = Notebook.records(
            root: root, index: index, includeRoot: root.content.kind == .message, snapshot: snapshot
        )
        let next = records.map { RecordKey($0, snapshot: snapshot, index: index) }
        let recording = root.meetingSource.flatMap { _ in index.node(root.id + ":recording") }
        let revision = SVGPresentation.shared.revision
        if rootID == root.id, meetingSource == root.meetingSource, meetingRecording == recording,
            key == next, self.width == width, self.lineNumbers == lineNumbers, self.activityState == activityState,
            let notebook, !notebook.usesSVGPresentation || svgRevision == revision
        {
            return notebook
        }
        let prepared = Notebook(
            records: records, rootID: root.id, snapshot: snapshot,
            previous: rootID == root.id ? notebook : nil, activityState: activityState
        ).measured(width: width, lineNumbers: lineNumbers)
        self.lineNumbers = lineNumbers
        self.activityState = activityState
        svgRevision = revision
        rootID = root.id
        meetingSource = root.meetingSource
        meetingRecording = recording
        key = next
        self.width = width
        notebook = prepared
        preparationCount += 1
        return prepared
    }
}
