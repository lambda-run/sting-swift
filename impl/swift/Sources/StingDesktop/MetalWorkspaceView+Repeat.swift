import AppKit
import StingProtocol
import StingRender

extension MetalWorkspaceView {
    func repeatLastChange(count: Int? = nil) {
        guard let command = store.repeatCommand.replay(count: count) else {
            store.announce("Nothing to repeat")
            return
        }
        if let buffer = command.bufferCommand {
            var changed = false
            for _ in 0..<command.count {
                let before = canvas.panes.leaves.flatMap { $0.tabs.map(\.id) }
                executeBufferCommand(buffer, paneID: canvas.activePane)
                // A refused close or asynchronous save must not stack prompts.
                if before == canvas.panes.leaves.flatMap({ $0.tabs.map(\.id) }) { break }
                changed = true
            }
            if changed { store.repeatCommand.recordBufferClose(buffer, count: command.count) }
        } else {
            if command.id == .removeLine, treeNavigationPane?.id != canvas.activePane { return }
            performWorkspaceChange(command.id, count: command.count)
        }
    }

    func performWorkspaceChange(_ action: CommandID, count: Int = 1) {
        if action == .removeLine || action == .deleteTextLine || action == .remove {
            switch canvas.deleteTarget(for: action, index: store.index) {
            case .treeRows: removeSelectedTreeRows(count: count)
            case .documentLines:
                let count = CommandRepeatState.count(count, for: .deleteTextLine)
                if let editor = documentEditor, editor.paneID == canvas.activePane {
                    if editor.deleteLines(count) { store.repeatCommand.record(.deleteTextLine, count: count) }
                } else if let target = sourceEditTarget(.deleteLines(count)) {
                    insertOrChat(source: target)
                }
            case nil: break
            }
            return
        }
        let count = CommandRepeatState.count(count, for: action)
        for _ in 0..<count { store.perform(action, in: window) }
        if ![CommandID.rename, .folder, .workspace].contains(action) {
            store.repeatCommand.record(action, count: count)
        }
    }

    private func removeSelectedTreeRows(count: Int) {
        let rows = treeProjection().rows.map(\.id)
        guard let selected = store.selectedID, let start = rows.firstIndex(of: selected) else {
            store.announce("Select an item to remove")
            return
        }
        let count = CommandRepeatState.count(count, for: .removeLine)
        let ids = count == 1 && store.selectedIDs.count > 1
            ? rows.filter { store.selectedIDs.contains($0) }
            : Array(rows[start..<min(rows.count, start + count)])
        do {
            let plan = try RemovalSelection(ids: ids, snapshot: store.snapshot)
            let removedRows = rows.indices.filter { plan.removedIDs.contains(rows[$0]) }
            let end = removedRows.last ?? start
            let next = rows.dropFirst(end + 1).first { !plan.removedIDs.contains($0) }
                ?? rows.prefix(start).last { !plan.removedIDs.contains($0) }
            store.requestRemoval(ids, repeatCount: max(count, ids.count)) { [weak self] in
                guard let self, let next, self.store.index.node(next) != nil else { return }
                self.previewPolicy.navigate(to: next)
                self.store.selectedID = next
                self.revealSelection()
                self.needsDisplay = true
            }
        } catch { store.error = error.localizedDescription }
    }
}
