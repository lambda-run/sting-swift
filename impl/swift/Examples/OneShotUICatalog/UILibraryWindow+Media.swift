import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    var mediaOwnerAvailable: Bool {
        // Keep this independent of collaboration/page availability: those
        // owners yield to Media's own modal and must not disable its owner.
        !closed && window?.isVisible == true && window?.isMiniaturized == false
            && window?.occlusionState.contains(.visible) == true && !NSApp.isHidden
            && !state.drawerOpen
            && !drawerPresented && rowHost?.isModal != true && overlayHost?.isModal != true
            && monthYearPicker == nil
            && calendarPicker == nil && choices == nil && activeDialog?.window?.isVisible != true
    }
    func configureMediaInputs() {
        mediaHost = UILibraryMediaHost(
            in: surface,
            hooks: .init(
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                read: { [weak self] in self?.state.mediaPorts ?? UILibraryMediaPortsState() },
                write: { [weak self] in self?.state.mediaPorts = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                focusCanvas: { [weak self] id in
                    guard let self, self.mediaHost.keyboardID(for: id) != nil,
                        let window = self.window,
                        window.makeFirstResponder(self.surface),
                        window.firstResponder === self.surface
                    else { return false }
                    self.state.focusedValue = id
                    return true
                },
                reveal: { [weak self] in self?.revealFormRect($0) },
                invalidate: { [weak self] in self?.invalidate() },
                announce: { [weak self] in self?.postAccessibilityAnnouncement($0) },
                navigate: { [weak self] in self?.moveFocus(backward: $0) },
                ownerWindow: { [weak self] in self?.window }))
    }
    func measureMediaPorts(width: Double, height: Double) {
        let columns = UILibrary.columns(width: width)
        let usable = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2)
        let column = max(
            0, (usable - Double(columns - 1) * UILibrary.cardGap) / Double(columns) - 40)
        state.mediaPorts.measure(
            .init(
                fullWidth: max(0, usable - 40),
                columnWidth: column,
                viewport: formViewport(width: width, height: height),
                coarse: false))
    }
    func prepareMediaPorts(
        width: Double, height: Double, at now: Double, available: Bool? = nil
    ) {
        let placement = GalleryPlacementContext(
            bodies: UILibrary.mediaPortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height),
            overlayViewport: Rect(0, 0, width, height),
            at: now,
            available: available ?? mediaOwnerAvailable,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            coarse: false,
            feedbackPaused: state.focusedValue?.hasPrefix("media.toast.") == true
                || state.hoveredValue?.hasPrefix("media.toast.") == true)
        guard needsHostPreparation(.media, for: placement) else { return }
        state.mediaPorts.prepare(placement)
    }
    func synchronizeMediaInputs(width: Double, height: Double, at now: Double) {
        prepareMediaPorts(width: width, height: height, at: now)
        mediaHost.synchronize(
            bodies: UILibrary.mediaPortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height),
            overlayViewport: Rect(0, 0, width, height),
            available: mediaOwnerAvailable, at: now,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if mediaOwnerAvailable, mediaHost.isModal, mediaHost.navigationAnchor == nil,
            mediaHost.keyboardID(for: state.focusedValue ?? "") == nil
        {
            _ = mediaHost.focus(state.mediaPorts.masonry.lightboxID(for: .close))
        }
    }
    func suspendMediaInputs(at now: Double) {
        guard mediaHost != nil else { return }
        let previous = galleryRenderTime
        galleryRenderTime = now
        defer { galleryRenderTime = previous }
        withGalleryLayout {
            let width = surface.bounds.width
            let height = surface.bounds.height
            prepareMediaPorts(width: width, height: height, at: now, available: false)
            mediaHost.synchronize(
                bodies: UILibrary.mediaPortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height),
                overlayViewport: Rect(0, 0, width, height),
                available: false, at: now,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
    }
}

// Native adapters for the shared, headless-testable form owners. These methods
// run only inside the interactive catalog; tests use the owners/draw commands.
