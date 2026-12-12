import StingProtocol

/// Only explicit host presentation requests, approvals and actual failed work
/// appear here. Generic project/agent inventory belongs in the browser.
public struct MobileAttentionItem: Sendable {
    public let title: String
    public let detail: String
    public let resourceID: String
    public let approvalID: String?
    public let failed: Bool
}
public enum MobileAttention {
    public static func items(in snapshot: WorkspaceSnapshot) -> [MobileAttentionItem] {
        let index = WorkspaceIndex(snapshot)
        var items: [MobileAttentionItem] = [], seen = Set<String>()
        for request in snapshot.hostRequests ?? [] {
            switch request.kind {
            case .approval(let spec, _, _):
                items.append(
                    .init(
                        title: "Approval needed", detail: spec.description,
                        resourceID: request.operationID, approvalID: request.id, failed: false))
                seen.insert(request.operationID)
            case .present(let id, _):
                guard let node = index.node(id), seen.insert(id).inserted else { continue }
                items.append(
                    .init(
                        title: node.title, detail: "Ready for you to review", resourceID: id,
                        approvalID: nil, failed: false))
            case .arrange: break
            }
        }
        for node in snapshot.nodes
        where node.chatPin?.isPinned == true && seen.insert(node.id).inserted {
            items.append(
                .init(
                    title: node.title, detail: "Pinned for review", resourceID: node.id,
                    approvalID: nil, failed: false))
        }
        for node in snapshot.nodes where node.status == .failed && seen.insert(node.id).inserted {
            items.append(
                .init(
                    title: node.title, detail: FailureDiagnostic.excerpt(from: node.output, preferFirst: node.content.kind != .process) ?? "Failed", resourceID: node.id,
                    approvalID: nil, failed: true))
        }
        return items
    }
}
