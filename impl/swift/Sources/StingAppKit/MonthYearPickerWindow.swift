import AppKit
import OneShotUI
import StingRender

/// Anchored native shell for the shared month/year quick-picker model. AppKit
/// owns the child window and focus; the GPU draws the same reusable controls.
@MainActor package final class MonthYearPickerWindow: SurfaceWindowController {
    package private(set) var state: UIMonthYearPicker
    package let prefix: String
    private let chosen: (UIMonthYearPicker) -> Void
    package var dismissed: (() -> Void)?
    private weak var ownerView: NSView?
    private var anchor = NSRect.zero
    private var hovered: String?
    private var offset = 0.0
    private var finished = false
    private var clickMonitor: Any?
    private var observers: [NSObjectProtocol] = []
    private let panelHeight = 256.0
    private var contentHeight: Double { SurfaceChrome.headerHeight + panelHeight }
    package override var isDialog: Bool { true }

    package init(
        state: UIMonthYearPicker, prefix: String, chosen: @escaping (UIMonthYearPicker) -> Void
    )
        throws
    {
        self.state = state
        self.prefix = prefix
        self.chosen = chosen
        _ = self.state.open()
        try super.init(title: state.accessibleName, width: 276, height: 300)
        window?.isMovable = false
        window?.styleMask.remove(.resizable)
        window?.level = .popUpMenu
        window?.minSize = NSSize(width: 160, height: 160)
        surface.keyAction = { [weak self] event in self?.key(event) ?? false }
        surface.cancelAction = { [weak self] in
            guard let self, !self.finished else { return false }
            self.apply(self.state.key(.escape))
            return true
        }
        surface.hoverAction = { [weak self] hit in self?.hovered = hit?.value }
        surface.pixelScrollAction = { [weak self] delta in self?.scroll(delta) }
    }
    package required init?(coder: NSCoder) { fatalError() }

    package override func render(_ list: inout DisplayList, width: Double, height: Double) {
        offset = min(max(0, offset), max(0, contentHeight - height))
        let
            viewport = Rect(
                0, SurfaceChrome.headerHeight, width, max(0, height - SurfaceChrome.headerHeight)),
            first = list.hits.count
        list.commands.append(.clip(viewport))
        state.drawPanel(
            id: prefix, in: Rect(0, SurfaceChrome.headerHeight - offset, width, panelHeight),
            hovered: hovered, into: &list)
        list.commands.append(.unclip)
        list.hits =
            Array(list.hits.prefix(first))
            + list.hits.dropFirst(first).filter { viewport.contains($0.rect) }
    }
    package override func handle(_ hit: HitRegion) {
        guard !finished, window?.isVisible == true,
            let control = state.control(for: hit.value, prefix: prefix)
        else { return }
        apply(state.activate(control))
    }
    private func apply(_ result: UIMonthYearPicker.Result) {
        switch result {
        case .selected:
            let selected = state
            close()
            chosen(selected)
        case .closed: close()
        case .changed:
            revealFocus()
            invalidate()
        case .ignored:
            // An unavailable tile still receives native focus and announces
            // why it cannot be selected.
            revealFocus()
            invalidate()
        }
    }
    private func key(_ event: NSEvent) -> Bool {
        guard !finished, window?.isVisible == true,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        else { return false }
        let key: UIMonthYearPicker.Key
        switch event.keyCode {
        case 123: key = .left
        case 124: key = .right
        case 125: key = .down
        case 126: key = .up
        case 115: key = .home
        case 119: key = .end
        case 116: key = .pageUp
        case 121: key = .pageDown
        case 36, 76: key = .enter
        case 49: key = .space
        case 53: key = .escape
        case 48: key = event.modifierFlags.contains(.shift) ? .backtab : .tab
        default: return false
        }
        apply(state.key(key))
        return true
    }
    package override func scroll(_ delta: Double) {
        offset = min(max(0, offset + delta), max(0, contentHeight - surface.bounds.height))
        invalidate()
    }
    private func revealFocus() {
        let
            layout = state.panelLayout(
                in: Rect(0, SurfaceChrome.headerHeight, surface.bounds.width, panelHeight)),
            rect: Rect?
        switch state.focus {
        case .previous: rect = layout.previous
        case .title: rect = layout.title
        case .next: rect = layout.next
        case .tile(let value):
            // The final year page can contain fewer than twelve tiles.
            let first = state.view == .months ? 1 : state.pageEnd - (layout.tiles.count - 1)
            let index = value - first
            rect = layout.tiles.indices.contains(index) ? layout.tiles[index] : nil
        }
        guard let rect else { return }
        if rect.y - offset < SurfaceChrome.headerHeight {
            offset = max(0, rect.y - SurfaceChrome.headerHeight)
        }
        if rect.y + rect.height - offset > surface.bounds.height {
            offset = rect.y + rect.height - surface.bounds.height
        }
        offset = min(max(0, offset), max(0, contentHeight - surface.bounds.height))
    }

    package func show(above rect: NSRect, in view: NSView) {
        guard !finished, state.presentsPanel, let parent = view.window, let window else { return }
        anchor = rect
        ownerView = view
        inheritOwnerAppearance()
        fitToOwner()
        guard clickMonitor == nil else { return }
        parent.addChildWindow(window, ordered: .above)
        super.showWindow(nil)
        window.makeFirstResponder(surface)
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown])
        { [weak self] event in
            guard let self, !self.finished, event.window !== self.window else { return event }
            // The trigger is part of the disclosure. Let its owner toggle the
            // existing picker rather than dismissing and reopening on one click.
            if let view = self.ownerView, event.window === view.window {
                let point = view.convert(event.locationInWindow, from: nil)
                if self.anchor.contains(point) { return event }
            }
            self.close()
            return event
        }
        observe(NSWindow.willCloseNotification, object: parent) { $0.close() }
        observe(NSApplication.didResignActiveNotification, object: nil) { $0.close() }
        observe(NSWindow.didResizeNotification, object: parent) { $0.close() }
        observe(NSWindow.didMoveNotification, object: parent) { $0.fitToOwner() }
        observe(NSWindow.didChangeScreenNotification, object: parent) { $0.fitToOwner() }
        observe(DesktopAppearance.changed, object: nil) {
            $0.inheritOwnerAppearance()
            $0.fitToOwner()
        }
    }
    private func observe(
        _ name: Notification.Name, object: AnyObject?,
        perform: @escaping @MainActor @Sendable (MonthYearPickerWindow) -> Void
    ) {
        observers.append(
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) {
                [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.finished else { return }
                    perform(self)
                }
            })
    }
    private func inheritOwnerAppearance() {
        let appearance =
            (ownerView as? SurfaceCanvas)?.localAppearance ?? DesktopAppearance.shared.value
        surface.setAppearance(appearance)
        (window?.contentView as? GlassHost)?.setAppearance(appearance)
    }
    private func fitToOwner() {
        guard !finished, let view = ownerView, let parent = view.window, let window else { return }
        let anchor = parent.convertToScreen(view.convert(anchor, to: nil))
        let screen = parent.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? anchor
        let scale = (surface.localAppearance ?? DesktopAppearance.shared.value).textScale
        (window.contentView as? GlassHost)?.setLogicalContentSize(
            NSSize(
                width: min(276, max(1, (screen.width - 16) / scale)),
                height: min(contentHeight, max(1, (screen.height - 16) / scale))))
        let size = window.frame.size,
            x = max(screen.minX + 8, min(anchor.minX, screen.maxX - size.width - 8))
        let below = anchor.minY - size.height - 8
        let candidate = below >= screen.minY + 8 ? below : anchor.maxY + 8
        let y = max(screen.minY + 8, min(candidate, screen.maxY - size.height - 8))
        window.setFrameOrigin(NSPoint(x: x, y: y))
        revealFocus()
        invalidate()
    }
    private func finish() {
        guard !finished else { return }
        finished = true
        state.close()
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        if let window { window.parent?.removeChildWindow(window) }
        if let owner = ownerView, let parent = owner.window, parent.isVisible,
            !parent.isMiniaturized
        {
            parent.makeFirstResponder(owner)
        }
        dismissed?()
    }
    package override func close() {
        super.close()
        finish()
    }
    package override func windowWillClose(_ notification: Notification) {
        finish()
        super.windowWillClose(notification)
    }
}
