import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func moveFocus(backward: Bool) {
        withGalleryLayout { moveGalleryFocus(backward: backward) }
    }
    func moveGalleryFocus(backward: Bool) {
        if mediaHost.tab(backward: backward) { return }
        if overlayHost.tab(backward: backward) { return }
        if moveCookieFocus(backward: backward) { return }
        let taskStops =
            state.tasks.items.flatMap { ["tasks.toggle." + $0.id, "tasks.remove." + $0.id] } + [
                "tasks.input", "tasks.add",
            ]
        if let focus = state.focusedValue, let index = taskStops.firstIndex(of: focus) {
            let next = index + (backward ? -1 : 1)
            if taskStops.indices.contains(next) {
                state.focusedValue = taskStops[next]
                if next < state.tasks.items.count * 2 {
                    let y = Double(next / 2) * 38
                    let h = taskLayout().rows.height
                    state.taskScroll = state.tasks.scroll(
                        min(y, max(state.taskScroll, y + 32 - h)), height: h)
                }
                if taskStops[next] == "tasks.input" {
                    taskInput.focus()
                } else {
                    window?.makeFirstResponder(surface)
                }
                invalidate()
                return
            }
        }

        let collaborationCandidates = state.pagePorts.navigationCandidates(
            hits: state.overlayPorts.tour.navigationCandidates(
                hits: state.collaborationPorts.inbox.navigationCandidates(hits: frame().hits)))
        let layoutCandidates = layoutHost.navigationCandidates(hits: collaborationCandidates)
        let mapRunCandidates = mapRunHost.navigationCandidates(hits: layoutCandidates)
        let mediaCandidates = mediaHost.navigationCandidates(
            hits: compositeHost.navigationCandidates(
                hits: dataHost.navigationCandidates(hits: mapRunCandidates)))
        // Plots retain one native keyboard stop. Visible tag children remain
        // available to accessibility and pointer inspection through their IDs.
        let timelineCandidates = state.timelineViews.navigationCandidates(hits: mediaCandidates)
        let tabCandidates = state.diagramPorts.navigationCandidates(
            state.datePorts.navigationCandidates(
                state.advancedTabs.navigationCandidates(
                    hits: state.codeTabs.navigationCandidates(
                        state.showcasePorts.navigationCandidates(
                            state.containerPorts.navigationCandidates(timelineCandidates))))))
        let navigationHits = UILibrary.formPortNavigation(
            UICompositeNavigation.collapsing(
                state.formWorkflows.navigationCandidates(tabCandidates),
                stops: state.toolbar.navigationStops()),
            async: state.asyncOptions, emoji: state.emojiPicker)
        var hits = UIDocumentControls.navigation(
            navigationHits.filter {
                ($0.accessibility.hidden != true || hierarchyInputs[$0.value] != nil
                    || isFormNativeID($0.value)
                    || formWorkflowHost.nativeInputIDs.contains($0.keyboardID ?? $0.value)
                    || containerHost.nativeInputIDs.contains($0.keyboardID ?? $0.value)
                    || UILibraryCompositeInputRouting.nativeKeyboardAnchor(
                        $0, nativeInputs: compositeHost.nativeInputIDs)
                    || [
                        "permission.request.subject", "permission.request.message",
                        "ghost.text.input",
                    ].contains(
                        $0.value))
                    && $0.accessibility.role != .staticText && $0.accessibility.role != .row
                    && $0.action != .feedbackStatus
                    && (![HitRegion.AccessibilityRole.radio, .tab].contains(
                        $0.accessibility.role ?? .button)
                        || $0.accessibility.checked == true
                        || (state.rating == 0 && $0.value == "input.rating.1"))
            })
        // Consent scroll clips pointer regions, while its nonmodal keyboard
        // sequence includes every control and reveals the selected destination.
        if state.cookieConsent.consent.open {
            let group = hits.filter { $0.value.hasPrefix("feedback.cookie.") }
            if let first = hits.firstIndex(where: { $0.value.hasPrefix("feedback.cookie.") }) {
                hits.removeAll { $0.value.hasPrefix("feedback.cookie.") }
                let ordered = state.cookieConsent.consent.focusOrder.map { suffix in
                    group.first(where: { $0.value == "feedback.cookie." + suffix })
                        ?? HitRegion(
                            UILibrary.cookieConsentBody(
                                width: surface.bounds.width, scroll: offset), .choose,
                            "feedback.cookie." + suffix)
                }
                hits.insert(contentsOf: ordered, at: min(first, hits.count))
            }
        }
        hits = hits.filter { hit in
            if let input = formInput(for: hit.value) { return !input.field.isHidden }
            if hit.value == "graphs.git.search" { return rowHost.usesNativeSearch }
            if hit.value == "ghost.text.input" { return !ghostInput.field.isHidden }
            if hit.value == "permission.request.subject" {
                return !permissionSubject.field.isHidden
            }
            if hit.value == "permission.request.message" {
                return !permissionMessage.scroll.isHidden
            }
            guard hit.value.hasPrefix("compact."), !hit.value.hasPrefix("compact.update.") else {
                return true
            }
            let parts = hit.value.split(separator: ".").map(String.init)
            guard parts.count == 3, let index = Int(parts[2]) else { return false }
            let id = "compact." + parts[1]
            let focusIndex = state.focusedValue.flatMap {
                $0.hasPrefix(id + ".") ? Int($0.split(separator: ".").last ?? "") : nil
            }
            return index
                == (state.compactSelection[id] ?? focusIndex ?? (parts[1] == "spark" ? 11 : 0))
        }
        if let message = hits.firstIndex(where: { $0.value == "profile.message" }),
            hits.contains(where: { $0.value == "profile.trigger" })
        {
            let item = hits.remove(at: message)
            if let trigger = hits.firstIndex(where: { $0.value == "profile.trigger" }) {
                hits.insert(item, at: trigger + 1)
            }
        }
        guard !hits.isEmpty else { return }
        let focus =
            formWorkflowHost.navigationAnchor ?? mediaHost.navigationAnchor ?? compositeHost
            .navigationAnchor
            ?? dataHost.navigationAnchor ?? layoutHost.navigationAnchor ?? state.focusedValue
        let currentID =
            focus?.hasPrefix("library.nav") == true
            ? "library.nav"
            : (focus?.hasPrefix("example.nav") == true ? "example.nav" : formKeyboardAnchor(focus))
        let current = hits.firstIndex(where: { ($0.keyboardID ?? $0.value) == currentID })
        let next: Int
        if focus == "signature.pad.canvas",
            let toolbar = hits.firstIndex(where: {
                ["signature.pad.undo", "signature.pad.clear", "signature.pad.confirm"].contains(
                    $0.value)
            })
        {
            // The static drawing canvas supplies a traversal anchor without
            // becoming a fake keyboard control or accessibility button.
            next = backward ? (toolbar + hits.count - 1) % hits.count : toolbar
        } else {
            next =
                current.map { ($0 + (backward ? hits.count - 1 : 1)) % hits.count }
                ?? (backward ? hits.count - 1 : 0)
        }
        let targetID = hits[next].keyboardID ?? hits[next].value
        guard formWorkflowHost.prepareForAction(toward: targetID),
            containerHost.prepareForAction(toward: targetID)
        else { return }
        if let previous = state.focusedValue, previous.hasPrefix("more."),
            !previous.hasPrefix("more.update.")
        {
            state.moreSelected[previous] = nil
        }
        if ghostInput.focused, hits[next].value != "ghost.text.input" {
            window?.makeFirstResponder(surface)
        }
        if let previous = state.focusedValue,
            collaborationHost.nativeInputIDs.union(pagesHost.nativeInputIDs).union(
                layoutHost.nativeInputIDs
            ).union(
                dataHost.nativeInputIDs
            ).union(compositeHost.nativeInputIDs).contains(previous),
            previous != (hits[next].keyboardID ?? hits[next].value)
        {
            window?.makeFirstResponder(surface)
        }
        if UILibraryFormWorkflowsState.owns(targetID) {
            leaveFormNativeFocus(toward: targetID, at: ProcessInfo.processInfo.systemUptime)
            _ = containerHost.focus(targetID)
            _ = showcaseHost.focus(targetID)
            _ = compositeHost.focus(targetID)
            _ = dataHost.focus(targetID)
            _ = mediaHost.focus(targetID)
            _ = layoutHost.focus(targetID)
            _ = formWorkflowHost.focus(targetID)
            invalidate()
            return
        }
        _ = formWorkflowHost.focus(targetID)
        if !UILibraryContainerPortsState.owns(targetID) { _ = containerHost.focus(targetID) }
        if UILibraryCompositePortsState.owns(targetID) {
            leaveFormNativeFocus(toward: targetID, at: ProcessInfo.processInfo.systemUptime)
            _ = layoutHost.focus(targetID)
            _ = mediaHost.focus(targetID)
            _ = dataHost.focus(targetID)
            _ = compositeHost.focus(targetID)
            invalidate()
            return
        }
        _ = compositeHost.focus(targetID)  // genuine departure cancels pending composite entry
        if UILibraryDataPortsState.owns(targetID) {
            leaveFormNativeFocus(toward: targetID, at: ProcessInfo.processInfo.systemUptime)
            _ = layoutHost.focus(targetID)
            _ = mediaHost.focus(targetID)
            _ = dataHost.focus(targetID)
            invalidate()
            return
        }
        _ = dataHost.focus(targetID)  // explicit departure cancels pending Data focus
        if UILibraryMediaPortsState.owns(targetID) {
            leaveFormNativeFocus(toward: targetID, at: ProcessInfo.processInfo.systemUptime)
            _ = layoutHost.focus(targetID)  // cancel another owner's pending anchor
            _ = mediaHost.focus(targetID)  // publishes only actual responder acceptance
            invalidate()
            return
        }
        _ = mediaHost.focus(targetID)  // explicit departure cancels a pending Media request
        if UILibraryLayoutPortsState.owns(targetID) {
            leaveFormNativeFocus(toward: targetID, at: ProcessInfo.processInfo.systemUptime)
            // The host publishes only actual responder acceptance. A pending
            // native placement remains its navigation anchor until accepted.
            _ = layoutHost.focus(targetID)
            invalidate()
            return
        }
        // An explicit departure cancels a pending Layout request before any
        // other owner changes the actual responder or published focus identity.
        _ = layoutHost.focus(targetID)
        if UILibraryShowcasePortsState.owns(targetID) {
            leaveFormNativeFocus(toward: targetID, at: ProcessInfo.processInfo.systemUptime)
            _ = showcaseHost.focus(targetID)
            invalidate()
            return
        }
        _ = showcaseHost.focus(targetID)
        if UILibraryContainerPortsState.owns(targetID) {
            leaveFormNativeFocus(toward: targetID, at: ProcessInfo.processInfo.systemUptime)
            _ = containerHost.focus(targetID)
            invalidate()
            return
        }
        _ = containerHost.focus(targetID)
        if state.codeTabs.model.label(forTabID: hits[next].value, id: UILibraryCodeTabsState.id)
            != nil,
            window?.makeFirstResponder(surface) == true
        {
            _ = state.codeTabs.model.focusNavigationTarget(
                hits[next].value, id: UILibraryCodeTabsState.id,
                at: ProcessInfo.processInfo.systemUptime)
        }
        state.toolbar.focusNavigationTarget(hits[next].value)
        state.advancedTabs.focusNavigationTarget(
            hits[next].value, at: ProcessInfo.processInfo.systemUptime)
        state.focusedValue =
            hits[next].value.hasPrefix("graphs.") && hits[next].value.contains(".row.")
            ? hits[next].value : (hits[next].keyboardID ?? hits[next].value)
        leaveFormNativeFocus(toward: hits[next].value, at: ProcessInfo.processInfo.systemUptime)
        focusFormTarget(
            hits[next].keyboardID ?? hits[next].value, at: ProcessInfo.processInfo.systemUptime)
        _ = dateHost.focus(hits[next].keyboardID ?? hits[next].value)
        if !overlayHost.focus(hits[next].keyboardID ?? hits[next].value),
            !pagesHost.focus(hits[next].keyboardID ?? hits[next].value),
            !mapRunHost.focus(
                hits[next].keyboardID ?? hits[next].value, at: ProcessInfo.processInfo.systemUptime),
            !collaborationHost.focus(hits[next].keyboardID ?? hits[next].value),
            !rowHost.focus(hits[next].value)
        {
            diagramHost.focus(
                hits[next].keyboardID ?? hits[next].value, at: ProcessInfo.processInfo.systemUptime)
        }
        if state.linksAsButtons.open, !isLinkMenuFocus(state.focusedValue) {
            state.linksAsButtons.setOpen(false, at: ProcessInfo.processInfo.systemUptime)
        }
        revealCookieFocus()
        if [
            "more.bubble", "more.bars", "more.calendar", "more.waterfall", "more.radar",
            "more.funnel", "more.bullet",
            "more.stacked", "more.histogram", "more.candles",
        ].contains(hits[next].value) {
            let id = hits[next].value
            state.moreSelected[id] =
                id == "more.calendar"
                ? 25
                : (id == "more.bubble"
                    ? UIBubbleChart.order(
                        UIBubbleChart.points(
                            UILibrary.bubblePoints(updated: state.moreUpdated.contains("bubble")))
                    ).first : 0)
        }
        if hits[next].value == "ghost.text.input" { ghostInput.focus() }
        if hits[next].value == "permission.request.subject" { permissionSubject.focus() }
        if hits[next].value == "permission.request.message" {
            window?.makeFirstResponder(permissionMessage.textView)
        }
        if let input = hierarchyInputs[hits[next].value] { input.focus() }
        if ["hierarchy.files", "hierarchy.json"].contains(hits[next].value) {
            revealHierarchy(hits[next].value == "hierarchy.json")
            window?.makeFirstResponder(surface)
        }
        if hits[next].value == "tasks.input" { taskInput.focus() }
        if hits[next].value == "email" { window?.makeFirstResponder(email) }
        if hits[next].value == "objective" { window?.makeFirstResponder(objective.textView) }
        if hits[next].action == .editTags { tagsInput.focus() }
        if hits[next].action == .editCode, let index = Int(hits[next].value) {
            codeInput.focus(index)
        }
        if hits[next].action == .editSecret { secretInput.focus() }
        if hits[next].action == .editColor { colorInput.focus() }
        if hits[next].action == .editPhone { phoneInput.focus() }
        if hits[next].action == .editCurrency { currencyInput.focus() }
        invalidate()
    }
    /// All static gallery helpers inherit this window's immutable height snapshot.
    func withGalleryLayout<T>(
        measure: Bool = true, freezeGeometry: Bool = false, _ body: () -> T
    ) -> T {
        if measure, !hasMeasuredRenderInputs, UILibrary.galleryComponentHeights == nil {
            hostLifecycle.measure(
                width: surface.bounds.width, height: surface.bounds.height,
                at: galleryRenderTime ?? ProcessInfo.processInfo.systemUptime)
            prepareCodeTabs(
                width: surface.bounds.width, height: surface.bounds.height,
                at: galleryRenderTime ?? ProcessInfo.processInfo.systemUptime)
        }
        let upgradeHeight =
            UILibrary.galleryUpgradeHeight ?? UILibrary.upgradePromptCardHeight(state: state)
        func geometry() -> T {
            let width = surface.bounds.width
            if freezeGeometry { return UILibrary.withFrozenGalleryGeometry(width: width, perform: body) }
            return UILibrary.withGalleryGeometry(width: width, perform: body)
        }
        func scoped() -> T {
            UILibrary.withUpgradeHeight(upgradeHeight) {
                if UILibrary.galleryTagsHeight != nil { return geometry() }
                let height = state.tagsOverTime.height(
                    at: galleryRenderTime ?? ProcessInfo.processInfo.systemUptime)
                return height > 0
                    ? UILibrary.withTagsHeight(104 + height, perform: geometry) : geometry()
            }
        }
        func navigation() -> T {
            guard UILibrary.galleryNavigationHeights == nil else { return scoped() }
            let heights = UILibrary.navigationCardHeights(state: state)
            return UILibrary.$galleryNavigationHeights.withValue(heights, operation: scoped)
        }
        return UILibrary.withGalleryGeometryCache(galleryGeometryCache) {
            guard UILibrary.galleryComponentHeights == nil else { return navigation() }
            // The layout scope needs the heights alone. Holding a snapshot
            // of the whole catalog here forces copy-on-write in each owner
            // that prepares its state during the frame.
            let heights = UILibrary.componentCardHeights(state: state)
            return UILibrary.$galleryComponentHeights.withValue(heights, operation: navigation)
        }
    }
}
