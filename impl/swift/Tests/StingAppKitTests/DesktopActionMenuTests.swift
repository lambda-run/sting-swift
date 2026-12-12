import AppKit
import OneShotUI
import StingAppKit
import Testing

struct DesktopActionMenuTests {
    @Test @MainActor func detachedSurfaceCannotPresentOrDispatchActions() {
        let menu = DesktopActionMenu()
        menu.show("Folder actions", items: [.init("move", "Move Up One Level")],
                  at: .zero, in: NSView()) { _ in
            Issue.record("A detached surface dispatched a menu action")
        }
        #expect(!menu.isPresenting)
    }
}
