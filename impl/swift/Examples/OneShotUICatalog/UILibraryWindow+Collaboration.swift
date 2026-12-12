import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    var collaborationOwnerAvailable: Bool {
        !closed && window?.isVisible == true && window?.isMiniaturized == false
            && window?.occlusionState.contains(.visible) == true && !NSApp.isHidden
            && !state.drawerOpen
            && !drawerPresented && rowHost?.isModal != true && mediaHost?.isModal != true
            && monthYearPicker == nil
            && calendarPicker == nil && choices == nil && activeDialog?.window?.isVisible != true
    }
    func configureCollaborationInputs() {
        let now = ProcessInfo.processInfo.systemUptime
        state.collaborationPorts.inbox.configureWallTime(
            Date().timeIntervalSince1970 * 1000, at: now)
        collaborationHost = UILibraryCollaborationHost(
            in: surface,
            hooks: .init(
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                wallTime: { Date().timeIntervalSince1970 * 1000 },
                read: { [weak self] in
                    self?.state.collaborationPorts ?? UILibraryCollaborationPortsState()
                },
                write: { [weak self] in self?.state.collaborationPorts = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                focusCanvas: { [weak self] id in
                    guard let self else { return }
                    self.window?.makeFirstResponder(self.surface)
                    self.state.focusedValue = id
                },
                reveal: { [weak self] in self?.revealFormRect($0) },
                invalidate: { [weak self] in self?.invalidate() },
                announce: { [weak self] in self?.postAccessibilityAnnouncement($0) },
                navigate: { [weak self] in self?.moveFocus(backward: $0) },
                coarse: { false }))
    }
    func measureCollaborationPorts(width: Double, height: Double, at now: Double) {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        state.collaborationPorts.advancePresentation(at: now, reducedMotion: reduced)
        let count = UILibrary.columns(width: width)
        let usable = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2)
        let column = max(0, (usable - Double(count - 1) * UILibrary.cardGap) / Double(count) - 40)
        state.collaborationPorts.measure(
            .init(
                fullWidth: max(0, usable - 40),
                columnWidth: column,
                viewport: formViewport(width: width, height: height),
                coarse: false))
    }
    func prepareCollaborationInputs(width: Double, height: Double, at now: Double) {
        let placement = GalleryPlacementContext(
            bodies: UILibrary.collaborationBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height),
            at: now,
            available: collaborationOwnerAvailable,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            coarse: false)
        guard needsHostPreparation(.collaboration, for: placement) else { return }
        state.collaborationPorts.prepare(placement)
    }
    func synchronizeCollaborationInputs(width: Double, height: Double, at now: Double) {
        // Native date/form reveal may have changed the outer offset since the
        // earlier logical advance; use the final placement and same frame time.
        prepareCollaborationInputs(width: width, height: height, at: now)
        collaborationHost.synchronize(
            bodies: UILibrary.collaborationBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height), at: now,
            available: collaborationOwnerAvailable,
            resolveInk: playgroundInkResolver)
    }
    func suspendCollaborationInputs(at now: Double) {
        guard collaborationHost != nil else { return }
        let previous = galleryRenderTime
        galleryRenderTime = now
        defer { galleryRenderTime = previous }
        withGalleryLayout {
            let width = surface.bounds.width
            let height = surface.bounds.height
            let viewport = formViewport(width: width, height: height)
            let bodies = UILibrary.collaborationBodies(width: width, scroll: offset)
            state.collaborationPorts.prepare(
                .init(
                    bodies: bodies,
                    viewport: viewport,
                    at: now,
                    available: false,
                    reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                    coarse: false))
            collaborationHost.synchronize(
                bodies: bodies, viewport: viewport, at: now, available: false,
                resolveInk: playgroundInkResolver)
        }
        collaborationHost.dismiss()
    }
}

// Overlay controls keep native responder effects at the window boundary. Logical
// providers share the existing wake task; no desktop-driving work runs in tests.
