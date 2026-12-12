import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    var compositeOwnerAvailable: Bool { pageOwnerAvailable }
    func configureCompositeInputs() {
        state.compositePorts = UILibraryCompositePortsState()
        compositeHost = UILibraryCompositeHost(
            in: surface,
            hooks: .init(
                takeEffects: { [weak self] in self?.state.compositePorts.takeEffects() ?? [] },
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                read: { [weak self] in self?.state.compositePorts ?? UILibraryCompositePortsState()
                },
                write: { [weak self] in self?.state.compositePorts = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                focusCanvas: { [weak self] id in
                    guard let self, self.compositeHost.keyboardID(for: id) != nil,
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
                link: { [weak self] effect in
                    guard let self else { return }
                    if case .route(let href) = effect {
                        self.applyNavigationLink(.navigate(href, newContext: false, modifiers: []))
                    } else {
                        self.applyNavigationLink(effect)
                    }
                }))
        (window as? PointerScrollWindow)?.nativeScrollRoute = { [weak self] hit, event in
            self?.compositeHost?.nativeScrollReceiver(hit, event: event)
        }
    }
    func measureCompositePorts(width: Double, height: Double) {
        state.compositePorts.measure(
            .init(
                fullWidth: UILibrary.componentFullBodyWidth(width: width),
                columnWidth: UILibrary.columnBodyWidth(width: width),
                viewport: formViewport(width: width, height: height)))
    }
    func prepareCompositePorts(
        width: Double, height: Double, at now: Double, available: Bool? = nil
    ) {
        let placement = GalleryPlacementContext(
            bodies: UILibrary.compositePortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height),
            at: now,
            available: available ?? compositeOwnerAvailable,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        guard needsHostPreparation(.composite, for: placement) else { return }
        state.compositePorts.prepare(placement)
    }
    func synchronizeCompositeInputs(width: Double, height: Double, at now: Double) {
        prepareCompositePorts(width: width, height: height, at: now)
        compositeHost.synchronize(
            bodies: UILibrary.compositePortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height), at: now,
            available: compositeOwnerAvailable,
            dark: !playgroundAppearance.theme.isLight, resolveInk: playgroundInkResolver)
    }
    func suspendCompositeInputs(at now: Double) {
        guard compositeHost != nil else { return }
        let previous = galleryRenderTime
        galleryRenderTime = now
        defer { galleryRenderTime = previous }
        withGalleryLayout {
            let width = surface.bounds.width
            let height = surface.bounds.height
            prepareCompositePorts(width: width, height: height, at: now, available: false)
            compositeHost.synchronize(
                bodies: UILibrary.compositePortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height), at: now, available: false,
                dark: !playgroundAppearance.theme.isLight, resolveInk: playgroundInkResolver)
        }
    }
}
