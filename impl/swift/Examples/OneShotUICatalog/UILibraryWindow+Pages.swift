import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    var pageOwnerAvailable: Bool {
        collaborationOwnerAvailable && overlayHost?.isModal != true
    }
    func configurePageInputs() {
        let now = ProcessInfo.processInfo.systemUptime
        let parts = Calendar.current.dateComponents([.year, .month], from: Date())
        state.pagePorts.checkout.setValidationDate(
            year: parts.year ?? 2026, month: parts.month ?? 11, at: now)
        pagesHost = UILibraryPagesHost(
            in: surface,
            hooks: .init(
                takeEffects: { [weak self] in self?.state.pagePorts.takeEffects() ?? [] },
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                read: { [weak self] in self?.state.pagePorts ?? UILibraryPagePortsState() },
                write: { [weak self] in self?.state.pagePorts = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                focusCanvas: { [weak self] id in
                    guard let self, let window = self.window,
                        window.makeFirstResponder(self.surface),
                        window.firstResponder === self.surface
                    else { return }
                    self.state.focusedValue = id
                },
                reveal: { [weak self] in self?.revealFormRect($0) },
                invalidate: { [weak self] in self?.invalidate() },
                announce: { [weak self] in self?.postAccessibilityAnnouncement($0) },
                navigate: { [weak self] in self?.moveFocus(backward: $0) }))
    }
    func synchronizePageInputs(width: Double, height: Double, at now: Double) {
        preparePagePorts(width: width, height: height, at: now)
        pagesHost.synchronize(
            bodies: UILibrary.pagePortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height), at: now,
            available: pageOwnerAvailable,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            resolveInk: playgroundInkResolver)
    }
    func measurePagePorts(width: Double, height: Double) {
        let count = UILibrary.columns(width: width)
        let usable = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2)
        let column = max(0, (usable - Double(count - 1) * UILibrary.cardGap) / Double(count) - 40)
        state.pagePorts.measure(
            .init(
                fullWidth: max(0, usable - 40),
                columnWidth: column,
                viewport: formViewport(width: width, height: height),
                coarse: false))
    }
    func preparePagePorts(
        width: Double, height: Double, at now: Double, available: Bool? = nil
    ) {
        let placement = GalleryPlacementContext(
            bodies: UILibrary.pagePortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height),
            at: now,
            available: available ?? pageOwnerAvailable,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            coarse: false)
        guard needsHostPreparation(.pages, for: placement) else { return }
        state.pagePorts.prepare(placement)
    }
    func suspendPagePorts(at now: Double) {
        let previous = galleryRenderTime
        galleryRenderTime = now
        defer { galleryRenderTime = previous }
        withGalleryLayout {
            let width = surface.bounds.width
            let height = surface.bounds.height
            preparePagePorts(width: width, height: height, at: now, available: false)
            pagesHost?.synchronize(
                bodies: UILibrary.pagePortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height), at: now, available: false,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                resolveInk: playgroundInkResolver)
        }
    }
}

// The host receives genuine window events only. Logical replay shares the
// catalog wake task; no additional animation pump or desktop test is installed.
