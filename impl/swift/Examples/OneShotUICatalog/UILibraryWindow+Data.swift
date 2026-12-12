import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    var dataOwnerAvailable: Bool { pageOwnerAvailable }
    func configureDataInputs() {
        state.dataPorts = UILibraryDataPortsState(searchClock: {
            ProcessInfo.processInfo.systemUptime
        }, deferLargeGrid: true)
        dataHost = UILibraryDataHost(
            in: surface,
            hooks: .init(
                takeEffects: { [weak self] in self?.state.dataPorts.takeEffects() ?? [] },
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                read: { [weak self] in self?.state.dataPorts ?? UILibraryDataPortsState() },
                write: { [weak self] in self?.state.dataPorts = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                focusCanvas: { [weak self] id in
                    guard let self, self.dataHost.keyboardID(for: id) != nil,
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
    func measureDataPorts(width: Double, height: Double) {
        state.dataPorts.measure(
            .init(
                fullWidth: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
                viewport: formViewport(width: width, height: height)))
    }
    func prepareDataPorts(
        width: Double, height: Double, at now: Double, available: Bool? = nil
    ) {
        state.dataPorts.prepare(
            .init(
                bodies: UILibrary.dataPortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height),
                at: now,
                available: available ?? dataOwnerAvailable,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                feedbackPaused: state.focusedValue?.hasPrefix("data.toast.") == true
                    || state.hoveredValue?.hasPrefix("data.toast.") == true))
    }
    func synchronizeDataInputs(width: Double, height: Double, at now: Double) {
        let bodies = UILibrary.dataPortBodies(width: width, scroll: offset)
        let viewport = formViewport(width: width, height: height)
        // A focus reveal during native synchronization can move the viewport
        // after this frame's owner preparation.
        if bodies != state.dataPorts.preparedBodies || viewport != state.dataPorts.viewport
            || dataOwnerAvailable != state.dataPorts.available
        {
            prepareDataPorts(width: width, height: height, at: now)
        }
        dataHost.synchronize(
            bodies: bodies, viewport: viewport, at: now, available: dataOwnerAvailable,
            resolveInk: playgroundInkResolver)
    }
    func suspendDataInputs(at now: Double) {
        guard dataHost != nil else { return }
        let previous = galleryRenderTime
        galleryRenderTime = now
        defer { galleryRenderTime = previous }
        withGalleryLayout {
            let width = surface.bounds.width
            let height = surface.bounds.height
            prepareDataPorts(width: width, height: height, at: now, available: false)
            dataHost.synchronize(
                bodies: UILibrary.dataPortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height), at: now, available: false,
                resolveInk: playgroundInkResolver)
        }
    }
}

// Composite form, navigation and canvas specimens share genuine native callbacks.
