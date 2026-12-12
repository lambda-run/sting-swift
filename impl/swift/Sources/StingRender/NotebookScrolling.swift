import OneShotUI
import Foundation

public extension CanvasState {
    /// Prepared transcripts belong to a pane: the same chat can have different widths.
    func notebook(for pane: Pane) -> Notebook? {
        guard pane.content == .resource, pane.view == .automatic,
            editing[pane.id] == nil, hexEditing[pane.id] == nil
        else { return nil }
        guard let notebook = notebooks[pane.id], notebook.rootID == pane.resourceID else {
            return nil
        }
        return notebook
    }

    /// Normalize before applying input so restored or resized panes respond immediately.
    /// Both the renderer and saved tab must observe this same bounded position.
    @discardableResult
    mutating func scrollNotebook(
        in paneID: String, viewport: Rect, by delta: Double = 0,
        followOutput: Bool = false
    ) -> Double? {
        guard let pane = panes.leaves.first(where: { $0.id == paneID }),
            let notebook = notebook(for: pane)
        else { return nil }
        let current = notebook.scrollOffset(
            paneScroll[paneID] ?? pane.activeTab?.scroll ?? 0, in: viewport)
        let proposed =
            followOutput ? Double.greatestFiniteMagnitude : current + (delta.isFinite ? delta : 0)
        let offset = notebook.scrollOffset(proposed, in: viewport)
        paneScroll[paneID] = offset
        if pane.activeTab?.scroll != offset {
            panes = panes.updating(paneID) { $0.saveScroll(offset) }
        }
        return offset
    }
}
