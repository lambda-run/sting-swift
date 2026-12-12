import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    var mapRunOwnerAvailable: Bool { pageOwnerAvailable }
    func configureMapRunInputs() {
        mapRunHost = UILibraryMapRunHost(
            hooks: .init(
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                read: { [weak self] in self?.state.mapRunPorts ?? UILibraryMapRunPortsState() },
                write: { [weak self] in self?.state.mapRunPorts = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                focusCanvas: { [weak self] id in
                    guard let self, self.mapRunHost.keyboardID(for: id) != nil,
                        let window = self.window,
                        window.makeFirstResponder(self.surface),
                        window.firstResponder === self.surface
                    else { return false }
                    self.state.focusedValue = id
                    return true
                },
                reveal: { [weak self] in self?.revealFormRect($0) },
                invalidate: { [weak self] in self?.invalidate() },
                announce: { [weak self] in self?.postAccessibilityAnnouncement($0) }))
    }
    func measureMapRunPorts(width: Double, height: Double) {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
        state.mapRunPorts.measure(
            .init(
                fullWidth: full,
                viewport: formViewport(width: width, height: height),
                coarse: false))
    }
    func prepareMapRunPorts(
        width: Double, height: Double, at now: Double, available: Bool? = nil
    ) {
        let placement = GalleryPlacementContext(
            bodies: UILibrary.mapRunPortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height),
            at: now,
            available: available ?? mapRunOwnerAvailable,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            coarse: false)
        guard needsHostPreparation(.mapRun, for: placement) else { return }
        state.mapRunPorts.prepare(placement)
    }
    func synchronizeMapRunInputs(width: Double, height: Double, at now: Double) {
        prepareMapRunPorts(width: width, height: height, at: now)
        mapRunHost.synchronize(
            bodies: UILibrary.mapRunPortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height), available: mapRunOwnerAvailable,
            at: now)
    }
    func suspendMapRunInputs(at now: Double) {
        guard mapRunHost != nil else { return }
        let previous = galleryRenderTime
        galleryRenderTime = now
        defer { galleryRenderTime = previous }
        withGalleryLayout {
            let width = surface.bounds.width
            let height = surface.bounds.height
            prepareMapRunPorts(width: width, height: height, at: now, available: false)
            mapRunHost.synchronize(
                bodies: UILibrary.mapRunPortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height), available: false, at: now)
        }
    }
    func mapRunOverlayPanels(width: Double, height: Double) -> [Rect] {
        guard mapRunOwnerAvailable else { return [] }
        let viewport = formViewport(width: width, height: height)
        var overlay = DisplayList(width: width, height: height)
        state.mapRunPorts.drawOverlays(viewport: viewport, into: &overlay)
        return overlay.commands.compactMap { command in
            if case .rounded(let rect, _, let ink) = command, ink.role == .panel, ink.a > 0.001 {
                return rect.clipped(to: viewport)
            }
            return nil
        }
    }
}

// Layout examples use the existing event boundary and shared wake owner.
