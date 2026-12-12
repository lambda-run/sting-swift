import AppKit
import OneShotUI
import OneShotUICatalogSupport
import StingAppKit
import StingRender

@MainActor
final class UILibraryNetworkStressWindow: SurfaceWindowController {
    private weak var catalog: UILibraryWindow?
    private var dragOrigin: CGPoint?
    private var dragPosition: CGPoint?

    init(catalog: UILibraryWindow) throws {
        self.catalog = catalog
        try super.init(title: "Network stress test", width: 730, height: 475)
        window?.minSize = NSSize(width: 420, height: 290)
        surface.setAppearance(catalog.playgroundAppearance)
        surface.coalescesInteractiveDraws = true
        surface.showsFocusOutlines = false
        surface.pointerAction = { [weak self] point in
            guard let self, body.contains(point.x, point.y) else { return false }
            self.catalog?.state.networkStress?.beginNodeDrag(x: point.x, y: point.y, in: body,
                group: NSEvent.modifierFlags.contains(.shift))
            dragOrigin = point
            dragPosition = point
            refresh()
            return true
        }
        surface.pointerDragged = { [weak self] point in self?.drag(to: point) }
        surface.pointerEnded = { [weak self] point in
            guard let self else { return }
            drag(to: point)
            if let origin = dragOrigin, origin == dragPosition, let catalog = self.catalog {
                catalog.state.networkStress?.inspect(x: point.x, y: point.y, in: body)
            }
            self.catalog?.state.networkStress?.endNodeDrag()
            dragOrigin = nil
            dragPosition = nil
            refresh()
        }
        surface.magnifyAction = { [weak self] amount, point in self?.zoom(1 + amount, at: point) ?? false }
        surface.wheelEventAction = { [weak self] event, point in
            guard let self, body.contains(point.x, point.y) else { return false }
            let factor = event.hasPreciseScrollingDeltas ? 1.0 : 16
            if !event.modifierFlags.intersection([.command, .control]).isEmpty {
                return zoom(exp(Double(event.scrollingDeltaY) * factor * 0.012), at: point)
            }
            self.catalog?.state.networkStress?.pan(dx: Double(event.scrollingDeltaX) * factor,
                dy: Double(event.scrollingDeltaY) * factor, in: body)
            refresh()
            return true
        }
        surface.keyAction = { [weak self] event in
            guard let self, event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
            let center = CGPoint(x: body.x + body.width / 2, y: body.y + body.height / 2)
            switch event.keyCode {
            case 24: return zoom(1.4, at: center)
            case 27: return zoom(1 / 1.4, at: center)
            case 123: self.catalog?.state.networkStress?.pan(dx: 44, dy: 0, in: body)
            case 124: self.catalog?.state.networkStress?.pan(dx: -44, dy: 0, in: body)
            case 125: self.catalog?.state.networkStress?.pan(dx: 0, dy: -44, in: body)
            case 126: self.catalog?.state.networkStress?.pan(dx: 0, dy: 44, in: body)
            default: return false
            }
            refresh()
            return true
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    var drivesPhysics: Bool {
        window?.isVisible == true && window?.isMiniaturized == false
    }

    private var body: Rect { body(width: surface.bounds.width, height: surface.bounds.height) }

    private func body(width: Double, height: Double) -> Rect {
        Rect(16, 82, max(0, width - 32), max(0, height - 122))
    }

    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        guard let catalog, catalog.state.networkStress != nil else { return }
        let body = body(width: width, height: height)
        let inline = UILibrary.graphBody(72, width: catalog.surface.bounds.width, scroll: catalog.offset)
        let secondary = catalog.window?.isVisible == true && catalog.window?.isMiniaturized == false
            && inline.y + inline.height > UILibrary.contentTop && inline.y < catalog.surface.bounds.height ? inline : nil
        if drivesPhysics, catalog.advanceNetworkPhysics(in: body, secondary: secondary,
            at: ProcessInfo.processInfo.systemUptime,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        {
            animateContinuously()
        }
        UILibrary.drawNetworkControls(catalog.state, in: Rect(16, 45, width - 32, 30), poppedOut: true, into: &list)
        catalog.state.networkStress?.draw(id: "graphs.network", in: body, into: &list)
        list.text("Drag a group or node. Shift-drag a node to move its group. Drag empty space to pan.",
            16, height - 30, width - 32, size: 11, ink: .muted)
    }

    override func handle(_ hit: HitRegion) {
        guard let catalog, hit.value.hasPrefix("graphs.network.") else { return }
        catalog.handleGraph(hit.value, fromPopout: true)
        refresh()
    }

    private func drag(to point: CGPoint) {
        guard let origin = dragOrigin, let last = dragPosition, let catalog,
            last != origin || hypot(point.x - origin.x, point.y - origin.y) > 3
        else { return }
        if catalog.state.networkStress?.isDraggingNode == true {
            catalog.state.networkStress?.dragNode(x: point.x, y: point.y, in: body)
        } else {
            catalog.state.networkStress?.pan(dx: point.x - last.x, dy: point.y - last.y, in: body)
        }
        dragPosition = point
        refresh()
    }

    private func zoom(_ factor: Double, at point: CGPoint) -> Bool {
        guard let catalog, body.contains(point.x, point.y) else { return false }
        catalog.state.networkStress?.zoom(by: factor, x: point.x, y: point.y, in: body)
        refresh()
        return true
    }

    private func refresh() {
        surface.needsDisplay = true
        catalog?.surface.needsDisplay = true
    }
}

extension UILibraryWindow {
    func openNetworkStressWindow() {
        if let networkStressWindow {
            networkStressWindow.window?.makeKeyAndOrderFront(nil)
            return
        }
        guard let panel = try? UILibraryNetworkStressWindow(catalog: self) else { return }
        networkStressWindow = panel
        panel.didClose = { [weak self] in
            self?.state.networkStress?.endNodeDrag()
            self?.networkStressWindow = nil
            self?.surface.needsDisplay = true
        }
        panel.showWindow(nil)
        panel.window?.makeFirstResponder(panel.surface)
    }
}
