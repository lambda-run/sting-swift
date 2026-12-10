import Foundation

public struct RemovalPrompt: Sendable {
    public let title: String
    public let message: String
    public let action: String
    public let itemTitle: String
    public let itemDetail: String
    public let consequence: String
    public let resources: [ResourceNode]
    public let rootIDs: [String]
    public init(selection: RemovalSelection, snapshot: WorkspaceSnapshot) {
        if selection.selectedIDs.count == 1, let node = selection.roots.first {
            self = Self(node: node, snapshot: snapshot)
            return
        }
        let count = selection.selectedIDs.count
        resources = selection.nodes
        rootIDs = selection.roots.map(\.id)
        let selected = selection.nodes.filter { selection.selectedIDs.contains($0.id) }
        let messages = selected.allSatisfy { $0.content.kind == .message }
        let chats = selected.allSatisfy { $0.content.kind == .conversation }
        let files = selection.roots.allSatisfy {
            switch $0.content {
            case .artifact, .textFile, .directory, .project: true
            default: false
            }
        }
        let total = selection.nodes.count
        action =
            files
            ? "Trash \(count) items"
            : "Delete \(total) \(messages ? "messages":chats && total==count ? "chats":"items")"
        title =
            files
            ? "Move \(count) items to Trash?"
            : messages
                ? "Delete \(count) messages?"
                : chats ? "Delete \(count) chats?" : "Remove \(count) items?"
        itemTitle = "\(count) selected items"
        let extra = selection.nodes.count - count
        itemDetail =
            extra > 0
            ? "\(extra) additional \(extra==1 ? "item":"items") inside · \(selection.nodes.count) total"
            : "\(selection.nodes.count) items total"
        var effect =
            selection.filePaths.isEmpty
            ? "Removes the selected items from this workspace."
            : files
                ? "Moves the selected files to macOS Trash."
                : "Removes the selected items; selected local files go to macOS Trash."
        if selection.nodes.contains(where: { $0.status == .running }) {
            effect += " Running work will stop."
        }
        consequence = effect
        message = title + " " + itemDetail + ". " + effect
    }
    public init(node: ResourceNode, snapshot: WorkspaceSnapshot) {
        let ids = snapshot.descendants(of: node.id)
        let children = snapshot.nodes.filter { ids.contains($0.id) }
        resources = [node] + children
        rootIDs = [node.id]
        if case .machine(let host) = node.content, !host.isLocal {
            title = "Remove remote connection?"
            action = "Remove from Sting"
            itemTitle = node.title
            itemDetail = host.rawValue
            consequence =
                "Stops work using this remote and removes its saved entry and items from Sting. Remote files and SSH configuration are kept. Undo restores the entry, without restarting work."
            message = "Remove “\(node.title)” from Sting? " + consequence
            return
        }
        let kind = node.content.kind
        let chat = kind == .conversation, messageNode = kind == .message
        let file: Bool
        switch node.content {
        case .artifact, .textFile, .directory, .project: file = true
        default: file = false
        }
        let total = children.count + 1
        action =
            file
            ? "Trash 1 item"
            : total > 1
                ? "Delete \(total) items"
                : chat ? "Delete 1 chat" : (messageNode ? "Delete 1 message" : "Delete 1 item")
        title =
            (file
                ? "Move to Trash"
                : chat
                    ? "Delete chat"
                    : messageNode
                        ? "Delete message" : kind == .process ? "Remove command" : "Remove item")
            + "?"
        let count = children.filter { $0.content.kind == .message }.count
        itemTitle = node.title
        itemDetail =
            children.isEmpty
            ? kind.rawValue.capitalized
            : "\(children.count) \(children.count == 1 ? "item":"items") inside"
        var effect = file ? "Moves to macOS Trash." : "Removes this from the workspace."
        if ([node] + children).contains(where: { $0.status == .running }) {
            effect += " Running work will stop."
        }
        if !file,
            ([node] + children).contains(where: { item in
                switch item.content {
                case .artifact, .textFile, .project, .directory: return true
                default: return false
                }
            })
        {
            effect += " Files on disk are kept."
        }
        consequence = effect
        var body = "“\(node.title)”"
        if count > 0 && (chat || messageNode) {
            body +=
                " and \(count) \(messageNode ? (count == 1 ? "reply":"replies"):(count == 1 ? "message":"messages"))"
        } else if !children.isEmpty {
            body += " and \(children.count) items inside it"
        }
        body +=
            file
            ? " will be moved to macOS Trash."
            : (chat || messageNode ? " will be deleted." : " will be removed from this workspace.")
        if ([node] + children).contains(where: { $0.status == .running }) {
            body += " Running work will stop."
        }
        if !file,
            ([node] + children).contains(where: { item in
                switch item.content {
                case .artifact, .textFile, .project, .directory: return true
                default: return false
                }
            })
        {
            body += " Files on disk will be kept."
        }
        message = body
    }
}
