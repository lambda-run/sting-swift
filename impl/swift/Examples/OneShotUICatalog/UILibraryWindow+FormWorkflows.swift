import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    var formWorkflowOwnerAvailable: Bool { compositeOwnerAvailable }
    func configureFormWorkflowInputs() {
        state.formWorkflows = UILibraryFormWorkflowsState()
        formWorkflowHost = UILibraryFormWorkflowHost(
            in: surface,
            hooks: .init(
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                read: { [weak self] in self?.state.formWorkflows ?? UILibraryFormWorkflowsState() },
                write: { [weak self] in self?.state.formWorkflows = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                focusCanvas: { [weak self] id in
                    guard let self, self.window?.makeFirstResponder(self.surface) == true else {
                        return false
                    }
                    self.state.focusedValue = id
                    return true
                },
                reveal: { [weak self] in self?.revealFormRect($0) },
                invalidate: { [weak self] in
                    guard let self, !self.closed, self.window?.isVisible == true,
                        self.window?.isMiniaturized == false
                    else { return }
                    self.invalidate()
                },
                announce: { [weak self] in self?.postAccessibilityAnnouncement($0) },
                navigate: { [weak self] in self?.moveFocus(backward: $0) },
                toast: { [weak self] in
                    self?.showFeedbackToast($0, at: ProcessInfo.processInfo.systemUptime)
                }))
    }
    func standaloneFormOverlayPanels(width: Double, height: Double) -> [Rect] {
        let viewport = formViewport(width: width, height: height)
        let combo = UILibrary.asyncComboBody(width: width, scroll: offset)
        let multiple = UILibrary.asyncMultipleBody(width: width, scroll: offset)
        var panels: [Rect] = []
        for owner in AsyncOwner.allCases {
            let model = state.asyncOptions.model(owner)
            guard model.mounted, model.panelOpacity > 0.001,
                let g = state.asyncOptions.popupGeometry(
                    owner: owner, combo: combo, multiple: multiple, viewport: viewport)
            else { continue }
            let scale = model.panelScale
            let cx = g.panel.x + g.panel.width / 2
            panels.append(
                Rect(
                    cx - g.panel.width * scale / 2, g.panel.y + model.panelY, g.panel.width * scale,
                    g.panel.height * scale
                ).clipped(to: viewport))
        }
        if let popup = emojiPopup, state.emojiPicker.isPresented, popup.opacity > 0.001 {
            panels.append(
                Rect(
                    popup.bounds.x + popup.bounds.width * (1 - popup.scale) / 2,
                    popup.bounds.y + popup.bounds.height * (1 - popup.scale) / 2 + popup.offsetY,
                    popup.bounds.width * popup.scale, popup.bounds.height * popup.scale
                ).clipped(to: viewport))
        }
        return panels
    }
    func measureFormWorkflows(width: Double, height: Double, at now: Double) {
        state.formWorkflows.measure(
            .init(
                fullWidth: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
                viewport: formViewport(width: width, height: height),
                at: now))
    }
    func prepareFormWorkflows(
        width: Double, height: Double, at now: Double, available: Bool? = nil
    ) {
        let placement = GalleryPlacementContext(
            bodies: UILibrary.formWorkflowBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height),
            at: now,
            available: available ?? formWorkflowOwnerAvailable,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        guard needsHostPreparation(.formWorkflow, for: placement) else { return }
        state.formWorkflows.prepare(placement)
    }
    func synchronizeFormWorkflowInputs(
        width: Double, height: Double, at now: Double, available: Bool? = nil
    ) {
        formWorkflowHost.synchronize(
            bodies: UILibrary.formWorkflowBodies(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height), at: now,
            available: available ?? formWorkflowOwnerAvailable,
            occluders: standaloneFormOverlayPanels(width: width, height: height)
                + dateHost.occlusion.panels
                + rowHost.occlusion.panels + collaborationHost.occlusion.panels
                + pagesHost.occlusion.panels
                + overlayHost.overlayPanels + mapRunOverlayPanels(width: width, height: height)
                + layoutHost.overlayPanels + mediaHost.overlayPanels + dataHost.overlayPanels
                + compositeHost.overlayPanels, resolveInk: playgroundInkResolver)
    }
    func suspendFormWorkflowInputs(at now: Double) {
        guard formWorkflowHost != nil else { return }
        let width = surface.bounds.width
        let height = surface.bounds.height
        prepareFormWorkflows(width: width, height: height, at: now, available: false)
        synchronizeFormWorkflowInputs(width: width, height: height, at: now, available: false)
    }
}

// Registered once; weak callbacks always read current window/model state.
// Host-specific implementations retain their distinct preparation semantics.
