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
    public var read = false
    public var resolved = false
}

/// Owned by the desktop's MainActor; independent of windows and the resource graph.
public struct NotificationInbox: Codable, Equatable, Sendable {
    public private(set) var notices: [WorkspaceNotice] = []
    public var unreadCount: Int { notices.filter { !$0.read }.count }
    public init() {}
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
        if notices.count > 100 { notices.removeLast(notices.count - 100) }
        return notice.id
    }
    public mutating func markRead(_ id: String) {
        if let i = notices.firstIndex(where: { $0.id == id }) { notices[i].read = true }
    }
    public mutating func markRead(_ ids: Set<String>) {
        for i in notices.indices where ids.contains(notices[i].id) { notices[i].read = true }
    }
    public mutating func dismiss(_ ids: Set<String>) { notices.removeAll { ids.contains($0.id) } }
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
        }
    }
    public mutating func dismiss(_ id: String) { notices.removeAll { $0.id == id } }
    public mutating func recordTransitions(
        from old: WorkspaceSnapshot, to new: WorkspaceSnapshot, viewedResourceID: String? = nil,
        at now: Date = Date()
    ) {
        let running = Set(old.nodes.lazy.filter { $0.status == .running }.map(\.id))
        let index = WorkspaceIndex(new)
        for node in new.nodes
        where node.actionCall == nil && [.complete, .failed, .cancelled].contains(node.status)
            && running.contains(node.id)
        {
            if let task = AgentTask.owner(of: node.id, index: index), task.id != node.id {
                continue
            }
            let relevant: Bool
            switch node.content {
            case .process: relevant = true
            case .message(let role, _): relevant = role == .assistant
            default: relevant = node.task != nil
            }
            guard relevant, node.status != .cancelled else { continue }
            record(
                key: .operation(node.id, status: node.status),
                kind: node.status == .failed ? .failed : .finished,
                title: node.status == .failed ? "Failed: \(node.title)" : "Finished: \(node.title)",
                detail: node.status == .failed ? node.output : "Ready to view", resourceID: node.id,
                read: node.id == viewedResourceID
                    || (node.task != nil
                        && viewedResourceID.flatMap { AgentTask.owner(of: $0, index: index)?.id }
                            == node.id),
                at: now)
        }
        for request in new.hostRequests ?? [] {
            if case .approval(let spec, _, _) = request.kind {
                record(
                    key: .approval(request.id), kind: .approval, title: "Approval requested",
                    detail: spec.description, resourceID: request.operationID, at: now)
            }
        }
        let pending = Set((new.hostRequests ?? []).map { NoticeKey.approval($0.id) })
        for notice in notices
        where notice.kind == .approval && !notice.resolved && notice.key.isHostApproval
            && !pending.contains(notice.key)
        {
            resolve(key: notice.key)
        }
    }
}
