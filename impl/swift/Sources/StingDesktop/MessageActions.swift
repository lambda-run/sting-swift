import AppKit
import UniformTypeIdentifiers
import StingProtocol
import StingRender

extension WorkspaceStore {
    func requestMessageDeletion(_ id: String) {
        Task {
            guard let node = snapshot.node(id) else { return }
            guard await approve(title: "Delete message?",
                message: "Delete this message and keep the later messages in the conversation. You can undo this with ⌘Z.",
                confirmLabel: "Delete message", destructive: true) else { return }
            do {
                _ = try await execute(.deleteMessage(id: id))
                if selectedID == id { selectedID = node.parentID }
                announce("Message deleted · ⌘Z to undo")
            } catch { self.error = error.localizedDescription }
        }
    }
}

extension MetalWorkspaceView {
    func branchConversation(from node: ResourceNode) {
        let preserveDraft = floating?.hasUnsentWork == true
        Task {
            do {
                guard let id = try await store.execute(.create(parentID: node.id,
                    title: "Branch from " + String(node.title.prefix(50)), content: .conversation)) else { return }
                if preserveDraft {
                    store.announce("Branch created. Your current draft is still open.")
                } else {
                    pendingSession = (id, nil)
                    store.selectedID = id
                }
                needsDisplay = true
            } catch { store.error = error.localizedDescription }
        }
    }
    func exportConversation(_ node: ResourceNode, format: ConversationExport.Format) {
        guard let window, ConversationExport.supports(node) else { return }
        let snapshot = store.snapshot
        let panel = NSSavePanel()
        panel.title = "Export chat"
        panel.allowedContentTypes = [format == .json ? .json : (UTType(filenameExtension: "md") ?? .plainText)]
        let title = node.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = title + "." + format.rawValue
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            Task {
                do {
                    try await Task.detached(priority: .utility) {
                        try ConversationExport.data(root: node, snapshot: snapshot, format: format)
                            .write(to: url, options: .atomic)
                    }.value
                    self.store.announce("Chat exported")
                } catch { self.store.error = error.localizedDescription }
            }
        }
    }
}
