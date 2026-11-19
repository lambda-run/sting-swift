import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func configureShowcaseInputs() {
        state.showcasePorts = UILibraryShowcasePortsState()
        showcaseHost = UILibraryShowcaseHost(
            hooks: .init(
                clock: { [weak self] in
                    self?.galleryRenderTime ?? ProcessInfo.processInfo.systemUptime
                },
                read: { [weak self] in self?.state.showcasePorts ?? UILibraryShowcasePortsState() },
                write: { [weak self] in self?.state.showcasePorts = $0 },
                focusCanvas: { [weak self] id in
                    guard let self, self.window?.makeFirstResponder(self.surface) == true else {
                        return false
                    }
                    self.state.focusedValue = id
                    return true
                }, focusedID: { [weak self] in self?.state.focusedValue },
                invalidate: { [weak self] in
                    guard let self, !self.closed, self.window?.isVisible == true,
                        self.window?.isMiniaturized == false
                    else { return }
                    self.invalidate()
                }, announce: { [weak self] in self?.postAccessibilityAnnouncement($0) },
                toast: { [weak self] toast in
                    guard let self else { return }
                    self.showFeedbackToast(
                        toast.title + ". " + toast.description,
                        at: ProcessInfo.processInfo.systemUptime)
                    self.feedbackToastInk = toast.success ? .success : .danger
                }))
    }
    func measureShowcasePorts(width: Double, height: Double, at now: Double) {
        state.showcasePorts.measure(
            .init(
                fullWidth: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
                columnWidth: max(0, UILibrary.card(156, width: width).width - 40),
                viewport: formViewport(width: width, height: height),
                at: now))
    }
    func prepareShowcasePorts(
        width: Double, height: Double, at now: Double, available: Bool? = nil
    ) {
        state.showcasePorts.prepare(
            .init(
                bodies: UILibrary.showcasePortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height),
                at: now,
                available: available ?? compositeOwnerAvailable,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
    }
    func synchronizeShowcaseInputs(width: Double, height: Double, at now: Double) {
        showcaseHost.synchronize(
            bodies: UILibrary.showcasePortBodies(width: width, scroll: offset),
            fullAudio: state.mediaExampleVideo
                ? Rect(0, 0, 0, 0) : UILibrary.fullAudioBounds(width: width, scroll: offset),
            viewport: formViewport(width: width, height: height), at: now,
            available: compositeOwnerAvailable)
    }
    func suspendShowcaseInputs(at now: Double) {
        guard showcaseHost != nil else { return }
        let width = surface.bounds.width
        let height = surface.bounds.height
        prepareShowcasePorts(width: width, height: height, at: now, available: false)
        showcaseHost.synchronize(
            bodies: UILibrary.showcasePortBodies(width: width, scroll: offset),
            fullAudio: Rect(0, 0, 0, 0),
            viewport: formViewport(width: width, height: height), at: now, available: false)
    }
}
