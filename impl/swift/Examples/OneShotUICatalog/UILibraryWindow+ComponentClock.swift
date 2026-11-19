import StingAppKit
import AppKit
import OneShotUI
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
    func advanceComponentPorts(width: Double, height: Double, at now: Double) {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let available =
            !closed && window?.isVisible == true && window?.isMiniaturized == false
            && window?.occlusionState.contains(.visible) == true && !NSApp.isHidden
            && !state.drawerOpen
            && !drawerPresented
        let top = UILibrary.contentTop - 8
        let inputOwnerAvailable =
            available && monthYearPicker == nil && calendarPicker == nil && choices == nil
            && activeDialog?.window?.isVisible != true && mediaHost?.isModal != true
        state.datePorts.prepare(
            .init(
                bodies: UILibrary.datePortBodies(width: width, scroll: offset),
                viewport: formViewport(width: width, height: height),
                at: now,
                available: inputOwnerAvailable,
                reducedMotion: reduced))
        let magnets = UILibrary.magnetSliderBody(width: width, scroll: offset)
        func readable(_ rect: Rect) -> Bool {
            inputOwnerAvailable && rect.width > 0 && rect.height > 0 && rect.y + rect.height > top
                && rect.y < height
        }
        let volumeVisible = readable(Rect(magnets.x, magnets.y, magnets.width, 136))
        let priceVisible = readable(Rect(magnets.x, magnets.y + 160, magnets.width, 104))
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
                NSAccessibility.post(
                    element: surface, notification: .announcementRequested,
                    userInfo: [
                        .announcement: announcing[index].announcement,
                        .priority: NSAccessibilityPriorityLevel.low.rawValue,
                    ])
            }
        }
        let signature = state.signaturePad.layout(
            in: UILibrary.signaturePadBody(width: width, scroll: offset)
        ).pad
        let signatureVisible = readable(signature)
        if signatureVisible {
            state.signaturePad.prepare(width: signature.width, height: signature.height)
        } else if state.signaturePad.isDrawing {
            state.signaturePad.cancelPointer()
        }
        if signatureVisible, state.signaturePad.isAnimating(at: now, reducedMotion: reduced) {
            animateContinuously()
        }
        let thinking = UILibrary.card(92, width: width, scroll: offset)
        let thinkingBody = Rect(
            thinking.x + 20, thinking.y + 80, thinking.width - 40, max(0, thinking.height - 140))
        state.thinking.prepare(width: thinkingBody.width)
        let visibleHeight = max(
            0, min(height, thinkingBody.y + thinkingBody.height) - max(top, thinkingBody.y))
        let thinkingVisible =
            available && visibleHeight > 0
            && (state.thinking.hasStarted || visibleHeight >= thinkingBody.height * 0.4)
        state.thinking.advance(at: now, visible: thinkingVisible, reducedMotion: reduced)
        if thinkingVisible, state.thinking.isAnimating { animateContinuously() }

        let hold = UILibrary.holdConfirmButton(width: width, scroll: offset)
        let holdVisible = available && hold.y >= top && hold.y + hold.height <= height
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
        let installVisible = available && install.y + install.height > top && install.y < height
        if installVisible, state.installCommand.isAnimating(at: now, reducedMotion: reduced) {
            animateContinuously()
        }
        let plan = UILibrary.agentPlanBody(width: width, scroll: offset)
        let planVisible =
            available
            && max(0, min(height, plan.y + plan.height) - max(top, plan.y)) >= plan.height * 0.5
        state.agentPlan.advance(at: now, visible: planVisible)
        if planVisible, state.agentPlan.isAnimating(reducedMotion: reduced) {
            animateContinuously()
        }
        let inline = UILibrary.inlineEditBody(width: width, scroll: offset)
        let inlineVisible = available && inline.y + inline.height > top && inline.y < height
        if inlineVisible, state.inlineEdit.isAnimating(at: now, reducedMotion: reduced) {
            animateContinuously()
        }
        let compare = state.imageCompare.layout(
            in: UILibrary.imageCompareBody(width: width, scroll: offset)
        ).frame
        let compareHeight = max(0, min(height, compare.y + compare.height) - max(top, compare.y))
        let compareAvailable = available && compareHeight > 0
        let compareVisible =
            compareAvailable
            && (state.imageCompare.hasEntered || state.imageCompare.hasInteracted
                || compareHeight >= compare.height * 0.5)
        state.imageCompare.advance(at: now, visible: compareVisible, reducedMotion: reduced)
        if !compareAvailable { state.imageCompare.cancelPointer() }
        if compareVisible, state.imageCompare.isAnimating { animateContinuously() }
        let diff = UILibrary.diffBody(width: width, scroll: offset)
        let diffVisible = available && diff.y + diff.height > top && diff.y < height
        if diffVisible, state.diff.isAnimating(at: now, reducedMotion: reduced) {
            animateContinuously()
        }
        let citations = UILibrary.citationsBody(width: width, scroll: offset)
        state.citations.prepare(width: citations.width, viewportWidth: width)
        var citationDeadlines: [Double] = []
        for index in state.citations.items.indices {
            let anchor = state.citations.anchor(index, in: citations)
            let visible =
                available && anchor.map { $0.y >= top && $0.y + $0.height <= height } == true
            state.citations.items[index].update(
                hovered: visible && citationIndex(state.hoveredValue) == index,
                focused: visible && state.focusedValue == "citation.\(index)", at: now)
            state.citations.items[index].advance(at: now)
            if visible, state.citations.items[index].isAnimating(at: now, reducedMotion: reduced) {
                animateContinuously()
            }
            if visible, let deadline = state.citations.items[index].deadline {
                citationDeadlines.append(deadline)
            }
        }
        let sources = UILibrary.sourcesPanelBody(width: width, scroll: offset)
        let sourcesVisible = available && sources.y + sources.height > top && sources.y < height
        synchronizeSourcesFocus()
        if sourcesVisible {
            state.sourcesPanel.prepare(width: sources.width)
            state.sourcesPanel.advance(at: now, reducedMotion: reduced)
            if state.sourcesPanel.isAnimating { animateContinuously() }
        }
        let playground = UILibrary.motionPlaygroundBody(width: width, scroll: offset)
        let playgroundVisible =
            available && playground.y + playground.height > top && playground.y < height
        let stage = state.motionPlayground.layout(in: playground).stage
        let stageHeight = max(0, min(height, stage.y + stage.height) - max(top, stage.y))
        let stageVisible =
            playgroundVisible && stageHeight > 0
            && (state.motionPlayground.hasBeenSeen || stageHeight >= stage.height * 0.4)
        state.motionPlayground.advance(at: now, visible: stageVisible, reducedMotion: reduced)
        if state.motionPlayground.isAnimating { animateContinuously() }
        let carousel = UILibrary.carouselBody(width: width, scroll: offset)
        let track = state.carousel.layout(in: carousel).track
        let carouselVisible = available && track.y + track.height > top && track.y < height
        if carouselVisible { state.carousel.prepare(width: carousel.width, compact: width < 640) }
        state.carousel.advance(at: now, visible: carouselVisible, reducedMotion: reduced)
        if carouselVisible {
            if state.carousel.selectedIndex != carouselAnnouncementIndex {
                carouselAnnouncementIndex = state.carousel.selectedIndex
                NSAccessibility.post(
                    element: surface, notification: .announcementRequested,
                    userInfo: [
                        .announcement: state.carousel.announcement,
                        .priority: NSAccessibilityPriorityLevel.low.rawValue,
                    ])
            }
            if state.carousel.isAnimating(at: now, reducedMotion: reduced) { animateContinuously() }
        } else {
            carouselAnnouncementIndex = state.carousel.selectedIndex
        }
        state.permissionRequest.advance(at: now)
        let permission = UILibrary.permissionRequestBody(width: width, scroll: offset)
        let permissionVisible =
            available && permission.y + permission.height > top && permission.y < height
        if permissionVisible, state.permissionRequest.isAnimating(at: now, reducedMotion: reduced) {
            animateContinuously()
        }
        let ghostBody = UILibrary.ghostTextBody(width: width, scroll: offset)
        let ghostVisible = readable(ghostBody)
        synchronizeGhostDraft(at: now)
        state.ghostText.advance(at: now, visible: ghostVisible, reducedMotion: reduced)
        if ghostVisible, state.ghostText.isAnimating { animateContinuously() }
        if ghostVisible, state.ghostText.announcement != ghostAnnouncement {
            ghostAnnouncement = state.ghostText.announcement
            if !ghostAnnouncement.isEmpty { postAccessibilityAnnouncement(ghostAnnouncement) }
        } else if !ghostVisible {
            ghostAnnouncement = state.ghostText.announcement
        }
        let editBody = UILibrary.suggestedEditBody(width: width, scroll: offset)
        state.suggestedEdit.prepare(width: editBody.width)
        state.suggestedEdit.advance(at: now, visible: readable(editBody), reducedMotion: reduced)
        if state.suggestedEdit.isAnimating { animateContinuously() }
        if suggestedPhase != state.suggestedEdit.phase {
            suggestedPhase = state.suggestedEdit.phase
            if readable(editBody) {
                switch state.suggestedEdit.phase {
                case .rewriting: postAccessibilityAnnouncement("Rewriting")
                case .applied: postAccessibilityAnnouncement("Suggestion applied")
                case .failed: postAccessibilityAnnouncement("Rewrite failed. Try again.")
                default: break
                }
            }
        }
        prepareFeedbackPorts(width: width, height: height, at: now, available: inputOwnerAvailable)
        prepareNavigationPorts(
            width: width, height: height, at: now, available: inputOwnerAvailable)
        if state.codeTabs.isAnimating { animateContinuously() }
        if state.advancedTabs.isAnimating || state.toolbar.isAnimating
            || state.linksAsButtons.isAnimating
        {
            animateContinuously()
        }
        if state.asyncOptions.isAnimating || state.emojiPicker.isAnimating
            || state.datePorts.isAnimating
            || state.diagramPorts.isAnimating || state.collaborationPorts.isAnimating
            || state.overlayPorts.isAnimating
            || state.pagePorts.isAnimating
        {
            animateContinuously()
        }
        if pagesFocusedID != state.focusedValue {
            pagesFocusedID = state.focusedValue
            pagesHost.focusChanged()
        }
        if state.showcasePorts.isAnimating || state.containerPorts.isAnimating
            || state.formWorkflows.isAnimating
        {
            animateContinuously()
        }
        if pagesHost.isAnimating || state.mapRunPorts.isAnimating || state.layoutPorts.isAnimating
            || state.mediaPorts.isAnimating || state.dataPorts.isAnimating
            || state.compositePorts.isAnimating
        {
            animateContinuously()
        }
        if state.upgradePrompt.isAnimating || state.cookieConsent.isAnimating
            || state.offlineIndicator.indicator.isAnimating
        {
            animateContinuously()
        }
        if let deadline = feedbackToastDeadline, now >= deadline {
            feedbackToast = nil
            feedbackToastDeadline = nil
        }
        if state.tagsOverTime.isAnimating || state.timelineViews.isAnimating {
            animateContinuously()
        }
        if tagsFocus != state.focusedValue {
            if tagsFocus?.hasPrefix("charts.tags.") == true { state.tagsOverTime.blur() }
            tagsFocus = state.focusedValue
        }
        if let deadline = tagsToastDeadline, now >= deadline {
            tagsToast = nil
            tagsToastDeadline = nil
        }
        // Forms advance before immutable height sampling. A deadline that falls
        // during this frame must wake the next frame, rather than be filtered out.
        let formDeadline =
            formOwnerAvailable ? state.asyncOptions.nextDeadline.map { max($0, now + 0.001) } : nil
        // Continuous owners are excluded by their registry entries. Due
        // logical deadlines are clamped forward rather than silently discarded.
        let hostDeadline = hostLifecycle.nextDeadline(at: now)
        let deadlines =
            ([
                formDeadline, hostDeadline, state.codeTabs.nextDeadline,
                state.upgradePrompt.nextDeadline,
                state.cookieConsent.nextDeadline, state.offlineIndicator.indicator.nextDeadline,
                feedbackToastDeadline,
                ghostVisible ? state.ghostText.announcementDeadline : nil, tagsToastDeadline,
                volumeVisible ? state.magnetSliders.volume.nextDeadline : nil,
                priceVisible ? state.magnetSliders.price.nextDeadline : nil,
                playgroundVisible ? state.motionPlayground.nextDeadline : nil,
                carouselVisible ? state.carousel.nextDeadline : nil,
                permissionVisible ? state.permissionRequest.nextDeadline : nil,
                diffVisible ? state.diff.feedbackDeadline : nil,
                planVisible ? state.agentPlan.nextDeadline : nil,
                holdVisible ? state.holdConfirm.nextDeadline : nil,
                installVisible ? state.installCommand.feedbackDeadline : nil,
            ].compactMap { $0 } + citationDeadlines).filter { $0.isFinite && $0 > now }
        scheduleComponentWake(deadlines.min(), at: now)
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
