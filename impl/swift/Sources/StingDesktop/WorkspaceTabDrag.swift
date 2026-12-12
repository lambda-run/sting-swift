import StingAppKit
import AppKit
import StingRender

/// Pasteboard tokens resolve only to a live in-process drag; imported JSON cannot move tabs.
@MainActor final class WorkspaceTabDrag {
    static var current: WorkspaceTabDrag?
    let token = UUID().uuidString
    weak var source: MetalWorkspaceView?
    let tab: PaneControlTarget
    var handled = false
    var cancelled = false
    private var monitor: Any?
    init(source: MetalWorkspaceView, tab: PaneControlTarget) {
        self.source = source
        self.tab = tab
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { self?.cancelled = true }
            return event
        }
    }
    func finish() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        Self.current = nil
    }
    static func resolve(_ board: NSPasteboard) -> WorkspaceTabDrag? {
        guard let current, board.string(forType: .stingTab) == current.token, !current.cancelled
        else { return nil }
        return current
    }
}
