import Foundation
import StingProtocol

/// Prepare immutable cell layouts away from MainActor. Metrics, watch samples
/// and update timestamps are deliberately absent from the content key.
public actor NotebookPreparer {
    private struct RecordKey: Equatable {
        let id: String
        let parentID: String?
        let title: String
        let participant: MessageParticipant?
        let content: NodeContent
        let output: String
        let modelFailure: ModelRequestFailure?
        let status: NodeStatus
        let hasToolCalls: Bool
        let createdAt: Date
        let chatPin: ChatPin?
        let terminalSize: TerminalSize?
        let action: ActionPresentation?
        let audioReferences: [ResourceNode]
        init(_ node: ResourceNode, snapshot: WorkspaceSnapshot) {
            id = node.id
            parentID = node.parentID
            title = node.title
            participant = node.participant
            content = node.content
            output = node.output
            status = node.status
            createdAt = node.createdAt
            modelFailure = node.modelFailure
            chatPin = node.chatPin
            terminalSize = node.terminalSize
            hasToolCalls = node.modelTurns?.contains(where: { !$0.toolCalls.isEmpty }) == true
            action =
                node.actionCall != nil || node.actionResult != nil
                ? ActionPresentation(node: node, snapshot: snapshot) : nil
            audioReferences =
                (node.contextIDs ?? []).compactMap { snapshot.node($0) }.filter {
                    $0.content.kind == .artifact
                } + snapshot.children(of: node.id).filter { $0.content.kind == .artifact }
        }
    }
    private var rootID: String?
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
        let next = records.map { RecordKey($0, snapshot: snapshot) }
        let revision = SVGPresentation.shared.revision
        if rootID == root.id, key == next, self.width == width, self.lineNumbers == lineNumbers, self.activityState == activityState,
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
        key = next
        self.width = width
        notebook = prepared
        preparationCount += 1
        return prepared
    }
}
