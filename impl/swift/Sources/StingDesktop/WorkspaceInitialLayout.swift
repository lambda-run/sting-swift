import StingAppKit
import StingProtocol
import StingRender

struct WorkspaceInitialLayout {
    var canvas: CanvasState
    var inputHeights: [String: Double]
    var saved: PaneLayoutMemory?

    init(panes: PaneTree?, saved: PaneLayoutMemory?, showNavigation: Bool, navigationOnRight: Bool)
    {
        var canvas = CanvasState()
        canvas.sidebar = false
        if let panes {
            canvas.panes = panes
            canvas.activePane = panes.leaves.first?.id ?? ""
            self.saved = nil
            inputHeights = [:]
        } else if let saved {
            saved.restore(into: &canvas)
            for pane in canvas.panes.leaves {
                canvas.paneScroll[pane.id] = pane.activeTab?.scroll ?? 0
            }
            self.saved = saved
            inputHeights = saved.inputHeights
        } else {
            canvas.setNavigationVisible(showNavigation)
            if navigationOnRight,
                let navigation = canvas.panes.leaves.first(where: { $0.content == .navigation }),
                let remaining = canvas.panes.removing(navigation.id)
            {
                canvas.panes = .split(.horizontal, 0.8, remaining, .leaf(navigation))
            }
            self.saved = nil
            inputHeights = [:]
        }
        self.canvas = canvas
    }
}
