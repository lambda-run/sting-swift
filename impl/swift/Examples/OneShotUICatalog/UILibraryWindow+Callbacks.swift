import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func scopeGalleryCallbacks() {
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
        let horizontal = surface.horizontalScrollAction
        surface.wheelEventScope = { [weak self] body in
            guard let self else { return }
            self.withGalleryLayout(body)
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
                if self.containerHost.isModal {
                    return self.containerHost.scroll(event, at: point, chainRemainder: { _, _ in })
                }
                if self.formWorkflowOwnerAvailable,
                    self.formWorkflowHost.scroll(
                        event, at: point, chainRemainder: { self.scrollRemainder($0) })
                {
                    return true
                }
                if self.mediaHost.scroll(
                    event, at: point, chainRemainder: { y, _ in self.scrollRemainder(y) })
                {
                    return true
                }
                if self.mediaHost.blocksScroll { return true }
                if !self.overlayHost.isModal,
                    self.dataHost.scroll(
                        event, at: point, chainRemainder: { y, _ in self.scrollRemainder(y) })
                {
                    return true
                }
                if !self.overlayHost.isModal, !self.rowHost.isModal, !self.state.drawerOpen,
                    !self.drawerPresented,
                    self.compositeHost.scroll(
                        event, at: point, chainRemainder: { y, _ in self.scrollRemainder(y) })
                {
                    return true
                }
                if !self.overlayHost.isModal, !self.rowHost.isModal, !self.state.drawerOpen,
                    !self.drawerPresented,
                    self.containerHost.scroll(
                        event, at: point, chainRemainder: { y, _ in self.scrollRemainder(y) })
                {
                    return true
                }
                if !self.overlayHost.isModal, !self.rowHost.isModal, !self.state.drawerOpen,
                    !self.drawerPresented,
                    self.scrollCodeTabs(event, at: point)
                {
                    return true
                }
                if self.overlayHost.scroll(event, at: point) { return true }
                if self.rowHost.scroll(
                    event, at: point, chainRemainder: { self.scrollRemainder($0) })
                {
                    return true
                }
                if !self.rowHost.isModal, !self.state.drawerOpen, !self.drawerPresented,
                    self.layoutHost.scroll(
                        event, at: point, chainRemainder: { y, _ in self.scrollRemainder(y) })
                {
                    return true
                }
                if !self.rowHost.isModal, !self.state.drawerOpen, !self.drawerPresented,
                    self.mapRunHost.scroll(
                        event, at: point, chainRemainder: { y, _ in self.scrollRemainder(y) })
                {
                    return true
                }
                if self.diagramHost.scroll(event, at: point) { return true }
                if self.dateHost.scroll(
                    event, at: point, chainRemainder: { self.scrollRemainder($0) })
                {
                    return true
                }
                if !self.rowHost.isModal, !self.state.drawerOpen, !self.drawerPresented,
                    self.collaborationHost.scroll(
                        event, at: point, chainRemainder: { self.scrollRemainder($0) })
                {
                    return true
                }
                if !self.rowHost.isModal, !self.state.drawerOpen, !self.drawerPresented,
                    self.pagesHost.scroll(event, at: point)
                {
                    return true
                }
                if self.scrollFormPorts(event, at: point) { return true }
                if self.scrollCookie(event, at: point) { return true }
                if self.scrollTimelineViews(event, at: point) { return true }
                if !self.state.drawerOpen, !self.drawerPresented,
                    self.state.tagsOverTime.view == .journal,
                    point.y >= UILibrary.contentTop - 8,
                    self.state.tagsOverTime.geometry(in: self.tagsBody()).journal.contains(
                        point.x, point.y),
                    event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                    abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
                {
                    let old = self.state.tagsOverTime.journalScroll
                    let delta =
                        -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20)
                    self.state.tagsOverTime.scrollJournal(by: delta)
                    if self.state.tagsOverTime.journalScroll != old {
                        self.scrollRemainder(delta - (self.state.tagsOverTime.journalScroll - old))
                        self.invalidate()
                        return true
                    }
                }
                return wheel?(event, point) ?? false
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
        let hover = surface.pointerHover
        surface.pointerHover = { [weak self] point in
            guard let self else { return }
            self.withGalleryLayout {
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
