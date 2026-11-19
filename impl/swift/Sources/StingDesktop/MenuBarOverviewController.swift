import StingAppKit
import AppKit
import StingRender

/// A glance at current workspace activity. Reading and acting on notices belongs
/// to the separate in-app inbox, so opening this panel never changes read state.
@MainActor
final class MenuBarOverviewController: SurfaceWindowController {
    private let store: WorkspaceStore
    private let onOpenNotifications: () -> Void
    private let onOpenWorkspace: () -> Void

    init(
        store: WorkspaceStore, onOpenNotifications: @escaping () -> Void,
        onOpenWorkspace: @escaping () -> Void
    ) throws {
        self.store = store
        self.onOpenNotifications = onOpenNotifications
        self.onOpenWorkspace = onOpenWorkspace
        try super.init(title: "Sting overview", width: 620, height: 324)
        store.observe(self) { [weak self] in
            guard self?.window?.isVisible == true else { return }
            self?.invalidate()
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        WorkspaceOverviewLayout.draw(
            WorkspaceOverview(snapshot: store.snapshot), into: &list, width: width)
        let pending = store.inbox.notices.filter { store.isActionable($0) }.count
        let status =
            pending > 0
            ? "\(pending) awaiting approval"
            : store.unreadCount > 0 ? "\(store.unreadCount) unread notifications" : "All caught up"
        list.text(
            status, SurfaceChrome.contentInset, WorkspaceOverviewLayout.bottom + 15,
            max(0, width - 48), size: 11, ink: pending > 0 ? .warning : .muted)
        let buttonWidth = (width - 58) / 2
        button(
            &list, Rect(24, WorkspaceOverviewLayout.bottom + 48, buttonWidth, 36),
            "Open Sting", .noticeWorkspace, variant: .secondary)
        button(
            &list, Rect(34 + buttonWidth, WorkspaceOverviewLayout.bottom + 48, buttonWidth, 36),
            "Open notifications →", .notifications, variant: .ghost)
    }

    override func handle(_ hit: HitRegion) {
        switch hit.action {
        case .notifications:
            close()
            onOpenNotifications()
        case .noticeWorkspace:
            close()
            onOpenWorkspace()
        default: break
        }
    }
}
