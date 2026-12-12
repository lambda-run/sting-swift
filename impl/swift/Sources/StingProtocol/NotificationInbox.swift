import Foundation

public struct WorkspaceNotice: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case finished, failed, approval, connection, error, review
    }
    public let id: String
    public let key: NoticeKey
    public let kind: Kind
    public let title: String
    public let detail: String
    public let resourceID: String?
    public let createdAt: Date
    public var isPending: Bool { kind == .approval && !resolved }
    public var displayTitle: String {
        if kind == .finished && title.hasPrefix("Finished: ") {
            return String(title.dropFirst("Finished: ".count))
        }
        // Older inboxes used attention language for ordinary errors.
        guard kind == .error else { return title }
        switch title {
        case "Needs attention": return "Workspace error"
        case "Settings need attention": return "Settings error"
        default: return title
        }
    }
    public var read = false
    public var resolved = false

    package func heading(in index: WorkspaceIndex) -> String {
        guard isPending, let resourceID else { return displayTitle }
        let chain = index.ancestors(of: resourceID)
        let owner =
            chain.last { $0.task != nil || $0.content.kind == .project }
            ?? chain.last { $0.content.kind == .conversation }
        guard let owner else { return displayTitle }
        return displayTitle + " · " + owner.title
    }
}

public enum NotificationBadge: Equatable, Sendable {
    case approvals(Int)
    case unread(Int)

    public var count: Int {
        switch self {
        case .approvals(let count), .unread(let count): count
        }
    }
    public var text: String { count == 0 ? "" : count > 99 ? "99+" : String(count) }
    public var label: String {
        switch self {
        case .approvals(let count): "\(count) awaiting approval"
        case .unread(0): "All caught up"
        case .unread(let count): "\(count) unread"
        }
    }
    public var needsDecision: Bool {
        if case .approvals = self { return true }
        return false
    }
}

public struct NotificationInbox: Codable, Equatable, Sendable {
    private static let historyLimit = 100
    public private(set) var notices: [WorkspaceNotice] = []
    public var unreadCount: Int { notices.count { !$0.read } }
    public var badge: NotificationBadge {
        let pending = notices.count(where: \.isPending)
        return pending > 0 ? .approvals(pending) : .unread(unreadCount)
    }
    public var orderedNotices: [WorkspaceNotice] {
        notices.filter(\.isPending) + notices.filter { !$0.isPending }
    }
    public func decisionIDs(selected: Set<String>, reviewing: String?) -> Set<String> {
        let targets = reviewing.map { Set([$0]) } ?? selected
        return Set(notices.lazy.filter { $0.isPending && targets.contains($0.id) }.map(\.id))
    }
    public init() {}

    // History is bounded. A request still waiting for a decision isn't history.
    private mutating func trimHistory() {
        guard notices.count > Self.historyLimit else { return }
        var history = 0
        notices.removeAll { notice in
            guard !notice.isPending else { return false }
            history += 1
            return history > Self.historyLimit
        }
    }

    @discardableResult public mutating func record(
        key: NoticeKey, kind: WorkspaceNotice.Kind, title: String, detail: String = "",
        resourceID: String? = nil, read: Bool = false, at now: Date = Date()
    ) -> String {
        if let existing = notices.first(where: { $0.key == key }) { return existing.id }
        var notice = WorkspaceNotice(
            id: UUID().uuidString, key: key, kind: kind, title: String(title.prefix(160)),
            detail: String(detail.prefix(2048)), resourceID: resourceID, createdAt: now)
        notice.read = read
        notices.insert(notice, at: 0)
        trimHistory()
        return notice.id
    }
    public mutating func markRead(_ id: String) {
        if let i = notices.firstIndex(where: { $0.id == id }) { notices[i].read = true }
    }
    public mutating func markRead(_ ids: Set<String>) {
        for i in notices.indices where ids.contains(notices[i].id) { notices[i].read = true }
    }
    public mutating func dismiss(_ ids: Set<String>) {
        notices.removeAll { !$0.isPending && ids.contains($0.id) }
    }
    public mutating func markResourceRead(_ id: String) {
        for i in notices.indices where notices[i].resourceID == id && notices[i].kind != .approval {
            notices[i].read = true
        }
    }
    public mutating func markAllRead() { for i in notices.indices { notices[i].read = true } }
    public mutating func resolve(key: NoticeKey) {
        if let i = notices.firstIndex(where: { $0.key == key }) {
            notices[i].resolved = true
            notices[i].read = true
            trimHistory()
        }
    }
    public mutating func dismiss(_ id: String) { dismiss([id]) }
    public mutating func recordTransitions(
        from old: WorkspaceSnapshot, to new: WorkspaceSnapshot,
        index prepared: WorkspaceIndex? = nil,
        viewedResourceID: String? = nil, activeLocalApproval: NoticeKey? = nil,
        at now: Date = Date()
    ) {
        var pending = Set<NoticeKey>()
        for request in new.hostRequests ?? [] {
            guard case .approval(let spec, _, _) = request.kind else { continue }
            let key = NoticeKey.approval(request.id)
            pending.insert(key)
            record(
                key: key, kind: .approval, title: spec.approvalTitle,
                detail: spec.description, resourceID: request.operationID, at: now)
        }
        for i in notices.indices where notices[i].isPending {
            let key = notices[i].key
            guard key.isHostApproval ? !pending.contains(key) : key != activeLocalApproval else {
                continue
            }
            notices[i].resolved = true
            notices[i].read = true
        }
        trimHistory()

        let running = Set(old.nodes.lazy.filter { $0.status == .running }.map(\.id))
        guard !running.isEmpty else { return }
        let index = prepared ?? WorkspaceIndex(new)
        let completions = new.nodes.filter { node in
            guard node.actionCall == nil, node.status == .complete || node.status == .failed,
                running.contains(node.id)
            else { return false }
            if let task = AgentTask.owner(of: node.id, index: index), task.id != node.id {
                return false
            }
            switch node.content {
            case .process: return true
            case .message(let role, _): return role == .assistant
            default: return node.task != nil
            }
        }
        // Replaying a large batch must not evict its retained rows before we see them.
        for node in completions.suffix(Self.historyLimit) {
            let failed = node.status == .failed
            let title = String(node.title.prefix(while: { !$0.isNewline }))
            let detail =
                failed
                ? FailureDiagnostic.excerpt(
                    from: node.output, preferFirst: node.content.kind != .process)
                    ?? "No diagnostic output recorded."
                : "Ready to view"
            record(
                key: .operation(node.id, status: node.status),
                kind: failed ? .failed : .finished,
                title: failed ? "Failed: \(title)" : "Finished: \(title)",
                detail: detail, resourceID: node.id,
                read: node.id == viewedResourceID
                    || (node.task != nil
                        && viewedResourceID.flatMap { AgentTask.owner(of: $0, index: index)?.id }
                            == node.id),
                at: now)
        }
    }
}
