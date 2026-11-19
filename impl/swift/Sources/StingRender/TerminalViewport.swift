import OneShotUI
import StingProtocol

/// A dedicated output pane owns the PTY size ahead of a pinned preview or chat.
public struct TerminalViewport: Codable, Sendable {
    public let resourceID: String
    public let rect: Rect
    public let priority: Int
    public init(_ resourceID: String, in rect: Rect, priority: Int) {
        self.resourceID = resourceID
        self.rect = rect
        self.priority = priority
    }
    public var size: TerminalSize { .fitting(width: rect.width, height: rect.height) }
    public static func owners(_ viewports: [Self], snapshot: WorkspaceSnapshot) -> [String: Self] {
        var owners: [String: Self] = [:]
        for viewport in viewports where viewport.rect.width > 0 && viewport.rect.height > 0 {
            guard let node = snapshot.node(viewport.resourceID), node.status == .running,
                let session = node.execution?.sessionID
                    ?? (node.execution?.isSession == true ? node.id : nil)
            else { continue }
            if let old = owners[session],
                old.priority > viewport.priority
                    || (old.priority == viewport.priority
                        && old.rect.width * old.rect.height >= viewport.rect.width
                            * viewport.rect.height)
            {
                continue
            }
            owners[session] = viewport
        }
        return owners
    }
}
