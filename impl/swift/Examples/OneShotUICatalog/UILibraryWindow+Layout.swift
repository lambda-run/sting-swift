import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    var layoutOwnerAvailable: Bool { pageOwnerAvailable }
    func configureLayoutInputs() {
        if let today = UICalendarScheduler.localDay(of: Date(), timeZone: .current) {
            state.layoutPorts = UILibraryLayoutPortsState(today: today)
        }
        layoutHost = UILibraryLayoutHost(
            in: surface,
            hooks: .init(
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                read: { [weak self] in self?.state.layoutPorts ?? UILibraryLayoutPortsState() },
                write: { [weak self] in self?.state.layoutPorts = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                focusCanvas: { [weak self] id in
                    guard let self, self.layoutHost.keyboardID(for: id) != nil,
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
                scrollParent: { [weak self] in self?.scrollRemainder($0) }))
    }
    func measureLayoutPorts(width: Double, height: Double) {
        state.layoutPorts.measure(
            .init(
                fullWidth: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
                viewport: formViewport(width: width, height: height)))
    }
    func prepareLayoutPorts(
        width: Double, height: Double, at now: Double, available: Bool? = nil
    ) {
        state.layoutPorts.prepare(
            .init(
                bodies: UILibrary.layoutPortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height),
                at: now,
                available: available ?? layoutOwnerAvailable,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                feedbackPaused: state.focusedValue?.hasPrefix("layout.toast.") == true
                    || state.hoveredValue?.hasPrefix("layout.toast.") == true))
    }
    func synchronizeLayoutInputs(width: Double, height: Double, at now: Double) {
        prepareLayoutPorts(width: width, height: height, at: now)
        layoutHost.synchronize(
            bodies: UILibrary.layoutPortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height), available: layoutOwnerAvailable,
            at: now,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            resolveInk: playgroundInkResolver)
    }
    func suspendLayoutInputs(at now: Double) {
        guard layoutHost != nil else { return }
        let previous = galleryRenderTime
        galleryRenderTime = now
        defer { galleryRenderTime = previous }
        withGalleryLayout {
            let width = surface.bounds.width
            let height = surface.bounds.height
            prepareLayoutPorts(width: width, height: height, at: now, available: false)
            layoutHost.synchronize(
                bodies: UILibrary.layoutPortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height), available: false, at: now,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                resolveInk: playgroundInkResolver)
        }
    }
}

// Data inspection uses genuine native callbacks and the existing wake owner.
