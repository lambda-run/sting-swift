import StingAppKit
import AppKit
@testable import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func formViewport(width: Double, height: Double) -> Rect {
        Rect(0, UILibrary.contentTop - 8, width, max(0, height - UILibrary.contentTop + 8))
    }
    func isFormNativeID(_ id: String) -> Bool {
        formInput(for: id) != nil || dateHost.isNativeID(id) || id == "graphs.git.search"
            || id == "chat.inbox.search"
            || id == "chat.inbox.composer"
            || (id.hasPrefix("collab.comments.thread.") && id.hasSuffix(".input"))
    }
    func formInput(for id: String) -> NativeTextInput? {
        if id == "forms.emoji.input" { return emojiInput }
        if id == "forms.emoji.picker.search" { return emojiSearch }
        return AsyncOwner.allCases.first { UILibraryAsyncOptionsState.id($0) + ".input" == id }
            .flatMap {
                asyncInputs[$0]
            }
    }
    func formKeyboardAnchor(_ id: String?) -> String? {
        if let id, let range = id.range(of: ".row."), id.hasPrefix("graphs.") {
            return String(id[..<range.lowerBound]) + ".rows"
        }
        guard let id, let focus = state.emojiPicker.picker.focus(for: id) else { return id }
        switch focus {
        case .search: return id
        case .category: return "forms.emoji.picker.categories"
        case .cell(let grid, _): return "forms.emoji.picker." + (grid == .main ? "grid" : "recent")
        }
    }
    func configureFormInputs() {
        formPopupOcclusion = UILibraryPopupOcclusion(in: surface)
        for owner in AsyncOwner.allCases {
            let label = owner == .city ? "City" : (owner == .product ? "Product" : "Reviewers")
            let placeholder =
                owner == .city
                ? "Search cities" : (owner == .product ? "Search 10,000 products" : "Search people")
            let input = NativeTextInput(
                in: surface, id: UILibraryAsyncOptionsState.id(owner) + ".input", label: label,
                placeholder: placeholder, value: state.asyncOptions.model(owner).text)
            asyncInputs[owner] = input
            input.changed = { [weak self, weak input] in
                guard let self, let input, !self.formNativeTransaction, !self.placingFormInputs
                else { return }
                self.state.asyncOptions.input(
                    input.text, owner: owner, isComposing: input.isComposing,
                    at: ProcessInfo.processInfo.systemUptime)
                self.invalidate()
            }
            input.focusChanged = { [weak self, weak input] focused in
                guard let self, let input, !self.formNativeTransaction, !self.placingFormInputs
                else { return }
                let id = UILibraryAsyncOptionsState.id(owner) + ".input"
                let now = ProcessInfo.processInfo.systemUptime
                if focused {
                    self.state.focusedValue = id
                    self.state.asyncOptions.focus(owner, at: now)
                } else {
                    // Pointer/AX Retry and chip actions remain in this composite.
                    let target = self.state.focusedValue ?? ""
                    if target != UILibraryAsyncOptionsState.id(owner) + ".retry"
                        && !target.hasPrefix(UILibraryAsyncOptionsState.id(owner) + ".remove.")
                    {
                        self.state.asyncOptions.blur(owner, at: now)
                    }
                    if target == id { self.state.focusedValue = nil }
                    input.synchronize(self.state.asyncOptions.model(owner).text)
                }
                self.invalidate()
            }
            input.command = { [weak self] selector in
                self?.asyncFormCommand(selector, owner: owner) ?? false
            }
        }
        emojiInput = NativeTextInput(
            in: surface, id: "forms.emoji.input", label: state.emojiPicker.placeholder,
            placeholder: state.emojiPicker.placeholder)
        emojiSearch = NativeTextInput(
            in: surface, id: "forms.emoji.picker.search", label: "Search emoji",
            placeholder: "Search emoji")
        emojiInput.changed = { [weak self] in
            guard let self, !self.formNativeTransaction, !self.placingFormInputs else { return }
            self.synchronizeEmojiDraft(at: ProcessInfo.processInfo.systemUptime)
            self.invalidate()
        }
        emojiInput.selectionChanged = { [weak self] in
            guard let self, !self.formNativeTransaction, !self.placingFormInputs else { return }
            self.synchronizeEmojiDraft(at: ProcessInfo.processInfo.systemUptime)
        }
        emojiSearch.changed = { [weak self] in
            guard let self, !self.formNativeTransaction, !self.placingFormInputs else { return }
            self.state.emojiPicker.updateSearch(
                self.emojiSearch.text, isComposing: self.emojiSearch.isComposing,
                at: ProcessInfo.processInfo.systemUptime)
            self.invalidate()
        }
        // An IME may commit unchanged UTF-16 text while clearing marked state.
        emojiSearch.selectionChanged = emojiSearch.changed
        emojiInput.focusChanged = { [weak self] focused in
            guard let self, !self.formNativeTransaction, !self.placingFormInputs else { return }
            self.synchronizeEmojiDraft(at: ProcessInfo.processInfo.systemUptime)
            if focused {
                self.state.focusedValue = "forms.emoji.input"
                self.state.emojiPicker.clearPickerFocus()
            } else if self.state.focusedValue == "forms.emoji.input" {
                self.state.focusedValue = nil
            }
            self.invalidate()
        }
        emojiSearch.focusChanged = { [weak self] focused in
            guard let self, !self.formNativeTransaction, !self.placingFormInputs else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if focused {
                self.state.focusedValue = "forms.emoji.picker.search"
                _ = self.state.emojiPicker.focusPicker(.search, at: now)
            } else {
                self.state.emojiPicker.updateSearch(
                    self.emojiSearch.text, isComposing: self.emojiSearch.isComposing, at: now)
                self.state.emojiPicker.clearPickerFocus()
                if self.state.focusedValue == "forms.emoji.picker.search" {
                    self.state.focusedValue = nil
                }
            }
            self.invalidate()
        }
        emojiInput.command = { [weak self] selector in
            self?.emojiFormCommand(selector, search: false) ?? false
        }
        emojiSearch.command = { [weak self] selector in
            self?.emojiFormCommand(selector, search: true) ?? false
        }
        // Native text subviews receive their clicks directly, bypassing Surface's
        // mouse callback. Observe only real local clicks in this catalog window.
        formInputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) {
            [weak self] event in
            guard let self, event.window === self.window, !self.closed else { return event }
            if event.type == .keyDown {
                self.monitoredHostKey = nil
                // Surface receives its event through keyAction/navigateGallery.
                guard self.window?.firstResponder !== self.surface else { return event }
                let handled = self.withGalleryLayout {
                    self.routeGalleryHostKey(event, scope: .monitor)
                }
                if handled { self.monitoredHostKey = nil }
                return handled ? nil : event
            }
            self.surface.flushDeferredScrollFrame()
            if self.mediaHost.isModal || self.containerHost.isModal {
                // The existing canvas shield redirects genuine input away from
                // every native editor, without clearing its text or marked text.
                self.updateFormPopupOcclusion(
                    width: self.surface.bounds.width, height: self.surface.bounds.height)
                return event
            }
            if self.formWorkflowOwnerAvailable {
                let accepted = self.withGalleryLayout {
                    let point = self.surface.convert(event.locationInWindow, from: nil)
                    let hit = self.surface.displayedHit(at: point)
                    let target = hit.map { $0.keyboardID ?? $0.value }
                    return self.formWorkflowHost.prepareForAction(toward: target)
                        && self.containerHost.prepareForAction(toward: target)
                }
                if !accepted { return nil }
            }
            if self.formWorkflowOwnerAvailable,
                self.containerHost.pointerDown(
                    event,
                    hit: self.surface.displayedHit(
                        at: self.surface.convert(event.locationInWindow, from: nil)))
            {
                return nil
            }
            let consumed = self.withGalleryLayout {
                self.overlayHost.pointerDown(
                    event,
                    hit: self.surface.displayedHit(
                        at: self.surface.convert(event.locationInWindow, from: nil)))
            }
            if consumed { return nil }
            if !self.overlayHost.isModal, !self.rowHost.isModal, !self.state.drawerOpen,
                !self.drawerPresented
            {
                let consumed = self.withGalleryLayout {
                    let point = self.surface.convert(event.locationInWindow, from: nil)
                    return self.compositeHost.pointerDown(
                        event, hit: self.surface.displayedHit(at: point), at: point)
                }
                if consumed { return nil }
            }
            if !self.overlayHost.isModal { self.withGalleryLayout { self.formPointerDown(event) } }
            return event
        }
    }
    func synchronizeEmojiDraft(at now: Double) {
        state.emojiPicker.update(
            text: emojiInput.text, selection: emojiInput.selection,
            isComposing: emojiInput.isComposing, at: now)
    }
    func prepareFormPorts(
        width: Double, height: Double, at now: Double, available: Bool
    ) {
        formOwnerAvailable = available
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let viewport = formViewport(width: width, height: height)
        state.datePorts.measure(
            .init(
                fullWidth: UILibrary.componentFullBodyWidth(width: width),
                columnWidth: UILibrary.columnBodyWidth(width: width),
                viewport: viewport,
                at: now,
                reducedMotion: reduced))
        func readable(_ r: Rect) -> Bool {
            available && r.height > 0 && r.y + r.height > viewport.y && r.y < height
        }
        let (combo, multiple) = withGalleryLayout {
            (UILibrary.card(118, width: width, scroll: offset),
                UILibrary.card(119, width: width, scroll: offset))
        }
        state.asyncOptions.prepare(
            width: max(0, combo.width - 40), viewportWidth: width, viewportHeight: viewport.height,
            at: now,
            comboVisible: readable(combo), multipleVisible: readable(multiple),
            reducedMotion: reduced)
        if !available {
            state.asyncOptions.dismiss(at: now)
            pendingAsyncFocus = nil
            pendingEmojiFocus = nil
            asyncRevealedOwner = nil
        }
        withGalleryLayout {
            state.datePorts.prepare(
                .init(
                    bodies: UILibrary.datePortBodies(width: width, scroll: offset),
                    viewport: viewport,
                    at: now,
                    available: available,
                    reducedMotion: reduced))
            let body = UILibrary.emojiPickerBody(width: width, scroll: offset)
            emojiPopup = UILibrary.prepareEmojiPicker(
                &state.emojiPicker, in: body, viewport: viewport, at: now, visible: readable(body),
                ownerAvailable: available, reducedMotion: reduced)
            if available, let owner = state.asyncOptions.popupOwner {
                if asyncRevealedOwner != owner,
                    let popup = state.asyncOptions.popupGeometry(
                        combo: UILibrary.asyncComboBody(width: width, scroll: offset),
                        multiple: UILibrary.asyncMultipleBody(width: width, scroll: offset),
                        viewport: viewport)
                {
                    asyncRevealedOwner = owner
                    scrollRemainder(popup.requiredPageReveal)
                }
            } else {
                asyncRevealedOwner = nil
            }
            if available, let popup = emojiPopup, popup.needsPageReveal {
                state.emojiPicker.acknowledgePageReveal()
                scrollRemainder(max(0, popup.bounds.y + popup.bounds.height - (height - 8)))
            }
            // Reuse the captured clock and source-chosen side after page reveal.
            if let layout = state.emojiPicker.layout(
                in: UILibrary.emojiPickerBody(width: width, scroll: offset))
            {
                emojiPopup = state.emojiPicker.popup(anchor: layout.field, viewport: viewport)
            }
        }
        for owner in AsyncOwner.allCases {
            let model = state.asyncOptions.model(owner)
            let key = UILibraryAsyncOptionsState.id(owner)
            if formAnnouncements[key] != model.announcement {
                formAnnouncements[key] = model.announcement
                if available, model.open, !model.announcement.isEmpty {
                    postAccessibilityAnnouncement(model.announcement)
                }
            }
        }
        let announcement = state.emojiPicker.picker.announcement
        if formAnnouncements["emoji"] != announcement {
            formAnnouncements["emoji"] = announcement
            if available, state.emojiPicker.isOpen, !announcement.isEmpty {
                postAccessibilityAnnouncement(announcement)
            }
        }
    }
    func placeFormInputs(width: Double, height: Double) {
        placingFormInputs = true
        defer { placingFormInputs = false }
        let viewport = formViewport(width: width, height: height)
        let ink = playgroundAppearance.resolve(
            .text,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        func hidden(_ r: Rect) -> Bool {
            !formOwnerAvailable || r.width <= 0 || r.y < viewport.y || r.y + r.height > height
        }
        let combo = UILibrary.asyncComboBody(width: width, scroll: offset)
        let multiple = UILibrary.asyncMultipleBody(width: width, scroll: offset)
        for owner in AsyncOwner.allCases {
            guard let input = asyncInputs[owner],
                let p = state.asyncOptions.inputPresentation(
                    owner, combo: combo, multiple: multiple)
            else { continue }
            let model = state.asyncOptions.model(owner)
            let placeholder =
                owner == .city
                ? "Search cities"
                : (owner == .product
                    ? "Search 10,000 products" : (model.selection.isEmpty ? "Search people" : ""))
            input.synchronize(model.text, placeholder: placeholder)
            input.field.isEnabled = !model.disabled
            input.field.isEditable = !model.readOnly
            let wasFocused = input.focused
            input.place(p.editor, font: p.fontSize, ink: ink, hidden: hidden(p.hit))
            if wasFocused, !input.focused { reconcileResignedFormInput(input) }
            if pendingAsyncFocus == owner, !input.field.isHidden {
                input.focus()
                if input.focused {
                    pendingAsyncFocus = nil
                    state.focusedValue = UILibraryAsyncOptionsState.id(owner) + ".input"
                }
            }
        }
        if let layout = state.emojiPicker.layout(
            in: UILibrary.emojiPickerBody(width: width, scroll: offset))
        {
            emojiInput.synchronize(state.emojiPicker.text, selection: state.emojiPicker.selection)
            let wasFocused = emojiInput.focused
            emojiInput.place(layout.editor, font: 13, ink: ink, hidden: hidden(layout.field))
            if wasFocused, !emojiInput.focused { reconcileResignedFormInput(emojiInput) }
            emojiPopup = state.emojiPicker.popup(anchor: layout.field, viewport: viewport)
        }
        let search = emojiPopup?.searchEditor ?? Rect(0, 0, 0, 0)
        emojiSearch.synchronize(state.emojiPicker.picker.query)
        let searchWasFocused = emojiSearch.focused
        emojiSearch.place(
            search, font: emojiPopup?.searchFontSize ?? 13, alpha: emojiPopup?.opacity ?? 0,
            ink: ink,
            hidden: !state.emojiPicker.isOpen || hidden(search))
        if searchWasFocused, !emojiSearch.focused { reconcileResignedFormInput(emojiSearch) }
        if let target = pendingEmojiFocus {
            switch target {
            case .editor:
                if !emojiInput.field.isHidden {
                    emojiInput.focus()
                    if emojiInput.focused {
                        pendingEmojiFocus = nil
                        state.focusedValue = UILibrary.emojiPickerFocusID(target)
                    }
                }
            case .picker(.search):
                if !emojiSearch.field.isHidden {
                    emojiSearch.focus()
                    if emojiSearch.focused {
                        pendingEmojiFocus = nil
                        state.focusedValue = UILibrary.emojiPickerFocusID(target)
                    }
                }
            default:
                if window?.makeFirstResponder(surface) == true, window?.firstResponder === surface {
                    pendingEmojiFocus = nil
                    if case .picker = target {} else { state.emojiPicker.clearPickerFocus() }
                    state.focusedValue = UILibrary.emojiPickerFocusID(target)
                }
            }
        }
    }
    func suspendFormPorts(at now: Double, reducedMotion: Bool) {
        dateHost?.dismiss(ownerUnavailable: true)
        formOwnerAvailable = false
        pendingAsyncFocus = nil
        pendingEmojiFocus = nil
        asyncRevealedOwner = nil
        emojiPopup = nil
        formPopupOcclusion?.remove()
        state.asyncOptions.dismiss(at: now)
        state.asyncOptions.advance(
            at: now, comboVisible: false, multipleVisible: false, reducedMotion: reducedMotion)
        _ = state.emojiPicker.dismiss(.ownerUnavailable, at: now)
        placingFormInputs = true
        defer { placingFormInputs = false }
        let ink = playgroundAppearance.resolve(
            .text,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        for input in Array(asyncInputs.values) + [emojiInput, emojiSearch].compactMap({ $0 }) {
            let wasFocused = input.focused
            input.place(Rect(0, 0, 0, 0), font: 13, ink: ink, hidden: true)
            if wasFocused, !input.focused { reconcileResignedFormInput(input) }
        }
    }
    func reconcileResignedFormInput(_ input: NativeTextInput) {
        let now = ProcessInfo.processInfo.systemUptime
        if input === emojiInput {
            synchronizeEmojiDraft(at: now)
        } else if input === emojiSearch {
            state.emojiPicker.updateSearch(input.text, isComposing: input.isComposing, at: now)
            state.emojiPicker.clearPickerFocus()
        } else if formOwnerAvailable,
            let owner = AsyncOwner.allCases.first(where: { asyncInputs[$0] === input }),
            state.asyncOptions.model(owner).open, state.asyncOptions.model(owner).text != input.text
        {
            // Visibility alone preserves source requests. A native IME commit
            // still updates its query, without inventing blur/cancellation.
            state.asyncOptions.input(
                input.text, owner: owner, isComposing: input.isComposing, at: now)
        }
        if let id = state.focusedValue, formInput(for: id) === input { state.focusedValue = nil }
        invalidate()
    }
    func updateFormPopupOcclusion(width: Double, height: Double) {
        if mediaHost.isModal {
            let all = Rect(0, 0, width, height)
            formPopupOcclusion.update(panels: [all], above: [], blockingPanels: [all])
            return
        }
        if overlayHost.isModal {
            formPopupOcclusion.update(
                panels: [Rect(0, 0, width, height)], above: overlayHost.nativeViews,
                blockingPanels: state.overlayPorts.alert.toastBounds)
            return
        }
        if containerHost.isModal {
            let all = Rect(0, 0, width, height)
            formPopupOcclusion.update(panels: [all], above: [], blockingPanels: [all])
            return
        }
        guard formOwnerAvailable else {
            formPopupOcclusion.remove()
            return
        }
        let viewport = formViewport(width: width, height: height)
        let combo = UILibrary.asyncComboBody(width: width, scroll: offset)
        let multiple = UILibrary.asyncMultipleBody(width: width, scroll: offset)
        var panels: [Rect] = []
        var above: [NSView] = []
        for owner in AsyncOwner.allCases {
            let model = state.asyncOptions.model(owner)
            guard model.mounted, model.panelOpacity > 0.001,
                let g = state.asyncOptions.popupGeometry(
                    owner: owner, combo: combo, multiple: multiple, viewport: viewport)
            else { continue }
            let s = model.panelScale
            let cx = g.panel.x + g.panel.width / 2
            panels.append(
                Rect(
                    cx - g.panel.width * s / 2, g.panel.y + model.panelY, g.panel.width * s,
                    g.panel.height * s
                )
                .clipped(to: viewport))
        }
        if let owner = state.asyncOptions.popupOwner, let field = asyncInputs[owner]?.field {
            above.append(field)
        }
        if let popup = emojiPopup, state.emojiPicker.isPresented, popup.opacity > 0.001 {
            panels.append(
                Rect(
                    popup.bounds.x + popup.bounds.width * (1 - popup.scale) / 2,
                    popup.bounds.y + popup.bounds.height * (1 - popup.scale) / 2 + popup.offsetY,
                    popup.bounds.width * popup.scale, popup.bounds.height * popup.scale
                ).clipped(to: viewport))
            if state.emojiPicker.isOpen { above.append(emojiSearch.field) }
        }
        let dateOcclusion = dateHost.occlusion
        let rowOcclusion = rowHost.occlusion
        let collaborationOcclusion = collaborationHost.occlusion
        panels.append(contentsOf: dateOcclusion.panels)
        above.append(contentsOf: dateOcclusion.above)
        panels.append(contentsOf: rowOcclusion.panels)
        above.append(contentsOf: rowOcclusion.above)
        let pageOcclusion = pagesHost.occlusion
        panels.append(contentsOf: pageOcclusion.panels)
        above.append(contentsOf: pageOcclusion.above)
        panels.append(contentsOf: mapRunOverlayPanels(width: width, height: height))
        panels.append(contentsOf: layoutHost.overlayPanels)
        panels.append(contentsOf: mediaHost.overlayPanels)
        panels.append(contentsOf: dataHost.overlayPanels)
        panels.append(contentsOf: compositeHost.overlayPanels)
        panels.append(contentsOf: formWorkflowHost.overlayPanels)
        above.append(contentsOf: formWorkflowHost.nativeViews.filter { !$0.isHidden })
        panels.append(contentsOf: containerHost.overlayPanels)
        above.append(contentsOf: containerHost.popupNativeViews)
        formPopupOcclusion.update(
            panels: panels, above: above,
            blockingPanels: collaborationOcclusion.panels + overlayHost.overlayPanels
                + state.overlayPorts.alert.toastBounds + mediaHost.overlayPanels
                + dataHost.overlayPanels
                + compositeHost.overlayPanels)
    }
    func formPointerDown(_ event: NSEvent) {
        guard !state.drawerOpen, !drawerPresented else { return }
        let point = surface.convert(event.locationInWindow, from: nil)
        dateHost.pointerDown(event, at: point)
        let hit = surface.displayedHit(at: point)
        diagramHost.pointerDown(hit)
        if !rowHost.isModal {
            pagesHost.pointerDown(at: point, hit: hit)
            collaborationHost.pointerDown(at: point, hit: hit)
        }
        if state.asyncOptions.popupOwner != nil, hit?.value.hasPrefix("forms.async.") != true {
            if asyncInputs.values.contains(where: { $0.focused }) {
                window?.makeFirstResponder(surface)
            }
            state.asyncOptions.dismiss(at: ProcessInfo.processInfo.systemUptime)
            asyncRevealedOwner = nil
            invalidate()
        }
        let body = UILibrary.emojiPickerBody(width: surface.bounds.width, scroll: offset)
        let inside =
            state.emojiPicker.layout(in: body)?.field.contains(point.x, point.y) == true
            || emojiPopup.map { formPopupContains($0, point: point) } == true
        if state.emojiPicker.isOpen, !inside {
            // Resigning naturally commits marked text before model dismissal.
            if emojiInput.focused || emojiSearch.focused { window?.makeFirstResponder(surface) }
            let committedAt = ProcessInfo.processInfo.systemUptime
            synchronizeEmojiDraft(at: committedAt)
            state.emojiPicker.updateSearch(
                emojiSearch.text, isComposing: emojiSearch.isComposing, at: committedAt)
            _ = state.emojiPicker.dismiss(.outside, at: committedAt)
            state.emojiPicker.clearPickerFocus()
            invalidate()
        }
        if hit?.value == "forms.emoji.trigger" {
            state.emojiPicker.setTriggerPressed(true, at: ProcessInfo.processInfo.systemUptime)
            invalidate()
        }
    }
    func formPopupContains(_ popup: UIEmojiInput.Popup, point: CGPoint) -> Bool {
        let p = formPopupPoint(popup, point: point)
        return popup.bounds.contains(p.x, p.y)
    }
    func formPopupPoint(_ popup: UIEmojiInput.Popup, point: CGPoint) -> CGPoint {
        let cx = popup.bounds.x + popup.bounds.width / 2
        let cy = popup.bounds.y + popup.bounds.height / 2
        let s = max(0.001, popup.scale)
        return CGPoint(x: cx + (point.x - cx) / s, y: cy + (point.y - cy - popup.offsetY) / s)
    }
    func revealFormRect(_ rect: Rect) {
        let viewport = formViewport(width: surface.bounds.width, height: surface.bounds.height)
        if rect.y < viewport.y {
            scrollRemainder(rect.y - viewport.y)
        } else if rect.y + rect.height > viewport.y + viewport.height {
            scrollRemainder(rect.y + rect.height - viewport.y - viewport.height)
        }
    }
    func focusFormTarget(_ id: String, at now: Double) {
        if let owner = AsyncOwner.allCases.first(where: {
            UILibraryAsyncOptionsState.id($0) + ".input" == id
        }) {
            state.asyncOptions.focus(owner, at: now)
            pendingAsyncFocus = owner
            if let rect = state.asyncOptions.inputRect(
                owner, combo: UILibrary.asyncComboBody(width: surface.bounds.width, scroll: offset),
                multiple: UILibrary.asyncMultipleBody(width: surface.bounds.width, scroll: offset))
            {
                revealFormRect(rect)
            }
        } else if id == "forms.emoji.input" {
            state.emojiPicker.clearPickerFocus()
            pendingEmojiFocus = .editor
        } else if let target = state.emojiPicker.picker.focus(for: id), state.emojiPicker.isOpen {
            _ = state.emojiPicker.focusPicker(target, at: now)
            pendingEmojiFocus = .picker(target)
        } else {
            state.emojiPicker.clearPickerFocus()
        }
    }
    func leaveFormNativeFocus(toward id: String, at now: Double) {
        for owner in AsyncOwner.allCases where asyncInputs[owner]?.focused == true {
            let prefix = UILibraryAsyncOptionsState.id(owner)
            if id != prefix + ".input" && id != prefix + ".retry"
                && !id.hasPrefix(prefix + ".remove.")
            {
                state.asyncOptions.blur(owner, at: now)
            }
        }
        if let active = (Array(asyncInputs.values) + [emojiInput, emojiSearch].compactMap { $0 })
            .first(where: {
                $0.focused
            }), active !== formInput(for: id)
        {
            formNativeTransaction = true
            window?.makeFirstResponder(surface)
            formNativeTransaction = false
            reconcileResignedFormInput(active)
        }
        if !id.hasPrefix("forms.emoji.picker.") { state.emojiPicker.clearPickerFocus() }
    }
    func handleFormPort(_ hit: HitRegion) -> Bool {
        let id = hit.value
        let now = ProcessInfo.processInfo.systemUptime
        if id.hasPrefix("forms.async.") {
            guard
                let owner = AsyncOwner.allCases.first(where: {
                    id.hasPrefix(UILibraryAsyncOptionsState.id($0) + ".")
                })
            else { return true }
            let prefix = UILibraryAsyncOptionsState.id(owner)
            let suffix = String(id.dropFirst(prefix.count + 1))
            if suffix == "input" || suffix == "focus" {
                focusFormTarget(prefix + ".input", at: now)
            } else if suffix == "fail" {
                state.asyncOptions.toggleFail(owner, at: now)
                state.focusedValue = id
                leaveFormNativeFocus(toward: id, at: now)
                window?.makeFirstResponder(surface)
            } else if suffix == "retry" {
                state.asyncOptions.retry(owner, at: now)
                pendingAsyncFocus = owner
            } else if suffix.hasPrefix("option."), let index = Int(suffix.dropFirst(7)),
                state.asyncOptions.model(owner).open, asyncInputs[owner]?.isComposing != true
            {
                if state.asyncOptions.pick(index, owner: owner, at: now) {
                    pendingAsyncFocus = owner
                }
            } else if owner == .reviewers, suffix.hasPrefix("remove.") {
                state.asyncOptions.remove(String(suffix.dropFirst(7)), at: now)
                pendingAsyncFocus = owner
            }
            invalidate()
            return true
        }
        if id == "forms.emoji.input" {
            pendingEmojiFocus = .editor
            invalidate()
            return true
        }
        if id == "forms.emoji.trigger" {
            synchronizeEmojiDraft(at: now)
            if let focus = state.emojiPicker.setOpen(!state.emojiPicker.isOpen, at: now) {
                pendingEmojiFocus = focus
            } else {
                state.focusedValue = id
                leaveFormNativeFocus(toward: id, at: now)
                window?.makeFirstResponder(surface)
            }
            invalidate()
            return true
        }
        if let reaction = state.emojiPicker.reactions.first(where: {
            id == "forms.emoji.reaction." + UIEmojiInput.reactionID($0.emoji)
        }) {
            state.emojiPicker.unreact(reaction.emoji, at: now)
            state.focusedValue = id
            leaveFormNativeFocus(toward: id, at: now)
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        if let focus = state.emojiPicker.picker.focus(for: id), state.emojiPicker.isOpen {
            if focus == .search {
                pendingEmojiFocus = .picker(.search)
            } else {
                performEmojiEffect(at: now) { $0.activatePicker(focus, at: now) }
            }
            invalidate()
            return true
        }
        return id.hasPrefix("forms.emoji.")
    }
    func asyncFormCommand(_ selector: Selector, owner: AsyncOwner) -> Bool {
        guard let input = asyncInputs[owner], !input.isComposing else { return false }
        let keys: [Selector: UIAsyncOptions.Key] = [
            #selector(NSResponder.moveUp(_:)): .up, #selector(NSResponder.moveDown(_:)): .down,
            #selector(NSResponder.insertNewline(_:)): .enter,
            #selector(NSResponder.cancelOperation(_:)): .escape,
            #selector(NSResponder.deleteBackward(_:)): .backspace,
        ]
        let now = ProcessInfo.processInfo.systemUptime
        if selector == #selector(NSResponder.insertTab(_:))
            || selector == #selector(NSResponder.insertBacktab(_:))
        {
            _ = state.asyncOptions.key(.tab, owner: owner, at: now)
            state.focusedValue = UILibraryAsyncOptionsState.id(owner) + ".input"
            moveFocus(backward: selector == #selector(NSResponder.insertBacktab(_:)))
            invalidate()
            return true
        }
        guard let key = keys[selector] else { return false }
        let handled = state.asyncOptions.key(key, owner: owner, at: now)
        if handled {
            input.synchronize(state.asyncOptions.model(owner).text)
            invalidate()
        }
        return handled
    }
    func emojiFormCommand(_ selector: Selector, search: Bool) -> Bool {
        let input = search ? emojiSearch! : emojiInput!
        guard !input.isComposing else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if selector == #selector(NSResponder.insertTab(_:))
            || selector == #selector(NSResponder.insertBacktab(_:))
        {
            state.focusedValue = search ? "forms.emoji.picker.search" : "forms.emoji.input"
            moveFocus(backward: selector == #selector(NSResponder.insertBacktab(_:)))
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)), state.emojiPicker.isOpen {
            if let target = state.emojiPicker.dismiss(.escape, at: now) {
                pendingEmojiFocus = target
            }
            invalidate()
            return true
        }
        return false  // Genuine search editing, including arrows and Enter.
    }
    func performEmojiEffect(
        at now: Double, _ action: (inout UIEmojiInput) -> UIEmojiInput.Effect?
    ) {
        guard !emojiInput.isComposing, !emojiSearch.isComposing else { return }
        synchronizeEmojiDraft(at: now)
        var candidate = state.emojiPicker
        guard let effect = action(&candidate) else { return }
        switch effect {
        case .focus(let target):
            state.emojiPicker = candidate
            pendingEmojiFocus = target
        case .edit(let edit, let target):
            let selection = state.emojiPicker.selection
            if let layout = state.emojiPicker.layout(
                in: UILibrary.emojiPickerBody(width: surface.bounds.width, scroll: offset))
            {
                revealFormRect(layout.field)
            }
            placeFormInputs(width: surface.bounds.width, height: surface.bounds.height)
            formNativeTransaction = true
            let accepted = emojiInput.apply(edit, originalSelection: selection)
            formNativeTransaction = false
            if accepted {
                candidate.clearPickerFocus()
                state.emojiPicker = candidate
                pendingEmojiFocus = target
                state.focusedValue = UILibrary.emojiPickerFocusID(target)
            } else if state.emojiPicker.isOpen {
                pendingEmojiFocus = .picker(.search)
            }
        }
        emojiSearch.synchronize(state.emojiPicker.picker.query)
        invalidate()
    }
    func navigateFormPorts(_ event: NSEvent) -> Bool {
        guard !state.drawerOpen, !drawerPresented,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            let id = state.focusedValue
        else { return false }
        if id == "forms.emoji.trigger", [36, 49].contains(event.keyCode) {
            return handleFormPort(HitRegion(Rect(0, 0, 0, 0), .choose, id))
        }
        if let focus = state.emojiPicker.picker.focus(for: id), state.emojiPicker.isOpen {
            if focus == .search { return false }
            let keys: [UInt16: UIEmojiPicker.Key] = [
                123: .left, 124: .right, 125: .down, 126: .up, 115: .home, 119: .end, 36: .enter,
                49: .space,
                53: .escape,
            ]
            guard let key = keys[event.keyCode] else { return false }
            let now = ProcessInfo.processInfo.systemUptime
            performEmojiEffect(at: now) { $0.pickerKey(key, from: focus, at: now) }
            return true
        }
        return false
    }
    func hoverFormPorts(_ point: CGPoint?) {
        guard !state.drawerOpen, !drawerPresented, let point,
            let id = surface.displayedHit(at: point)?.value,
            let owner = state.asyncOptions.popupOwner
        else { return }
        let prefix = UILibraryAsyncOptionsState.id(owner) + ".option."
        if id.hasPrefix(prefix), let index = Int(id.dropFirst(prefix.count)),
            state.asyncOptions.model(owner).active != index
        {
            state.asyncOptions.hover(index, owner: owner)
            invalidate()
        }
    }
    func scrollFormPorts(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard !state.drawerOpen, !drawerPresented,
            event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
            abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
        else { return false }
        let delta = -Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20)
        if state.emojiPicker.isOpen, let popup = emojiPopup,
            let layout = state.emojiPicker.picker.layout(in: popup.bounds)
        {
            let local = formPopupPoint(popup, point: point)
            if layout.mainGrid.contains(local.x, local.y), state.emojiPicker.scrollPicker(by: delta)
            {
                invalidate()
                return true
            }
        }
        if let owner = state.asyncOptions.popupOwner,
            let popup = state.asyncOptions.popupGeometry(
                combo: UILibrary.asyncComboBody(width: surface.bounds.width, scroll: offset),
                multiple: UILibrary.asyncMultipleBody(width: surface.bounds.width, scroll: offset),
                viewport: formViewport(width: surface.bounds.width, height: surface.bounds.height)),
            popup.content.contains(point.x, point.y)
        {
            let before = state.asyncOptions.model(owner).scrollOffset
            if state.asyncOptions.scroll(by: delta, owner: owner) {
                scrollRemainder(delta - (state.asyncOptions.model(owner).scrollOffset - before))
                invalidate()
                return true
            }
        }
        return false
    }
}

// Native segmented editors are owned separately from the gallery renderer.
