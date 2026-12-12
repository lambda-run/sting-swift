import StingAppKit
import AppKit
@testable import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func scopeGalleryCallbacks() {
        scopeGalleryCommands()
        scopeGalleryMouseDown()
        scopeGalleryScroll()
        scopeGalleryPointerSequence()
        scopeGalleryHover()
    }

    private func scopeGalleryCommands() {
        let cancel = surface.cancelAction
        surface.cancelAction = { [weak self] in
            guard let self else { return false }
            return self.withGalleryLayout { cancel?() ?? false }
        }
        let magnify = surface.magnifyAction
        surface.magnifyAction = { [weak self] amount, point in
            guard let self else { return false }
            return self.withGalleryLayout {
                let phase = NSApp.currentEvent?.phase ?? []
                if self.mediaHost.magnify(
                    amount, at: point, ended: phase.contains(.ended) || phase.contains(.cancelled))
                {
                    return true
                }
                if self.containerHost.isModal || self.mediaHost.isModal || self.overlayHost.isModal
                {
                    return true
                }
                return magnify?(amount, point) ?? false
            }
        }
        let context = surface.contextMenuAction
        surface.contextMenuAction = { [weak self] point in
            guard let self else { return false }
            return self.withGalleryLayout {
                if self.containerHost.isModal || self.mediaHost.isModal || self.overlayHost.isModal
                    || self.rowHost.isModal
                {
                    return true
                }
                return self.compositeHost.contextMenu(at: point)
                    || self.dataHost.contextMenu(at: point)
                    || self.rowHost.contextMenu(at: point) || self.showNavigationLinkMenu(at: point)
                    || (context?(point) ?? false)
            }
        }
    }

    private func scopeGalleryMouseDown() {
        let mouse = surface.mouseAction
        surface.mouseAction = { [weak self] event, hit in
            guard let self else { return false }
            return self.withGalleryLayout {
                let point = self.surface.convert(event.locationInWindow, from: nil)
                if self.formWorkflowOwnerAvailable,
                    self.formWorkflowHost.mouseDown(event, hit: hit, at: point)
                {
                    return true
                }
                if !self.mediaHost.isModal, !self.overlayHost.isModal, !self.rowHost.isModal,
                    !self.state.drawerOpen,
                    !self.drawerPresented, self.showcaseHost.mouseDown(event, hit: hit, at: point)
                {
                    return true
                }
                if !self.mediaHost.isModal, !self.overlayHost.isModal, !self.rowHost.isModal,
                    !self.state.drawerOpen,
                    !self.drawerPresented, self.containerHost.mouseDown(event, hit: hit, at: point)
                {
                    return true
                }
                if self.mediaHost.mouseDown(event, hit: hit, at: point) { return true }
                if self.mediaHost.isModal { return false }  // chrome follows ordinary activation
                if !self.overlayHost.isModal, self.dataHost.mouseDown(event, hit: hit, at: point) {
                    return true
                }
                if !self.overlayHost.isModal, !self.rowHost.isModal, !self.state.drawerOpen,
                    !self.drawerPresented,
                    self.compositeHost.mouseDown(event, hit: hit, at: point)
                {
                    return true
                }
                if self.overlayHost.isModal {
                    if let hit { _ = self.overlayHost.activate(hit) }
                    return true
                }
                if self.rowHost.isModal {
                    if let hit {
                        _ = self.rowHost.activate(hit, shift: event.modifierFlags.contains(.shift))
                    }
                    return true
                }
                if !self.state.drawerOpen, !self.drawerPresented,
                    self.layoutHost.mouseDown(event, hit: hit, at: point)
                {
                    return true
                }
                if !self.state.drawerOpen, !self.drawerPresented,
                    self.mapRunHost.mouseDown(event, hit: hit, at: point)
                {
                    return true
                }
                if self.diagramHost.mouseDown(event, hit: hit, at: point) { return true }
                return mouse?(event, hit) ?? false
            }
        }
    }

    private func scopeGalleryScroll() {
        let horizontal = surface.horizontalScrollAction
        surface.wheelEventScope = { [weak self] body in
            guard let self else { return }
            // A resize may arrive before the first render at the new viewport size.
            self.withGalleryLayout(measure: self.inputViewport != self.surface.bounds.size, body)
        }
        surface.horizontalScrollAction = { [weak self] delta, point in
            guard let self else { return false }
            return self.withGalleryLayout {
                if self.containerHost.isModal || self.mediaHost.blocksScroll
                    || self.overlayHost.isModal
                {
                    return true
                }
                return self.scrollNavigationPorts(delta, at: point)
                    || (horizontal?(delta, point) ?? false)
            }
        }
        let wheel = surface.wheelEventAction
        surface.wheelEventAction = { [weak self] event, point in
            guard let self else { return false }
            return self.withGalleryLayout {
                self.visitGalleryWheel(event, at: point, fallback: wheel)
            }
        }
        let pixels = surface.pixelScrollAction
        surface.pixelScrollAction = { [weak self] delta in
            guard let self else { return }
            self.withGalleryLayout {
                if !self.containerHost.isModal, !self.mediaHost.blocksScroll,
                    !self.overlayHost.isModal
                {
                    pixels?(delta)
                }
            }
        }
    }

    private var pageCanScroll: Bool { !rowHost.isModal && !state.drawerOpen && !drawerPresented }
    private var foregroundCanScroll: Bool { !overlayHost.isModal && pageCanScroll }

    private func visitGalleryWheel(
        _ event: NSEvent, at point: CGPoint, fallback: ((NSEvent, CGPoint) -> Bool)?
    ) -> Bool {
        let chainVertical: (Double, Double) -> Void = { vertical, _ in
            self.scrollRemainder(vertical)
        }
        if containerHost.isModal {
            return containerHost.scroll(event, at: point, chainRemainder: { _, _ in })
        }
        if formWorkflowOwnerAvailable,
            formWorkflowHost.scroll(
                event, at: point, chainRemainder: scrollRemainder)
        {
            return true
        }
        if mediaHost.scroll(
            event, at: point, chainRemainder: chainVertical)
        {
            return true
        }
        if mediaHost.blocksScroll { return true }
        if !overlayHost.isModal,
            dataHost.scroll(
                event, at: point, chainRemainder: chainVertical)
        {
            return true
        }
        if foregroundCanScroll,
            compositeHost.scroll(
                event, at: point, chainRemainder: chainVertical)
        {
            return true
        }
        if foregroundCanScroll,
            containerHost.scroll(
                event, at: point, chainRemainder: chainVertical)
        {
            return true
        }
        if foregroundCanScroll,
            scrollCodeTabs(event, at: point)
        {
            return true
        }
        if overlayHost.scroll(event, at: point) { return true }
        if rowHost.scroll(
            event, at: point, chainRemainder: scrollRemainder)
        {
            return true
        }
        if pageCanScroll,
            layoutHost.scroll(
                event, at: point, chainRemainder: chainVertical)
        {
            return true
        }
        if pageCanScroll,
            mapRunHost.scroll(
                event, at: point, chainRemainder: chainVertical)
        {
            return true
        }
        if diagramHost.scroll(event, at: point) { return true }
        if dateHost.scroll(
            event, at: point, chainRemainder: scrollRemainder)
        {
            return true
        }
        if pageCanScroll,
            collaborationHost.scroll(
                event, at: point, chainRemainder: scrollRemainder)
        {
            return true
        }
        if pageCanScroll,
            pagesHost.scroll(event, at: point)
        {
            return true
        }
        if scrollFormPorts(event, at: point) { return true }
        if scrollCookie(event, at: point) { return true }
        if scrollTimelineViews(event, at: point) { return true }
        if scrollTagsJournal(event, at: point) { return true }
        return fallback?(event, point) ?? false
    }

    private func scrollTagsJournal(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard !state.drawerOpen, !drawerPresented,
            state.tagsOverTime.view == .journal,
            point.y >= UILibrary.contentTop - 8,
            state.tagsOverTime.geometry(in: tagsBody()).journal.contains(
                point.x, point.y),
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
        else { return false }
        let oldOffset = state.tagsOverTime.journalScroll
        let delta = -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20)
        state.tagsOverTime.scrollJournal(by: delta)
        let consumed = state.tagsOverTime.journalScroll - oldOffset
        guard consumed != 0 else { return false }
        scrollRemainder(delta - consumed)
        invalidate()
        return true
    }

    private func scopeGalleryPointerSequence() {
        let pointer = surface.pointerAction
        surface.pointerAction = { [weak self] point in
            guard let self else { return false }
            return self.withGalleryLayout {
                if self.mediaHost.isModal { return false }
                if self.containerHost.isModal || self.overlayHost.isModal || self.rowHost.isModal {
                    return true
                }
                return pointer?(point) ?? false
            }
        }
        let dragged = surface.pointerDragged
        surface.pointerDragged = { [weak self] point in
            guard let self else { return }
            self.withGalleryLayout {
                if self.containerHost.isModal || self.mediaHost.isModal || self.overlayHost.isModal
                {
                    return
                }
                if !self.rowHost.isModal, !self.state.drawerOpen, !self.drawerPresented {
                    self.collaborationHost.hover(self.surface.displayedHit(at: point), at: point)
                }
                dragged?(point)
            }
        }
        let ended = surface.pointerEnded
        surface.pointerEnded = { [weak self] point in
            guard let self else { return }
            self.withGalleryLayout {
                if !self.containerHost.isModal, !self.mediaHost.isModal, !self.overlayHost.isModal {
                    ended?(point)
                }
            }
        }
        let draggedEvent = surface.pointerDraggedEvent
        surface.pointerDraggedEvent = { [weak self] event, point in
            guard let self else { return }
            self.withGalleryLayout {
                if self.mediaHost.drag(event, at: point) { return }
                if self.containerHost.isModal || self.mediaHost.isModal || self.overlayHost.isModal
                {
                    return
                }
                if self.formWorkflowHost.drag(event, at: point) { return }
                if self.showcaseHost.drag(event, at: point) { return }
                if self.containerHost.drag(event, at: point) { return }
                if self.dataHost.drag(event, at: point) { return }
                if self.layoutHost.drag(event, at: point) { return }
                if self.mapRunHost.drag(event, at: point) { return }
                if self.dateHost.drag(event, at: point) { return }
                if self.diagramHost.drag(event, at: point) { return }
                if !self.rowHost.isModal { draggedEvent?(event, point) }
            }
        }
        let endedEvent = surface.pointerEndedEvent
        surface.pointerEndedEvent = { [weak self] event, point in
            guard let self else { return }
            self.withGalleryLayout {
                let mediaCapture = self.mediaHost.isCapturing
                self.mediaHost.end(event, at: point)
                if self.containerHost.isModal || mediaCapture || self.mediaHost.isModal
                    || self.overlayHost.isModal
                {
                    return
                }
                let formCapture = self.formWorkflowHost.isCapturing
                self.formWorkflowHost.end(at: point)
                if formCapture { return }
                let showcaseCapture = self.showcaseHost.isCapturing
                self.showcaseHost.end(at: point)
                if showcaseCapture { return }
                let containerCapture = self.containerHost.isCapturing
                self.containerHost.end(at: point)
                if containerCapture { return }
                self.dataHost.end(at: point)
                self.layoutHost.end(at: point)
                self.mapRunHost.end(at: point)
                self.dateHost.end(at: point)
                self.diagramHost.end(at: point)
                self.state.emojiPicker.setTriggerPressed(
                    false, at: ProcessInfo.processInfo.systemUptime)
                self.releaseNavigationPress()
                if !self.rowHost.isModal { endedEvent?(event, point) }
            }
        }
    }

    private func scopeGalleryHover() {
        let hover = surface.pointerHover
        surface.pointerHover = { [weak self] point in
            guard let self else { return }
            self.coalesceInvalidations {
                self.withGalleryLayout(measure: self.inputViewport != self.surface.bounds.size) {
                    self.containerHost.hoverPoint(point)
                    let hit = point.flatMap { self.surface.displayedHit(at: $0) }
                    if self.containerHost.isModal { return }
                    self.mediaHost.hover(hit, at: point)
                    if self.mediaHost.isModal { return }
                    self.overlayHost.hover(hit, at: point)
                    if self.overlayHost.isModal { return }
                    self.diagramHost.hover(self.rowHost.isModal ? nil : hit, at: point)
                    self.rowHost.hover(hit)
                    if self.rowHost.isModal { return }
                    self.dateHost.hover(at: point, hit: hit)
                    self.dataHost.hover(hit, at: point)
                    if !self.state.drawerOpen, !self.drawerPresented {
                        self.compositeHost.hover(hit, at: point)
                        self.layoutHost.hover(hit, at: point)
                        self.mapRunHost.hover(hit, at: point)
                        self.pagesHost.hover(hit, at: point)
                        self.collaborationHost.hover(hit, at: point)
                    }
                    self.hoverFormPorts(point)
                    self.hoverNavigationPorts(point)
                    self.hoverTagsOverTime(point)
                    self.hoverTimelineViews(point)
                    hover?(point)
                }
            }
        }
    }

}

extension UICompositeModifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if flags.contains(.control) { insert(.control) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.shift) { insert(.shift) }
    }
}
