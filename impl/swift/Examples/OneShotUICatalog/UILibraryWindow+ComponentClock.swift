import StingAppKit
import AppKit
@testable import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func navigateToCard(_ target: Int, animated: Bool = true) {
        withGalleryLayout { navigateGalleryToCard(target, animated: animated) }
    }
    func navigateGalleryToCard(_ target: Int, animated: Bool = true) {
        guard (0..<UILibrary.componentCount).contains(target) else { return }
        cancelSliderAndSignatureInteractions(closePicker: true)
        endSlider()
        state.navigationSelected = "c\(target)"
        navigationCardTarget = target
        let destination = UILibrary.navigationScrollTarget(
            target, width: surface.bounds.width, height: surface.bounds.height)
        if !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            navigationSpring = nil
            offset = destination
        } else {
            var spring = ControlSpring(
                offset, time: ProcessInfo.processInfo.systemUptime, style: .gentle)
            spring.retarget(destination, at: ProcessInfo.processInfo.systemUptime)
            navigationSpring = spring
        }
        invalidate()
    }
    func browseShortcut(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "k",
            !state.drawerOpen, !drawerPresented, mediaHost?.isModal != true,
            containerHost?.isModal != true
        else { return false }
        handle(
            HitRegion(UILibrary.browseRect(width: surface.bounds.width), .choose, "library.catalog")
        )
        return true
    }
    private struct ComponentFrame {
        let width, height, time: Double
        let reducedMotion, isAvailable, inputsAvailable: Bool
        private var top: Double { UILibrary.contentTop - 8 }

        func visibleHeight(of rect: Rect) -> Double {
            max(0, min(height, rect.y + rect.height) - max(top, rect.y))
        }

        func intersects(_ rect: Rect) -> Bool {
            isAvailable && rect.y + rect.height > top && rect.y < height
        }

        func containsVertically(_ rect: Rect) -> Bool {
            isAvailable && rect.y >= top && rect.y + rect.height <= height
        }

        func inputIsVisible(_ rect: Rect) -> Bool {
            inputsAvailable && rect.width > 0 && rect.height > 0
                && rect.y + rect.height > top && rect.y < height
        }
    }

    func advanceComponentPorts(width: Double, height: Double, at now: Double, reducedMotion: Bool) {
        let available =
            !closed && window?.isVisible == true && window?.isMiniaturized == false
            && window?.occlusionState.contains(.visible) == true && !NSApp.isHidden
            && !state.drawerOpen
            && !drawerPresented
        let inputOwnerAvailable =
            available && monthYearPicker == nil && calendarPicker == nil && choices == nil
            && activeDialog?.window?.isVisible != true && mediaHost?.isModal != true
        let frame = ComponentFrame(
            width: width, height: height, time: now, reducedMotion: reducedMotion,
            isAvailable: available, inputsAvailable: inputOwnerAvailable)
        let magnets = advanceGalleryGestureControls(frame)
        let review = advanceReviewSpecimens(frame)
        let citationDeadline = advanceGalleryCitations(frame)
        let motion = advanceMotionSpecimens(frame)
        let ghostVisible = advanceWritingSpecimens(frame)
        advanceGalleryPortFeedback(frame)
        // Forms advance before immutable height sampling. A deadline that falls
        // during this frame must wake the next frame, rather than be filtered out.
        let formDeadline =
            formOwnerAvailable ? state.asyncOptions.nextDeadline.map { max($0, now + 0.001) } : nil
        // Continuous owners are excluded by their registry entries. Due
        // logical deadlines are clamped forward rather than silently discarded.
        let hostDeadline = hostLifecycle.nextDeadline(at: now)
        let deadlines = [
            formDeadline, hostDeadline, state.codeTabs.nextDeadline,
            state.upgradePrompt.nextDeadline,
            state.cookieConsent.nextDeadline, state.offlineIndicator.indicator.nextDeadline,
            feedbackToastDeadline,
            ghostVisible ? state.ghostText.announcementDeadline : nil, tagsToastDeadline,
            magnets.volume ? state.magnetSliders.volume.nextDeadline : nil,
            magnets.price ? state.magnetSliders.price.nextDeadline : nil,
            motion.playground ? state.motionPlayground.nextDeadline : nil,
            motion.carousel ? state.carousel.nextDeadline : nil,
            motion.permission ? state.permissionRequest.nextDeadline : nil,
            review.diff ? state.diff.feedbackDeadline : nil,
            review.plan ? state.agentPlan.nextDeadline : nil,
            review.hold ? state.holdConfirm.nextDeadline : nil,
            review.install ? state.installCommand.feedbackDeadline : nil,
            citationDeadline,
        ]
        let nextDeadline = deadlines.lazy.compactMap { $0 }.filter { $0.isFinite && $0 > now }.min()
        scheduleComponentWake(nextDeadline, at: now)
    }

    private func advanceGalleryGestureControls(
        _ frame: ComponentFrame
    ) -> (volume: Bool, price: Bool) {
        let width = frame.width, height = frame.height, now = frame.time
        let reduced = frame.reducedMotion, inputOwnerAvailable = frame.inputsAvailable
        state.datePorts.prepare(
            .init(
                bodies: UILibrary.datePortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height),
                at: now,
                available: inputOwnerAvailable,
                reducedMotion: reduced))
        let magnets = UILibrary.magnetSliderBody(width: width, scroll: offset)
        let volumeVisible = frame.inputIsVisible(Rect(magnets.x, magnets.y, magnets.width, 136))
        let priceVisible = frame.inputIsVisible(
            Rect(magnets.x, magnets.y + 160, magnets.width, 104))
        if (magnetCapture != nil || state.signaturePad.isDrawing)
            && (!inputOwnerAvailable || window?.firstResponder !== surface)
        {
            cancelSliderAndSignatureInteractions(closePicker: false, at: now)
        }
        if let capture = magnetCapture, !(capture == .volume ? volumeVisible : priceVisible) {
            cancelSliderAndSignatureInteractions(closePicker: false, at: now)
        }
        _ = state.magnetSliders.volume.advance(
            at: now, visible: volumeVisible,
            focused: state.focusedValue == "slider:magnet.slider.volume",
            reducedMotion: reduced)
        let priceFocus: UIMagnetRangeSlider.Thumb? =
            state.focusedValue == "slider:magnet.slider.price.lower"
            ? .lower : (state.focusedValue == "slider:magnet.slider.price.upper" ? .upper : nil)
        _ = state.magnetSliders.price.advance(
            at: now, visible: priceVisible, focused: priceFocus, reducedMotion: reduced)
        if state.magnetSliders.isAnimating { animateContinuously() }
        let announcing = [
            state.magnetSliders.volume, state.magnetSliders.price.lower,
            state.magnetSliders.price.upper,
        ]
        for index in announcing.indices
        where announcing[index].announcementRevision != magnetAnnouncementRevisions[index] {
            magnetAnnouncementRevisions[index] = announcing[index].announcementRevision
            if index == 0 ? volumeVisible : priceVisible, !announcing[index].announcement.isEmpty {
                postAccessibilityAnnouncement(announcing[index].announcement)
            }
        }
        let signature = state.signaturePad.layout(
            in: UILibrary.signaturePadBody(width: width, scroll: offset)
        ).pad
        let signatureVisible = frame.inputIsVisible(signature)
        if signatureVisible {
            state.signaturePad.prepare(width: signature.width, height: signature.height)
        } else if state.signaturePad.isDrawing {
            state.signaturePad.cancelPointer()
        }
        if signatureVisible, state.signaturePad.isAnimating(at: now, reducedMotion: reduced) {
            animateContinuously()
        }
        return (volumeVisible, priceVisible)
    }

    private func advanceReviewSpecimens(
        _ frame: ComponentFrame
    ) -> (hold: Bool, install: Bool, plan: Bool, diff: Bool) {
        let width = frame.width, now = frame.time, reduced = frame.reducedMotion
        let thinking = UILibrary.card(92, width: width, scroll: offset)
        let thinkingBody = Rect(
            thinking.x + 20, thinking.y + 80, thinking.width - 40, max(0, thinking.height - 140))
        state.thinking.prepare(width: thinkingBody.width)
        let thinkingVisibleHeight = frame.visibleHeight(of: thinkingBody)
        let thinkingVisible =
            frame.isAvailable && thinkingVisibleHeight > 0
            && (state.thinking.hasStarted || thinkingVisibleHeight >= thinkingBody.height * 0.4)
        state.thinking.advance(at: now, visible: thinkingVisible, reducedMotion: reduced)
        if thinkingVisible, state.thinking.isAnimating { animateContinuously() }

        let hold = UILibrary.holdConfirmButton(width: width, scroll: offset)
        let holdVisible = frame.containsVertically(hold)
        if !holdVisible
            || (state.holdConfirm.phase == .holding
                && (state.focusedValue != "hold.confirm" || window?.firstResponder !== surface))
        {
            state.holdConfirm.cancel(at: now)
            holdPointerTracking = false
        } else if state.holdConfirm.advance(at: now) {
            state.holdConfirmCount += 1
        }
        if holdVisible, state.holdConfirm.isAnimating(at: now, reduceMotion: reduced) {
            animateContinuously()
        }

        let install = UILibrary.installCommandBody(width: width, scroll: offset)
        let installVisible = frame.intersects(install)
        if installVisible, state.installCommand.isAnimating(at: now, reducedMotion: reduced) {
            animateContinuously()
        }
        let plan = UILibrary.agentPlanBody(width: width, scroll: offset)
        let planVisible = frame.isAvailable && frame.visibleHeight(of: plan) >= plan.height * 0.5
        state.agentPlan.advance(at: now, visible: planVisible)
        if planVisible, state.agentPlan.isAnimating(reducedMotion: reduced) {
            animateContinuously()
        }
        let inline = UILibrary.inlineEditBody(width: width, scroll: offset)
        let inlineVisible = frame.intersects(inline)
        if inlineVisible, state.inlineEdit.isAnimating(at: now, reducedMotion: reduced) {
            animateContinuously()
        }
        let compare = state.imageCompare.layout(
            in: UILibrary.imageCompareBody(width: width, scroll: offset)
        ).frame
        let compareHeight = frame.visibleHeight(of: compare)
        let compareAvailable = frame.isAvailable && compareHeight > 0
        let compareVisible =
            compareAvailable
            && (state.imageCompare.hasEntered || state.imageCompare.hasInteracted
                || compareHeight >= compare.height * 0.5)
        state.imageCompare.advance(at: now, visible: compareVisible, reducedMotion: reduced)
        if !compareAvailable { state.imageCompare.cancelPointer() }
        if compareVisible, state.imageCompare.isAnimating { animateContinuously() }
        let diff = UILibrary.diffBody(width: width, scroll: offset)
        let diffVisible = frame.intersects(diff)
        if diffVisible, state.diff.isAnimating(at: now, reducedMotion: reduced) {
            animateContinuously()
        }
        return (holdVisible, installVisible, planVisible, diffVisible)
    }

    private func advanceGalleryCitations(_ frame: ComponentFrame) -> Double? {
        let width = frame.width, now = frame.time, reduced = frame.reducedMotion
        let citations = UILibrary.citationsBody(width: width, scroll: offset)
        state.citations.prepare(width: citations.width, viewportWidth: width)
        let hoveredCitation = citationIndex(state.hoveredValue)
        var nextDeadline: Double?
        for index in state.citations.items.indices {
            let anchor = state.citations.anchor(index, in: citations)
            let visible = anchor.map { frame.containsVertically($0) } ?? false
            state.citations.items[index].update(
                hovered: visible && hoveredCitation == index,
                focused: visible && state.focusedValue == "citation.\(index)", at: now)
            state.citations.items[index].advance(at: now)
            if visible, state.citations.items[index].isAnimating(at: now, reducedMotion: reduced) {
                animateContinuously()
            }
            guard visible, let deadline = state.citations.items[index].deadline,
                deadline.isFinite, deadline > now
            else { continue }
            nextDeadline = min(nextDeadline ?? deadline, deadline)
        }
        return nextDeadline
    }

    private func advanceMotionSpecimens(
        _ frame: ComponentFrame
    ) -> (playground: Bool, carousel: Bool, permission: Bool) {
        let width = frame.width, now = frame.time, reduced = frame.reducedMotion
        let sources = UILibrary.sourcesPanelBody(width: width, scroll: offset)
        let sourcesVisible = frame.intersects(sources)
        synchronizeSourcesFocus()
        if sourcesVisible {
            state.sourcesPanel.prepare(width: sources.width)
            state.sourcesPanel.advance(at: now, reducedMotion: reduced)
            if state.sourcesPanel.isAnimating { animateContinuously() }
        }
        let playground = UILibrary.motionPlaygroundBody(width: width, scroll: offset)
        let playgroundVisible = frame.intersects(playground)
        let stage = state.motionPlayground.layout(in: playground).stage
        let stageHeight = frame.visibleHeight(of: stage)
        let stageVisible =
            playgroundVisible && stageHeight > 0
            && (state.motionPlayground.hasBeenSeen || stageHeight >= stage.height * 0.4)
        state.motionPlayground.advance(at: now, visible: stageVisible, reducedMotion: reduced)
        if state.motionPlayground.isAnimating { animateContinuously() }
        let carousel = UILibrary.carouselBody(width: width, scroll: offset)
        let track = state.carousel.layout(in: carousel).track
        let carouselVisible = frame.intersects(track)
        if carouselVisible { state.carousel.prepare(width: carousel.width, compact: width < 640) }
        state.carousel.advance(at: now, visible: carouselVisible, reducedMotion: reduced)
        if carouselVisible {
            if state.carousel.selectedIndex != carouselAnnouncementIndex {
                carouselAnnouncementIndex = state.carousel.selectedIndex
                postAccessibilityAnnouncement(state.carousel.announcement)
            }
            if state.carousel.isAnimating(at: now, reducedMotion: reduced) { animateContinuously() }
        } else {
            carouselAnnouncementIndex = state.carousel.selectedIndex
        }
        state.permissionRequest.advance(at: now)
        let permission = UILibrary.permissionRequestBody(width: width, scroll: offset)
        let permissionVisible = frame.intersects(permission)
        if permissionVisible, state.permissionRequest.isAnimating(at: now, reducedMotion: reduced) {
            animateContinuously()
        }
        return (playgroundVisible, carouselVisible, permissionVisible)
    }

    private func advanceWritingSpecimens(_ frame: ComponentFrame) -> Bool {
        let width = frame.width, now = frame.time, reduced = frame.reducedMotion
        let ghostBody = UILibrary.ghostTextBody(width: width, scroll: offset)
        let ghostVisible = frame.inputIsVisible(ghostBody)
        synchronizeGhostDraft(at: now)
        state.ghostText.advance(at: now, visible: ghostVisible, reducedMotion: reduced)
        if ghostVisible, state.ghostText.isAnimating { animateContinuously() }
        let announcement = state.ghostText.announcement
        if ghostVisible, announcement != ghostAnnouncement, !announcement.isEmpty {
            postAccessibilityAnnouncement(announcement)
        }
        ghostAnnouncement = announcement
        let editBody = UILibrary.suggestedEditBody(width: width, scroll: offset)
        state.suggestedEdit.prepare(width: editBody.width)
        state.suggestedEdit.advance(
            at: now, visible: frame.inputIsVisible(editBody), reducedMotion: reduced)
        if state.suggestedEdit.isAnimating { animateContinuously() }
        if suggestedPhase != state.suggestedEdit.phase {
            suggestedPhase = state.suggestedEdit.phase
            if frame.inputIsVisible(editBody) {
                switch state.suggestedEdit.phase {
                case .rewriting: postAccessibilityAnnouncement("Rewriting")
                case .applied: postAccessibilityAnnouncement("Suggestion applied")
                case .failed: postAccessibilityAnnouncement("Rewrite failed. Try again.")
                default: break
                }
            }
        }
        return ghostVisible
    }

    private func advanceGalleryPortFeedback(_ frame: ComponentFrame) {
        let width = frame.width, height = frame.height, now = frame.time
        let inputOwnerAvailable = frame.inputsAvailable
        prepareFeedbackPorts(width: width, height: height, at: now, available: inputOwnerAvailable)
        prepareNavigationPorts(
            width: width, height: height, at: now, available: inputOwnerAvailable)
        if pagesFocusedID != state.focusedValue {
            pagesFocusedID = state.focusedValue
            pagesHost.focusChanged()
        }
        if state.codeTabs.isAnimating || state.advancedTabs.isAnimating || state.toolbar.isAnimating
            || state.linksAsButtons.isAnimating || state.asyncOptions.isAnimating
            || state.emojiPicker.isAnimating || state.datePorts.isAnimating
            || state.diagramPorts.isAnimating || state.collaborationPorts.isAnimating
            || state.overlayPorts.isAnimating || state.pagePorts.isAnimating
            || state.showcasePorts.isAnimating || state.containerPorts.isAnimating
            || state.formWorkflows.isAnimating || pagesHost.isAnimating
            || state.mapRunPorts.isAnimating || state.layoutPorts.isAnimating
            || state.mediaPorts.isAnimating || state.dataPorts.isAnimating
            || state.compositePorts.isAnimating || state.upgradePrompt.isAnimating
            || state.cookieConsent.isAnimating || state.offlineIndicator.indicator.isAnimating
            || state.tagsOverTime.isAnimating || state.timelineViews.isAnimating
        {
            animateContinuously()
        }
        if let deadline = feedbackToastDeadline, now >= deadline {
            feedbackToast = nil
            feedbackToastDeadline = nil
        }
        if tagsFocus != state.focusedValue {
            if tagsFocus?.hasPrefix("charts.tags.") == true { state.tagsOverTime.blur() }
            tagsFocus = state.focusedValue
        }
        if let deadline = tagsToastDeadline, now >= deadline {
            tagsToast = nil
            tagsToastDeadline = nil
        }
    }

    func scheduleComponentWake(_ deadline: Double?, at now: Double) {
        if componentWakeDeadline == deadline { return }
        componentWakeTask?.cancel()
        componentWakeTask = nil
        componentWakeDeadline = deadline
        guard let deadline else { return }
        componentWakeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(min(60, max(0.001, deadline - now)))) } catch {
                return
            }
            guard let self, !Task.isCancelled, !self.closed else { return }
            self.componentWakeDeadline = nil
            self.componentWakeTask = nil
            let wakeTime = ProcessInfo.processInfo.systemUptime
            let lifecycle = self.hostLifecycle
            // Port ownership can be blocked by a row modal while that modal,
            // form data, announcements or feedback still needs a fresh frame.
            let canRender =
                self.window?.isVisible == true && self.window?.isMiniaturized == false
                && self.window?.occlusionState.contains(.visible) == true && !NSApp.isHidden
            let wake = lifecycle.serviceWake(at: wakeTime, canRender: canRender)
            self.scheduleComponentWake(wake.nextDeadline, at: wakeTime)
            if wake.needsDisplay { self.invalidate() }
        }
    }
}
