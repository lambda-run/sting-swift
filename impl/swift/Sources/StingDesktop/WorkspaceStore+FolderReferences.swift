import AppKit
import StingAppKit
import StingProtocol
import StingRender

extension WorkspaceStore {
    func addFoldersToWorkspace(_ ids: [String], workspaceID: String) async throws {
        for sourceID in ids {
            _ = try await execute(.linkFolder(sourceID: sourceID, workspaceID: workspaceID))
        }
        announce(ids.count == 1 ? "Folder added to workspace" : "Folders added to workspace")
    }

    func chooseWorkspaceForSelectedFolder() {
        guard let source = selected, source.remoteFileSource == nil,
            WorkspaceFolderReference.path(of: source) != nil
        else {
            error = "Select a folder in the filesystem, then choose Add Folder to Workspace."
            return
        }
        guard let view = NSApp.keyWindow?.contentView else { return }
        let workspaces = snapshot.nodes.filter { $0.content == .workspace }
        let choices =
            workspaces.map { PopoverChoice(title: $0.title, detail: "Add a folder reference") }
            + [PopoverChoice(title: "New workspace…", detail: "Create a workspace for this folder")]
        workspaceFolderChooser?.close()
        do {
            workspaceFolderChooser = try ChoicePopover(
                title: "Add \(source.title) to workspace", choices: choices,
                choose: { [weak self] index in
                    guard let self else { return }
                    if index < workspaces.count {
                        Task {
                            do {
                                try await self.addFoldersToWorkspace(
                                    [source.id], workspaceID: workspaces[index].id)
                            } catch { self.error = error.localizedDescription }
                        }
                    } else {
                        self.prompt(title: "New workspace", initial: source.title) {
                            [weak self] title in
                            guard let self else { return }
                            Task {
                                do {
                                    guard
                                        let id = try await self.execute(
                                            .create(
                                                parentID: nil, title: title, content: .workspace))
                                    else { return }
                                    try await self.addFoldersToWorkspace(
                                        [source.id], workspaceID: id)
                                } catch { self.error = error.localizedDescription }
                            }
                        }
                    }
                }, dismissed: { [weak self] in self?.workspaceFolderChooser = nil })
            workspaceFolderChooser?.show(
                above: NSRect(x: 24, y: view.bounds.height - 40, width: 260, height: 28), in: view)
        } catch { self.error = error.localizedDescription }
    }
}
