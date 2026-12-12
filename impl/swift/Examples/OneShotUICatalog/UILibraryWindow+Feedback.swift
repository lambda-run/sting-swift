import StingAppKit
import AppKit
@testable import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func prepareFeedbackPorts(
        width: Double, height: Double, at now: Double, available: Bool
    ) {
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let top = UILibrary.contentTop - 8
        func readable(_ rect: Rect) -> Bool {
            available && rect.width > 0 && rect.height > 0 && rect.y + rect.height > top
                && rect.y < height
        }
        let upgrade = withGalleryLayout {
            UILibrary.upgradePromptBody(width: width, scroll: offset)
        }
        state.upgradePrompt.advance(at: now, visible: readable(upgrade), reducedMotion: reduced)
        state.upgradePrompt.prepare(width: upgrade.width, coarse: false)
        let cookie = withGalleryLayout { UILibrary.cookieConsentBody(width: width, scroll: offset) }
        let clipped = max(0, min(height, cookie.y + cookie.height) - max(top, cookie.y))
        state.cookieConsent.prepare(
            in: cookie, at: now, visibleFraction: cookie.height > 0 ? clipped / cookie.height : 0,
            ownerAvailable: available, reducedMotion: reduced, coarse: false)
        if state.focusedValue?.hasPrefix("feedback.cookie.") == true,
            state.cookieConsent.consent.isAnimating
        {
            revealCookieFocus()
        }
        let offline = withGalleryLayout {
            UILibrary.offlineIndicatorBody(width: width, scroll: offset)
        }
        state.offlineIndicator.indicator.prepare(width: offline.width)
        let visible = readable(Rect(offline.x, offline.y, offline.width, 190))
        _ = state.offlineIndicator.indicator.advance(
            at: now, visible: visible, paused: !visible, reducedMotion: reduced)
        let announcement = state.offlineIndicator.indicator.announcement
        if announcement != offlineAnnouncement {
            offlineAnnouncement = announcement
            if visible, !announcement.isEmpty { postAccessibilityAnnouncement(announcement) }
        }
        if state.focusedValue == "offline.indicator.retry", state.offlineIndicator.indicator.online
        {
            state.focusedValue = "offline.indicator.connected"
        }
    }
    func suspendFeedbackAndInputPorts() {
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        suspendFormPorts(at: now, reducedMotion: reduced)
        suspendNavigationPorts(at: now, reducedMotion: reduced)
        state.upgradePrompt.advance(at: now, visible: false, reducedMotion: reduced)
        let body = withGalleryLayout {
            UILibrary.cookieConsentBody(width: surface.bounds.width, scroll: offset)
        }
        state.cookieConsent.prepare(
            in: body, at: now, visibleFraction: 0, ownerAvailable: false, reducedMotion: reduced)
        state.offlineIndicator.indicator.suspend()
        feedbackToast = nil
        feedbackToastDeadline = nil
        componentWakeTask?.cancel()
        componentWakeTask = nil
        componentWakeDeadline = nil
    }
    func showFeedbackToast(_ text: String, at now: Double) {
        feedbackToast = text
        feedbackToastDeadline = now + 3
        feedbackToastInk = .text
        postAccessibilityAnnouncement(text)
    }
    func handleFeedbackPorts(_ hit: HitRegion) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if hit.value.hasPrefix("feedback.upgrade.") {
            guard
                let action = UIUpgradePrompt.Action(
                    rawValue: String(hit.value.dropFirst("feedback.upgrade.".count)))
            else { return true }
            let body = UILibrary.upgradePromptBody(width: surface.bounds.width, scroll: offset)
            let anchor = state.upgradePrompt.burstAnchor(in: body)
            let effect = state.upgradePrompt.activate(action, at: now, confettiOrigin: anchor)
            if case .lastFreeProject(let title, let description) = effect {
                showFeedbackToast(title + " · " + description, at: now)
            }
            state.focusedValue =
                action == .upgrade || action == .later ? "feedback.upgrade.newProject" : hit.value
        } else if hit.value.hasPrefix("feedback.cookie.") {
            let suffix = String(hit.value.dropFirst("feedback.cookie.".count))
            guard suffix != "dialog" else { return true }
            if let choice = state.cookieConsent.activate(suffix, at: now) {
                showFeedbackToast(UILibraryCookieConsentState.decisionMessage(choice), at: now)
                state.focusedValue = "feedback.cookie.settings"
            } else {
                state.focusedValue = suffix == "settings" ? "feedback.cookie.customise" : hit.value
            }
            revealCookieFocus()
        } else if hit.value == "offline.indicator.retry" {
            _ = state.offlineIndicator.indicator.retry(at: now)
            state.focusedValue = hit.value
        } else if hit.value == "offline.indicator.connected" {
            state.offlineIndicator.indicator.synchronize(
                online: !state.offlineIndicator.indicator.online, at: now,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            state.focusedValue = hit.value
        } else {
            return false
        }
        window?.makeFirstResponder(surface)
        invalidate()
        return true
    }
    func revealCookieFocus() {
        guard let focus = state.focusedValue, focus.hasPrefix("feedback.cookie.") else { return }
        let body = UILibrary.cookieConsentBody(width: surface.bounds.width, scroll: offset)
        state.cookieConsent.consent.prepare(in: body, coarse: false)
        state.cookieConsent.consent.reveal(
            String(focus.dropFirst("feedback.cookie.".count)), in: body)
    }
    func moveCookieFocus(backward: Bool) -> Bool {
        guard state.cookieConsent.consent.open, let focus = state.focusedValue,
            focus.hasPrefix("feedback.cookie."),
            let index = state.cookieConsent.consent.focusOrder.firstIndex(
                of: String(focus.dropFirst("feedback.cookie.".count)))
        else { return false }
        let next = index + (backward ? -1 : 1)
        let order = state.cookieConsent.consent.focusOrder
        guard order.indices.contains(next) else {
            revealCookieFocus()
            return false
        }
        state.focusedValue = "feedback.cookie." + order[next]
        revealCookieFocus()
        window?.makeFirstResponder(surface)
        invalidate()
        return true
    }
    func scrollCookie(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard !state.drawerOpen, !drawerPresented,
            event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
            abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX),
            point.y >= UILibrary.contentTop - 8
        else { return false }
        let body = UILibrary.cookieConsentBody(width: surface.bounds.width, scroll: offset)
        guard let geometry = state.cookieConsent.consent.geometry(in: body),
            geometry.panel.contains(point.x, point.y)
        else { return false }
        let delta = -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20)
        let before = state.cookieConsent.consent.scroll
        guard state.cookieConsent.consent.scroll(by: delta) else { return false }
        scrollRemainder(delta - (state.cookieConsent.consent.scroll - before))
        invalidate()
        return true
    }
    func prepareInputNavigationAndFeedbackPorts(
        width: Double, height: Double, at now: Double
    ) {
        let available =
            !closed && window?.isVisible == true && window?.isMiniaturized == false
            && window?.occlusionState.contains(.visible) == true && !NSApp.isHidden
            && !state.drawerOpen
            && !drawerPresented && monthYearPicker == nil && calendarPicker == nil && choices == nil
            && activeDialog?.window?.isVisible != true && mediaHost?.isModal != true
        prepareFormPorts(width: width, height: height, at: now, available: available)
        prepareNavigationPorts(width: width, height: height, at: now, available: available)
        let frame = withGalleryLayout { UILibrary.card(109, width: width, scroll: offset) }
        state.tagsOverTime.prepare(
            width: max(0, frame.width - 40), at: now,
            visible: available && frame.y + frame.height > UILibrary.contentTop - 8
                && frame.y < height,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, coarse: false)
        if timelineFocus != state.focusedValue {
            state.timelineViews.focusChanged(from: timelineFocus, to: state.focusedValue)
            timelineFocus = state.focusedValue
        }
        let timeline = timelineBody()
        state.timelineViews.prepare(
            in: timeline, at: now,
            visible: available && !overlayHost.isModal && !rowHost.isModal && !containerHost.isModal
                && timeline.y + timeline.height > UILibrary.contentTop - 8 && timeline.y < height,
            reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        prepareFeedbackPorts(width: width, height: height, at: now, available: available)
    }
    func suspendInteractivePorts() {
        suspendFeedbackAndInputPorts()
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        hostLifecycle.suspend(at: now)
        state.ghostText.advance(at: now, visible: false, reducedMotion: reduced)
        state.suggestedEdit.advance(at: now, visible: false, reducedMotion: reduced)
        state.tagsOverTime.prepare(
            width: max(0, UILibrary.contentWidth(surface.bounds.width) - UILibrary.inset * 2 - 40),
            at: now,
            visible: false, reducedMotion: reduced, coarse: false)
        state.timelineViews.prepare(
            in: timelineBody(), at: now, visible: false, reducedMotion: reduced)
    }
    func timelineBody() -> Rect {
        withGalleryLayout {
            UILibrary.timelineViewsBody(width: surface.bounds.width, scroll: offset)
        }
    }
    func handleTimelineViews(_ hit: HitRegion) -> Bool {
        guard hit.value.hasPrefix(UILibraryTimelineViews.id + "."), state.timelineViews.available
        else { return false }
        let effect = state.timelineViews.action(
            hit.value, in: timelineBody(), at: ProcessInfo.processInfo.systemUptime)
        state.focusedValue = state.timelineViews.focusTarget(after: hit.value)
        if effect != .none { postAccessibilityAnnouncement(state.timelineViews.feedback) }
        window?.makeFirstResponder(surface)
        invalidate()
        return true
    }
    func navigateTimelineViews(_ event: NSEvent) -> Bool {
        guard !state.drawerOpen, !drawerPresented, state.timelineViews.available,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            (window?.firstResponder as? NSTextView)?.isEditable != true,
            let focus = state.focusedValue,
            focus.hasPrefix(UILibraryTimelineViews.id + ".")
        else { return false }
        let keys: [UInt16: UITimelineLink.Key] = [
            123: .left, 124: .right, 125: .down, 126: .up, 115: .home, 119: .end, 36: .enter,
            76: .enter, 49: .enter,
            53: .escape,
        ]
        guard let key = keys[event.keyCode] else { return false }
        let actionPrefixes = [
            ".journal.edit.", ".journal.delete.", ".linked.journal.edit.",
            ".linked.journal.delete.",
        ]
        let isAction =
            focus == UILibraryTimelineViews.id + ".undo"
            || actionPrefixes.contains { focus.hasPrefix(UILibraryTimelineViews.id + $0) }
        if isAction, key != .enter { return false }
        if isAction, key == .enter {
            return handleTimelineViews(HitRegion(Rect(0, 0, 0, 0), .choose, focus))
        }
        let effect = state.timelineViews.key(key, focused: focus, in: timelineBody())
        if focus.hasPrefix(UILibraryTimelineViews.id + ".tab.") {
            state.focusedValue = state.timelineViews.selectedTabID
        }
        if effect != .none { postAccessibilityAnnouncement(state.timelineViews.feedback) }
        invalidate()
        return true
    }
    func hoverTimelineViews(_ point: CGPoint?) {
        let before = state.timelineViews.link.activeID
        if let point, state.timelineViews.available {
            state.timelineViews.hover(
                surface.displayedHit(at: point)?.value, x: point.x, y: point.y)
        } else {
            state.timelineViews.pointerLeave()
        }
        if before != state.timelineViews.link.activeID { invalidate() }
    }
    func scrollTimelineViews(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard state.timelineViews.available, !state.drawerOpen, !drawerPresented,
            event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
            point.y >= UILibrary.contentTop - 8,
            abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
        else { return false }
        let delta = -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20)
        let remainder = state.timelineViews.scroll(
            by: delta, atX: point.x, y: point.y, in: timelineBody())
        guard remainder != delta else { return false }
        scrollRemainder(remainder)
        invalidate()
        return true
    }
    func tagsBody() -> Rect {
        UILibrary.tagsOverTimeBody(
            width: surface.bounds.width, scroll: offset, state: state,
            at: ProcessInfo.processInfo.systemUptime)
    }
    func tagsWidthSlider() -> UISliderLayout {
        let body = tagsBody()
        let chart = state.tagsOverTime.geometry(in: body).chart
        return UISliderLayout(
            in: Rect(body.x + 60, chart.y - 46, max(0, min(320, body.width) - 100), 36))
    }
}
