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

    package var reviewMessage: String {
        let roots = Set(rootIDs)
        let targets = resources.filter { roots.contains($0.id) }.map {
            $0.content.diskPath ?? $0.title
        }
        return message + "\n\n" + targets.joined(separator: "\n")
    }

    private static func plural(_ count: Int, one: String, many: String) -> String {
        count == 1 ? one : many
    }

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
        let files = selection.roots.allSatisfy { $0.content.diskPath != nil }
        let total = selection.nodes.count
        if files {
            action = "Trash \(count) items"
            title = "Move \(count) items to Trash?"
        } else if messages {
            action = "Delete \(total) messages"
            title = "Delete \(count) messages?"
        } else if chats {
            let kind = total == count ? "chats" : "items"
            action = "Delete \(total) \(kind)"
            title = "Delete \(count) chats?"
        } else {
            action = "Delete \(total) items"
            title = "Remove \(count) items?"
        }
        itemTitle = "\(count) selected items"
        let extra = selection.nodes.count - count
        if extra > 0 {
            let extraKind = Self.plural(extra, one: "item", many: "items")
            itemDetail = "\(extra) additional \(extraKind) inside · \(selection.nodes.count) total"
        } else {
            itemDetail = "\(selection.nodes.count) items total"
        }
        var effect: String
        if selection.filePaths.isEmpty {
            effect = "Removes the selected items from this workspace."
        } else if files {
            effect = "Moves the selected files to macOS Trash."
        } else {
            effect = "Removes the selected items; selected local files go to macOS Trash."
        }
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
        let file = node.content.diskPath != nil
        let total = children.count + 1
        if file {
            action = "Trash 1 item"
        } else if total > 1 {
            action = "Delete \(total) items"
        } else if chat {
            action = "Delete 1 chat"
        } else if messageNode {
            action = "Delete 1 message"
        } else {
            action = "Delete 1 item"
        }
        if file {
            title = "Move to Trash?"
        } else if chat {
            title = "Delete chat?"
        } else if messageNode {
            title = "Delete message?"
        } else if kind == .process {
            title = "Remove command?"
        } else {
            title = "Remove item?"
        }
        let count = children.filter { $0.content.kind == .message }.count
        itemTitle = node.title
        if children.isEmpty {
            itemDetail = kind.rawValue.capitalized
        } else {
            let childKind = Self.plural(children.count, one: "item", many: "items")
            itemDetail = "\(children.count) \(childKind) inside"
        }
        let stopsWork = resources.contains { $0.status == .running }
        let keepsFiles = !file && children.contains { $0.content.diskPath != nil }
        var effect = file ? "Moves to macOS Trash." : "Removes this from the workspace."
        if stopsWork { effect += " Running work will stop." }
        if keepsFiles { effect += " Files on disk are kept." }
        consequence = effect
        var body = "“\(node.title)”"
        if count > 0 && (chat || messageNode) {
            let relatedKind = messageNode
                ? Self.plural(count, one: "reply", many: "replies")
                : Self.plural(count, one: "message", many: "messages")
            body += " and \(count) \(relatedKind)"
        } else if !children.isEmpty {
            body += " and \(children.count) items inside it"
        }
        if file {
            body += " will be moved to macOS Trash."
        } else if chat || messageNode {
            body += " will be deleted."
        } else {
            body += " will be removed from this workspace."
        }
        if stopsWork { body += " Running work will stop." }
        if keepsFiles { body += " Files on disk will be kept." }
        message = body
    }
}

extension ActionSpec {
    var approvalTitle: String {
        if let action = BuiltinAction.resolve(name) { return action.title + "?" }
        return "Allow \(name)?"
    }
}

/// Both review surfaces read the live request. The inbox only saves its short description.
package struct ApprovalPrompt {
    package let title: String
    package let message: String
    package let removal: RemovalPrompt?

    package init(
        spec: ActionSpec, call: ActionCall, operationID: String, snapshot: WorkspaceSnapshot
    ) {
        let risk = snapshot.nodes.first {
            $0.actionCall?.id == call.id && $0.parentID == operationID
        }?.actionRisk
        let assessment = risk.map { "\($0.level.rawValue): \($0.reason)\n\n" } ?? ""
        if spec.name == BuiltinAction.resourceRemove.rawValue,
            let ids = call.arguments[ActionField.resourceIDs.rawValue]?.strings,
            let plan = try? RemovalSelection(ids: ids, snapshot: snapshot)
        {
            let prompt = RemovalPrompt(selection: plan, snapshot: snapshot)
            removal = prompt
            title = prompt.title
            message = assessment + prompt.reviewMessage
            return
        }
        removal = nil
        title = spec.approvalTitle
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let arguments = (try? encoder.encode(call.arguments)).map {
            String(decoding: $0, as: UTF8.self)
        }
        message = assessment + spec.description + "\n\n" + (arguments ?? "Arguments unavailable")
    }
}
