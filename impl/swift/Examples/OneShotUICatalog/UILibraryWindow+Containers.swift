import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func configureContainerInputs() {
        state.containerPorts = UILibraryContainerPortsState()
        state.containerPorts.settings.synchronizeTheme(
            playgroundAppearance.theme.isLight ? "light" : "dark")
        containerHost = UILibraryContainerHost(
            in: surface,
            hooks: .init(
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                read: { [weak self] in self?.state.containerPorts ?? UILibraryContainerPortsState()
                },
                write: { [weak self] in self?.state.containerPorts = $0 },
                modify: { [weak self] update in
                    guard let self else { return }
                    update(&self.state.containerPorts)
                },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                navigate: { [weak self] in self?.moveFocus(backward: $0) },
                focusCanvas: { [weak self] id in
                    guard let self, self.window?.makeFirstResponder(self.surface) == true else {
                        return false
                    }
                    self.state.focusedValue = id
                    return true
                },
                clearFocus: { [weak self] id in
                    guard let self, self.state.focusedValue == id else { return }
                    self.state.focusedValue = nil
                },
                reveal: { [weak self] in self?.revealFormRect($0) },
                invalidate: { [weak self] in self?.invalidate() },
                announce: { [weak self] in self?.postAccessibilityAnnouncement($0) },
                toast: { [weak self] text in
                    self?.showFeedbackToast(text, at: ProcessInfo.processInfo.systemUptime)
                },
                theme: { [weak self] mode in
                    guard let self else { return }
                    let dark =
                        mode == "dark"
                        || mode == "system"
                            && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
                                == .darkAqua
                    self.setPlaygroundTheme(dark ? .sting : .light, settingsMode: mode)
                },
                scroll: { [weak self] y, _ in self?.scrollRemainder(y) },
                jump: { [weak self] index in self?.navigateToCard(index) }))
    }
    func measureContainerPorts(width: Double, height: Double, at now: Double) {
        state.containerPorts.measure(
            .init(
                fullWidth: UILibrary.componentFullBodyWidth(width: width),
                columnWidth: UILibrary.columnBodyWidth(width: width),
                viewport: formViewport(width: width, height: height),
                at: now))
    }
    func prepareContainerPorts(
        width: Double, height: Double, at now: Double, available: Bool? = nil
    ) {
        let placement = GalleryPlacementContext(
            bodies: UILibrary.containerPortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height),
            overlayViewport: Rect(0, 0, width, height),
            at: now,
            available: available ?? formWorkflowOwnerAvailable,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        guard needsHostPreparation(.container, for: placement) else { return }
        state.containerPorts.prepare(placement)
    }
    func synchronizeContainerInputs(width: Double, height: Double, at now: Double) {
        prepareContainerPorts(width: width, height: height, at: now)
        prepareFormWorkflows(width: width, height: height, at: now)
        containerHost.synchronize(
            bodies: UILibrary.containerPortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height), at: now,
            available: formWorkflowOwnerAvailable,
            resolveInk: playgroundInkResolver)
    }
    func suspendContainerInputs(at now: Double) {
        guard containerHost != nil else { return }
        let width = surface.bounds.width
        let height = surface.bounds.height
        prepareContainerPorts(width: width, height: height, at: now, available: false)
        containerHost.synchronize(
            bodies: UILibrary.containerPortBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height), at: now, available: false,
            resolveInk: playgroundInkResolver)
    }
}
