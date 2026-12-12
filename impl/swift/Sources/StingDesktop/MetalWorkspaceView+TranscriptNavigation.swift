import AppKit
import StingRender
import StingProtocol

extension MetalWorkspaceView {
    /// Resource panes consume normal-mode movement before the resource tree does.
    @discardableResult func moveTranscript(rows: Int = 0, columns: Int = 0, goTo: Int? = nil,
        halfPages: Int = 0, center: Bool = false)
        -> Bool
    {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == canvas.activePane }),
            let notebook = canvas.notebook(for: pane), !notebook.navigationLines.isEmpty,
            let frame = motion.current[pane.id] ?? targetFrames[pane.id]
        else { return false }
        let content = paneContent(frame)
        let viewport = SessionLayout(
            content: content, inputHeight: canvas.inputHeights[pane.id] ?? 0
        ).transcript
        let lines = notebook.navigationLines
        let scroll = canvas.paneScroll[pane.id] ?? 0
        var cursor =
            canvas.transcriptCursors[pane.id]
            ?? TranscriptCursor(
                rootID: notebook.rootID,
                row: lines.firstIndex { $0.y + $0.height > scroll } ?? 0)
        if cursor.rootID != notebook.rootID { cursor = .init(rootID: notebook.rootID) }
        let visibleHeight = max(24, notebook.transcriptHeight(in: viewport))
        if let goTo {
            cursor.go(to: goTo, in: lines)
        } else if halfPages != 0 {
            let current = min(lines.count - 1, max(0, cursor.row))
            let target = lines[current].y + visibleHeight / 2 * Double(halfPages)
            let row = lines.firstIndex { $0.y >= target } ?? lines.count - 1
            cursor.go(to: row, in: lines)
        } else {
            cursor.move(rows: rows, columns: columns, in: lines)
        }
        canvas.transcriptCursors[pane.id] = cursor
        let line = lines[cursor.row]
        let next: Double
        if center {
            next = line.y + min(line.height, 24) / 2 - visibleHeight / 2
        } else if halfPages != 0 {
            next = min(line.y, max(scroll + visibleHeight / 2 * Double(halfPages), line.y + min(line.height, 24) - visibleHeight))
        } else if line.y < scroll {
            next = line.y
        } else if line.y + min(line.height, 24) > scroll + visibleHeight {
            next = line.y + min(line.height, 24) - visibleHeight
        } else {
            next = scroll
        }
        if let offset = canvas.scrollNotebook(in: pane.id, viewport: viewport, by: next - scroll) {
            meetingDidScroll(in: pane.id, notebook: notebook, viewport: viewport, from: scroll, to: offset)
        }
        followSessionOutput = false
        canvas.contentActionFocus = nil
        needsDisplay = true
        return true
    }
}
