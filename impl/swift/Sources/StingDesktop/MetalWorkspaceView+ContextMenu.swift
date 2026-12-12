import AppKit
import OneShotUI
import StingAppKit
import StingProtocol
import StingRender

enum ConversationMenuAction: String {
    case rerunDiarization, conversationJSON, conversationYAML, copyConversationJSON, exportMarkdown, exportJSON

    static func items(for node: ResourceNode) -> [UIMenuItem] {
        var items: [UIMenuItem] = []
        if node.content == .conversation, node.meetingSource?.historyPath != nil {
            items.append(.init(rerunDiarization.rawValue, "Rerun Speaker Diarization"))
        }
        if node.content == .conversation || node.content.kind == .agent || node.isChatMessage {
            items.append(.init(conversationJSON.rawValue, ConversationSourceFormat.json.menuTitle))
            items.append(.init(conversationYAML.rawValue, ConversationSourceFormat.yaml.menuTitle))
            items.append(.init(copyConversationJSON.rawValue, "Copy conversation JSON"))
        }
        if ConversationExport.supports(node) {
            items.append(.init("export", "Export Chat", children: [
                .init(exportMarkdown.rawValue, "Markdown…"), .init(exportJSON.rawValue, "JSON…"),
            ]))
        }
        return items
    }
}

extension MetalWorkspaceView {
    func showWorkspaceContextMenu(
        items: [UIMenuItem], label: String, at point: NSPoint, perform: @escaping (String) -> Void
    ) {
        guard !presentationSuspended, !layoutWasClosed else { return }
        actionMenu.show(label, items: items, at: point, in: self) { [weak self] action in
            guard let self, !presentationSuspended, !layoutWasClosed else { return }
            perform(action)
        }
    }

    func performConversationAction(_ action: ConversationMenuAction, for node: ResourceNode, in paneID: String? = nil) {
        switch action {
        case .rerunDiarization: store.rerunMeetingDiarization(for: node)
        case .exportMarkdown: exportConversation(node, format: .markdown)
        case .exportJSON: exportConversation(node, format: .json)
        case .conversationJSON, .conversationYAML, .copyConversationJSON:
            if let paneID { canvas.activePane = paneID }
            conversationSource(for: node, format: action == .conversationYAML ? .yaml : .json, copy: action == .copyConversationJSON)
        }
    }

    func conversationSource(for node: ResourceNode, format: ConversationSourceFormat, copy: Bool) {
        let snapshot = store.snapshot, index = store.index
        let roots = ConversationDocument.roots(in: snapshot, index: index)
        let ids = Set(roots.map(\.id))
        guard let root = (index.ancestors(of: node.id) + [node]).last(where: { ids.contains($0.id) }) else { return }
        if copy {
            do {
                let data = try ConversationDocument.make(root: root, snapshot: snapshot, index: index, roots: roots).jsonData()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
            } catch { store.error = error.localizedDescription }
        } else {
            store.selectedID = root.id
            insertOrChat(conversationFormat: format)
        }
    }
}
