import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func handleGallery(_ hit: HitRegion) {
        guard !visitGalleryOwners(hit) else { return }
        if magnetCapture != nil || state.signaturePad.isDrawing {
            cancelSliderAndSignatureInteractions(closePicker: false)
        }
        let monthYearIndex = UILibraryMonthYearState.index(for: hit.value)
        if monthYearPicker != nil, monthYearIndex == nil { closeMonthYearPicker() }
        if galleryContentAcceptsHits,
            visitControlSpecimen(hit, monthYearIndex: monthYearIndex)
                || visitWorkspaceSpecimen(hit)
                || visitChartSpecimen(hit)
                || visitCollectionSpecimen(hit)
        {
            return
        }
        if hit.value == "reset" {
            cancelSort()
            taskInput.synchronize("")
            contextMenu?.close()
            contextMenu = nil
            tooltipIntent.cancel()
            profileIntent.cancel()
            state.tooltipID = nil
        }
        if galleryContentAcceptsHits, visitGalleryHint(hit) { return }
        guard !visitGalleryDrawer(hit) else { return }
        guard !visitGalleryInput(hit) else { return }
        guard !visitGalleryEditor(hit) else { return }
        guard !visitGalleryMedia(hit) else { return }
        guard !visitGalleryPopover(hit) else { return }
        applyGalleryStateAction(hit)
    }

    private var galleryContentAcceptsHits: Bool { !state.drawerOpen && !drawerPresented }

    /// Visit owners in modal precedence order. A modal consumes the hit even
    /// when no control inside it handled the action.
    private func visitGalleryOwners(_ hit: HitRegion) -> Bool {
        if formWorkflowOwnerAvailable, formWorkflowHost.activate(hit) { return true }
        if mediaHost.activate(hit) { return true }
        if containerHost.isModal {
            _ = containerHost.activate(hit)
            return true
        }
        if galleryHostsAcceptHits, dataHost.activate(hit) { return true }
        if galleryHostsAcceptHits, galleryContentAcceptsHits, showcaseHost.activate(hit) {
            return true
        }
        if galleryHostsAcceptHits, galleryContentAcceptsHits, containerHost.activate(hit) {
            return true
        }
        if galleryHostsAcceptHits, compositeHost.activate(hit) { return true }

        if mediaHost.isModal || overlayHost.activate(hit) || overlayHost.isModal { return true }
        guard galleryContentAcceptsHits else { return false }
        let extendSelection = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        if rowHost.activate(hit, shift: extendSelection) || rowHost.isModal { return true }
        if diagramHost.activate(hit) || layoutHost.activate(hit) || mapRunHost.activate(hit)
            || pagesHost.activate(hit) || collaborationHost.activate(hit)
        {
            return true
        }
        guard galleryContentAcceptsHits else { return false }
        return dateHost.activate(hit.value) || handleFormPort(hit) || handleNavigationPort(hit)
            || handleFeedbackPorts(hit) || handleTimelineViews(hit)
            || handleTextAssistanceAndTags(hit)
    }

    private var galleryHostsAcceptHits: Bool { !mediaHost.isModal && !overlayHost.isModal }

    private func visitControlSpecimen(_ hit: HitRegion, monthYearIndex: Int?) -> Bool {
        if let monthYearIndex {
            openMonthYear(monthYearIndex, at: hit.rect)
            return true
        }
        if hit.value.hasPrefix("magnet.slider.pull.") {
            if let pull = UIMagnet.Pull(
                rawValue: String(hit.value.dropFirst("magnet.slider.pull.".count)))
            {
                _ = state.magnetSliders.setPull(pull)
            }
            focusGalleryCanvas(hit.value)
            invalidate()
            return true
        }
        if hit.action == .adjustSlider, let id = hit.keyboardID,
            id.hasPrefix("slider:magnet.slider."),
            let value = Double(hit.value), value.isFinite
        {
            state.focusedValue = id
            changeSlider(id, to: value)
            return true
        }
        if hit.value.hasPrefix("signature.pad.") {
            handleSignaturePad(hit.value)
            return true
        }
        if hit.value == "library.theme" {
            focusGalleryCanvas(hit.value)
            showPlaygroundThemeMenu(at: hit.rect)
            return true
        }
        if hit.value.hasPrefix("hold.confirm") {
            if hit.value == "hold.confirm.reset" {
                state.holdConfirm.reset(at: ProcessInfo.processInfo.systemUptime)
                state.holdConfirmCount = 0
            }
            focusGalleryCanvas(hit.value)
            invalidate()
            return true
        }
        if hit.value.hasPrefix("sources.panel.") {
            handleSourcesPanel(hit.value)
            return true
        }
        if hit.value.hasPrefix("motion.playground.") {
            handleMotionPlayground(hit.value)
            return true
        }
        if hit.value.hasPrefix("media.carousel.") {
            handleCarousel(hit.value)
            return true
        }
        if hit.action == .adjustSlider, let id = hit.keyboardID,
            id.hasPrefix("slider:motion.playground."),
            let value = Double(hit.value), value.isFinite
        {
            changeSlider(id, to: value)
            return true
        }
        if hit.value.hasPrefix("permission.request.") {
            handlePermission(hit.value)
            return true
        }
        return false
    }

    private func visitWorkspaceSpecimen(_ hit: HitRegion) -> Bool {
        if let index = citationIndex(hit.value), hit.value == "citation.\(index)" {
            for other in state.citations.items.indices where other != index {
                state.citations.items[other].dismiss(at: ProcessInfo.processInfo.systemUptime)
            }
            state.citations.items[index].activate(at: ProcessInfo.processInfo.systemUptime)
            focusGalleryCanvas(hit.value)
            invalidate()
            return true
        }
        if hit.value.hasPrefix("code.diff") {
            let now = ProcessInfo.processInfo.systemUptime
            if hit.value == "code.diff.copy" {
                _ = state.diff.copy(at: now, using: hierarchyCopy)
            } else if hit.value.hasPrefix("code.diff.mode."),
                let mode = UIDiff.Mode(
                    rawValue: String(hit.value.dropFirst("code.diff.mode.".count)))
            {
                _ = state.diff.select(mode, at: now)
            }
            focusGalleryCanvas(hit.value)
            invalidate()
            return true
        }
        if hit.value.hasPrefix("code.tabs.") {
            handleCodeTabs(hit.value)
            return true
        }
        if hit.value.hasPrefix("install.command") {
            handleInstallCommand(hit.value)
            return true
        }
        if hit.value.hasPrefix("confidence.") {
            handleConfidence(hit.value)
            return true
        }
        if hit.value.hasPrefix("graphs.") {
            handleGraph(hit.value)
            return true
        }
        if hit.value.hasPrefix("catalog.") {
            handleCatalog(hit.value)
            return true
        }
        if hit.value.hasPrefix("library.nav") {
            focusGalleryCanvas(hit.value)
            if let target = UIScrollNavigation.target(
                for: hit.value, in: UILibrary.navigationGroups, id: "library.nav")
            {
                navigateToCard(target)
            } else {
                invalidate()
            }
            return true
        }
        if hit.value.hasPrefix("example.nav") {
            selectExampleNavigation(hit.value)
            focusGalleryCanvas(hit.value)
            invalidate()
            return true
        }
        if hit.value == "inline.edit" {
            if state.inlineEdit.beginEditing() {
                inlineInput.synchronize(state.inlineEdit.draft)
                inlineNeedsFocus = true
            }
            invalidate()
            return true
        }
        if hit.value == "agent.plan.replay" {
            state.agentPlan.replay(at: ProcessInfo.processInfo.systemUptime)
            focusGalleryCanvas(hit.value)
            invalidate()
            return true
        }
        if hit.action == .adjustSlider, hit.keyboardID == "slider:media.compare",
            let value = Double(hit.value),
            value.isFinite
        {
            changeSlider("slider:media.compare", to: value)
            return true
        }
        if hit.value.hasPrefix("thinking.") {
            if hit.value == "thinking.replay" {
                replayThinking()
            } else if hit.value == "thinking.header" {
                state.thinking.toggleOpen()
            } else if let index = Int(hit.value.dropFirst("thinking.step.".count)) {
                _ = state.thinking.selectCompleted(index)
            }
            focusGalleryCanvas(hit.value)
            invalidate()
            return true
        }
        if hit.value.hasPrefix("state.") {
            state.focusedValue = hit.value
            if hit.value.hasPrefix("state.event.") {
                let event = String(hit.value.dropFirst("state.event.".count))
                let now = ProcessInfo.processInfo.systemUptime
                if event == "Reset" {
                    state.reviewMachine.reset(at: now)
                } else {
                    _ = state.reviewMachine.send(event, at: now)
                }
            }
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        if hit.value.hasPrefix("hierarchy.") {
            handleHierarchy(hit.value)
            return true
        }
        if hit.action == .adjustSlider, hit.keyboardID == "slider:stat.density.bins",
            let value = Double(hit.value),
            value.isFinite
        {
            changeSlider("slider:stat.density.bins", to: value)
            return true
        }
        if hit.action == .adjustSlider, let id = hit.keyboardID,
            id.hasPrefix("slider:agent.transit."),
            let value = Double(hit.value), value.isFinite
        {
            changeSlider(id, to: value)
            return true
        }
        if hit.value.hasPrefix("agent.transit") || hit.value.hasPrefix("trace.waterfall") {
            handleAgents(hit.value)
            return true
        }
        if hit.value.hasPrefix("subscription") {
            handleSubscription(hit.value)
            return true
        }
        return false
    }

    private func visitChartSpecimen(_ hit: HitRegion) -> Bool {
        let value = hit.value
        if value.hasPrefix("stat.") {
            handleStatistics(value)
            return true
        }
        let activatesState =
            value.hasPrefix("more.") || value.hasPrefix("compact.")
            || (value.hasPrefix("data.") && hit.accessibility.role != .staticText)
            || ["badge.next", "delta.reverse", "banner.dismiss", "banner.restore", "banner.text"]
                .contains(value)
        guard activatesState else { return false }
        if state.activate(hit, at: ProcessInfo.processInfo.systemUptime) {
            window?.makeFirstResponder(surface)
            invalidate()
        }
        return true
    }

    private func visitCollectionSpecimen(_ hit: HitRegion) -> Bool {
        if hit.value.hasPrefix("tasks.") {
            if hit.value == "tasks.input" {
                state.focusedValue = hit.value
                taskInput.focus()
                invalidate()
                return true
            }
            if hit.value == "tasks.add" {
                addTask()
                return true
            }
            if hit.value.hasPrefix("tasks.toggle.") {
                _ = state.tasks.toggle(String(hit.value.dropFirst("tasks.toggle.".count)))
                state.focusedValue = hit.value
            }
            if hit.value.hasPrefix("tasks.remove.") {
                let id = String(hit.value.dropFirst("tasks.remove.".count))
                guard let index = state.tasks.items.firstIndex(where: { $0.id == id }) else {
                    return true
                }
                _ = state.tasks.remove(
                    id, at: ProcessInfo.processInfo.systemUptime, position: taskPositions[id])
                state.taskScroll = state.tasks.scroll(
                    state.taskScroll, height: taskLayout().rows.height)
                if state.tasks.items.isEmpty {
                    state.focusedValue = "tasks.input"
                    taskInput.focus()
                } else {
                    state.focusedValue =
                        "tasks.toggle."
                        + state.tasks.items[min(index, state.tasks.items.count - 1)].id
                }
            }
            invalidate()
            return true
        }
        if hit.value.hasPrefix("sort.") {
            guard state.sortable.items.contains(where: { "sort." + $0.id == hit.value }) else {
                return true
            }
            focusGalleryCanvas(hit.value)
            invalidate()
            return true
        }

        if hit.value.hasPrefix("nav.") {
            guard hit.accessibility.role != .staticText else { return true }
            switch hit.value {
            case "nav.breadcrumb.open": state.breadcrumbDepth = 3
            case "nav.page.previous": state.page = max(1, state.page - 1)
            case "nav.page.next": state.page = min(20, state.page + 1)
            case "nav.wizard.next": state.wizard.next(at: ProcessInfo.processInfo.systemUptime)
            case "nav.wizard.back": state.wizard.back(at: ProcessInfo.processInfo.systemUptime)
            default:
                if hit.value.hasPrefix("nav.page."),
                    let value = Int(hit.value.dropFirst("nav.page.".count)),
                    (1...20).contains(value)
                {
                    state.page = value
                }
                if hit.value.hasPrefix("nav.breadcrumb."),
                    let value = Int(hit.value.dropFirst("nav.breadcrumb.".count)),
                    (0..<3).contains(value)
                {
                    state.breadcrumbDepth = value + 1
                }
            }
            focusGalleryCanvas(hit.value)
            invalidate()
            return true
        }

        if hit.value == "context.trigger" {
            _ = showContextMenu()
            return true
        }
        return false
    }

    private func visitGalleryHint(_ hit: HitRegion) -> Bool {
        if hit.value.hasPrefix("hint.") {
            state.focusedValue = hit.value
            if state.formatting.contains(hit.value) {
                state.formatting.remove(hit.value)
            } else {
                state.formatting.insert(hit.value)
            }
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        if hit.value.hasPrefix("profile.") {
            if hit.value == "profile.trigger" {
                focusGalleryCanvas(hit.value)
                profileIntent.togglePin()
                invalidate()
            }
            if hit.value == "profile.message", profileIntent.state.isOpen {
                state.previewMessage = true
                profileIntent.dismiss()
                state.focusedValue = "profile.trigger"
                invalidate()
            }
            return true
        }
        return false
    }

    private func visitGalleryDrawer(_ hit: HitRegion) -> Bool {
        if hit.value.hasPrefix("drawer.open."), !drawerPresented, !state.drawerOpen,
            let side = UISheetSide(rawValue: String(hit.value.dropFirst("drawer.open.".count)))
        {
            tooltipIntent.cancel()
            profileIntent.cancel()
            endSlider()
            choices?.close()
            calendarPicker?.close()
            activeDialog?.close()
            drawerReturnFocus = hit.value
            state.drawerSide = side
            state.drawerDrag = 0
            state.drawerOpen = true
            state.focusedValue = "drawer.close"
            window?.makeFirstResponder(surface)
            invalidate()
            return true
        }
        if state.drawerOpen || drawerPresented {
            guard state.drawerOpen else { return true }
            switch hit.value {
            case "drawer.close", "drawer.dismiss": dismissDrawer()
            case "drawer.notifications":
                state.drawerNotifications.toggle()
                state.focusedValue = hit.value
                invalidate()
            case "drawer.autosave":
                state.drawerAutosave.toggle()
                state.focusedValue = hit.value
                invalidate()
            case "drawer.apply":
                state.drawerSaved = true
                dismissDrawer()
            default: break
            }
            return true
        }
        return hit.value.hasPrefix("drawer.")
    }

    private func visitGalleryInput(_ hit: HitRegion) -> Bool {
        switch hit.action {
        case .choose where hit.value == "library.catalog":
            calendarPicker?.close()
            calendarPicker = nil
            choices?.close()
            choices = nil
            overlayHost.openCatalog()
            return true
        case .disclosureToggle where hit.keyboardID == UIAccordion.focusID("library.faq", hit.value):
            window?.makeFirstResponder(surface)
            if state.activate(hit) { invalidate() }
            return true
        case .editSecret where hit.value == "input.password":
            secretInput.focus()
            return true
        case .editPhone:
            phoneInput.focus()
            return true
        case .editCurrency:
            currencyInput.focus()
            return true
        case .choosePhoneCountry, .chooseCurrency:
            showFormattedInputPicker(hit)
            return true
        case .toggleSecret where hit.value == "input.password":
            secretInput.toggle()
            state.passwordRevealed = secretInput.revealed
            invalidate()
            return true
        case .editColor:
            colorInput.focus()
            return true
        case .colorSwatch:
            window?.makeFirstResponder(surface)
            state.activate(hit)
            colorInput.synchronize(state.colorDraft)
            invalidate()
            return true
        case .browseFiles:
            state.focusedValue = "files.browse"
            fileInput.browse()
            return true
        case .removeFile:
            fileInput.remove(hit.value)
            return true
        case .retryFile:
            fileInput.retry(hit.value)
            return true
        default:
            break
        }
        if hit.value == "skeleton.reload" {
            state.activate(hit)
            skeletonTask?.cancel()
            skeletonTask = nil
            invalidate()
            return true
        }
        switch hit.action {
        case .editCode:
            guard let index = Int(hit.value), (0..<6).contains(index) else { break }
            codeInput.focus(index)
            return true
        case .calendarControl where ["input.date", "input.period"].contains(hit.value):
            openCalendar(hit)
            return true
        case .choose where hit.value == "input.time":
            showStartTimePicker(hit)
            return true
        case .editTags where hit.value == "input.tags":
            state.focusedValue = "taginput:input.tags"
            tagsInput.focus()
            invalidate()
            return true
        case .removeTag:
            tagsInput.remove(hit.value)
            return true
        case .choose where hit.value == "input.labels":
            showLabelPicker(hit)
            return true
        default:
            break
        }
        return false
    }

    private func showFormattedInputPicker(_ hit: HitRegion) {
        let phone = hit.action == .choosePhoneCountry
        choices?.close()
        calendarPicker?.close()
        state.focusedValue =
            phone ? "phone.country:input.phone" : "currency.code:input.currency"
        let options =
            phone
            ? UIPhoneCountry.examples.map {
                UIChoice(title: $0.name, detail: $0.dial, selected: $0 == state.phone.country)
            }
            : UICurrency.examples.map {
                UIChoice(title: $0.code, selected: $0 == state.currency.currency)
            }
        do {
            choices = try ChoicePopover(
                title: phone ? "Choose country" : "Choose currency", choices: options,
                width: 300,
                searchable: phone,
                choose: { [weak self] index in
                    guard let self else { return }
                    if phone, UIPhoneCountry.examples.indices.contains(index) {
                        self.state.phone.choose(UIPhoneCountry.examples[index])
                        self.phoneInput.synchronize(
                            self.state.phone.display, placeholder: self.state.phone.placeholder)
                    } else if !phone, UICurrency.examples.indices.contains(index) {
                        self.state.currency.choose(UICurrency.examples[index])
                        self.currencyInput.synchronize(
                            self.state.currency.display,
                            placeholder: self.state.currency.placeholder)
                    }
                    self.invalidate()
                },
                dismissed: { [weak self] in
                    guard let self else { return }
                    self.choices = nil
                    if self.window?.isVisible == true {
                        (phone ? self.phoneInput : self.currencyInput)?.focus()
                    }
                })
            showGalleryChoices(above: hit.rect)
        } catch {
            state.pickerStatus = error.localizedDescription
            invalidate()
        }
    }

    private func showStartTimePicker(_ hit: HitRegion) {
        calendarPicker?.close()
        choices?.close()
        state.focusedValue = hit.value
        do {
            let selected = state.startTime.nearestSlot
            choices = try ChoicePopover(
                title: "Choose time",
                choices: UITimeOfDay.slots.enumerated().map {
                    UIChoice(title: $0.element.label, selected: $0.offset == selected)
                }, width: 280, initialRow: max(0, selected - 2), searchable: true,
                choose: { [weak self] index in
                    guard UITimeOfDay.slots.indices.contains(index) else { return }
                    self?.state.startTime = UITimeOfDay.slots[index]
                    self?.invalidate()
                },
                dismissed: { [weak self] in
                    self?.choices = nil
                    if self?.window?.isVisible == true {
                        self?.window?.makeFirstResponder(self?.surface)
                    }
                })
            showGalleryChoices(above: hit.rect)
        } catch {
            state.tagStatus = error.localizedDescription
            invalidate()
        }
    }

    private func showLabelPicker(_ hit: HitRegion) {
        choices?.close()
        state.focusedValue = hit.value
        do {
            choices = try ChoicePopover(
                title: "Choose labels", choices: state.labels.choices,
                width: min(390, surface.bounds.width - 40),
                searchable: true, multiple: true,
                choose: { [weak self] index in
                    guard let self, self.state.labels.options.indices.contains(index) else {
                        return
                    }
                    self.state.labels.toggle(self.state.labels.options[index].id)
                    self.invalidate()
                },
                dismissed: { [weak self] in
                    self?.choices = nil
                    if self?.window?.isVisible == true {
                        self?.window?.makeFirstResponder(self?.surface)
                    }
                })
            showGalleryChoices(above: hit.rect)
        } catch {
            state.tagStatus = error.localizedDescription
            invalidate()
        }
    }

    private func visitGalleryEditor(_ hit: HitRegion) -> Bool {
        if UIHexEditor.owner(of: hit) == UILibrary.hexOwner {
            if hit.action == .editorSave {
                guard !state.hexExampleClosed, state.hexStatus != .saving,
                    state.hexStatus != .saved,
                    state.hexStatus != .clean
                else { return true }
                hexTask?.cancel()
                state.hexStateIndex = 2
                state.focusedValue = hit.value
                invalidate()
                hexTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                    self?.state.hexStateIndex = 3
                    if self?.state.focusedValue == hit.value {
                        self?.state.focusedValue = UIHexEditor.controlValue(
                            .editorDone, owner: UILibrary.hexOwner)
                    }
                    self?.invalidate()
                }
            } else {
                hexTask?.cancel()
                hexTask = nil
                state.hexExampleClosed = true
                invalidate()
            }
            return true
        }
        if hit.value == "hex.next" || hit.value == "hex.flip" {
            hexTask?.cancel()
            hexTask = nil
        }
        if hit.value == "editor.example.save" {
            guard !state.editorExampleClosed, state.editorStatus != .saving,
                state.editorStatus != .saved
            else {
                return true
            }
            state.activate(hit)
            invalidate()
            editorTask?.cancel()
            editorTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                self?.state.editorStateIndex = 2
                if self?.state.focusedValue == "editor.example.save" {
                    self?.state.focusedValue = "editor.example.done"
                }
                self?.invalidate()
            }
            return true
        }
        if hit.value == "editor.next" || hit.value == "editor.example.done" {
            editorTask?.cancel()
            editorTask = nil
        }
        return false
    }

    private func visitGalleryMedia(_ hit: HitRegion) -> Bool {
        switch hit.action {
        case .mediaRetry, .playAudio, .audioPlayback, .seekAudio, .playVideo, .imageRetry:
            surface.perform(hit)
            invalidate()
        case .openMedia:
            surface.perform(hit)
        default:
            return false
        }
        return true
    }

    private func visitGalleryPopover(_ hit: HitRegion) -> Bool {
        if hit.action == .tabList, hit.value == "library.tabs" {
            choices?.close()
            do {
                choices = try ChoicePopover(
                    title: "Tabs",
                    choices: UILibrary.demoTabs.enumerated().map {
                        UIChoice(title: $0.element.title, selected: $0.offset == state.selectedTab)
                    },
                    choose: { [weak self] index in
                        self?.state.selectedTab = index
                        self?.state.focusedValue = "tab.\(index)"
                        self?.invalidate()
                    },
                    dismissed: { [weak self] in
                        self?.choices = nil
                        self?.invalidate()
                    })
                showGalleryChoices(above: hit.rect)
            } catch { state.pickerStatus = error.localizedDescription }
            return true
        }
        if ["dialog.rename", "dialog.review", "dialog.remove"].contains(hit.value) {
            openDialog(hit.value)
            return true
        }
        if hit.value == "picker.model" {
            choices?.close()
            do {
                choices = try ChoicePopover(
                    title: "Choose a model",
                    choices: UILibrary.modelChoices(selected: state.chosenModel), width: 390,
                    searchable: true,
                    choose: { [weak self] index in
                        self?.state.chosenModel = index
                        self?.state.pickerStatus =
                            "Selected " + UILibrary.modelChoices(selected: index)[index].title
                        self?.invalidate()
                    },
                    dismissed: { [weak self] in
                        self?.choices = nil
                        if self?.window?.isVisible == true {
                            self?.window?.makeFirstResponder(self?.surface)
                        }
                    })
                showGalleryChoices(above: hit.rect)
            } catch { state.pickerStatus = error.localizedDescription }
            state.focusedValue = hit.value
            invalidate()
            return true
        }
        if hit.value == "save" {
            savePreview()
            return true
        }
        if hit.value == "email" {
            state.focusedValue = "email"
            window?.makeFirstResponder(email)
            invalidate()
            return true
        }
        if hit.value == "objective" {
            state.focusedValue = "objective"
            window?.makeFirstResponder(objective.textView)
            invalidate()
            return true
        }
        return false
    }

    private func showGalleryChoices(above anchor: Rect) {
        choices?.show(
            above: NSRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height),
            in: surface)
    }

    private func focusGalleryCanvas(_ value: String) {
        state.focusedValue = value
        window?.makeFirstResponder(surface)
    }

    private func applyGalleryStateAction(_ hit: HitRegion) {
        if [.checkbox, .radio, .tab].contains(hit.accessibility.role)
            || hit.value.hasPrefix("table.") || hit.value == "empty.clear"
        {
            focusGalleryCanvas(hit.value)
        }
        let now = ProcessInfo.processInfo.systemUptime
        if hit.value == "reset" { tearDownGalleryOwners(at: now) }
        guard state.activate(hit, at: now) else { return }
        if hit.value == "content.next" || hit.value == "content.retry" {
            contentTask?.cancel()
            contentTask = nil
            if state.contentState == .loading {
                contentTask = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
                    guard let self, self.state.contentState == .loading else { return }
                    self.state.contentState = .ready
                    self.contentTask = nil
                    self.invalidate()
                }
            }
        }
        if hit.value == "reset" { restoreGalleryAfterReset() }
        if hit.value == "run" { runPreview() }
        invalidate()
    }

    // Cancel jobs while native owners can still read the state they own.
    private func tearDownGalleryOwners(at now: Double) {
        mediaHost.remove(at: now)
        dataHost.remove(at: now)
        compositeHost.remove(at: now)
        showcaseHost.remove(at: now)
        containerHost.remove(at: now)
        formWorkflowHost.remove(at: now)
        state.codeTabs.model.cancelCopy()
        _ = state.codeTabs.model.drainEffects()
    }

    private func restoreGalleryAfterReset() {
        state.mediaPorts = UILibraryMediaPortsState()
        configureMediaInputs()
        state.dataPorts = UILibraryDataPortsState(searchClock: {
            ProcessInfo.processInfo.systemUptime
        })
        configureDataInputs()
        configureCompositeInputs()
        configureShowcaseInputs()
        configureContainerInputs()
        configureFormWorkflowInputs()
        layoutHost.cancel(at: ProcessInfo.processInfo.systemUptime)
        if let today = UICalendarScheduler.localDay(of: Date(), timeZone: .current) {
            state.layoutPorts = UILibraryLayoutPortsState(today: today)
        }
        navigationCardTarget = nil
        navigationSpring = nil
        lastSignaturePNG = nil
        sourcesFocusLast = nil
        carouselAnnouncementIndex = 0
        permissionTask?.cancel()
        permissionTask = nil
        permissionNeedsFocus = false
        componentWakeTask?.cancel()
        componentWakeTask = nil
        componentWakeDeadline = nil
        holdPointerTracking = false
        calendarPicker?.close()
        calendarPicker = nil
        endSlider()
        activeDialog?.close()
        activeDialog = nil
        choices?.close()
        choices = nil
        runTask?.cancel()
        runTask = nil
        contentTask?.cancel()
        contentTask = nil
        saveTask?.cancel()
        saveTask = nil
        editorTask?.cancel()
        editorTask = nil
        hexTask?.cancel()
        hexTask = nil
        suggestedTask?.cancel()
        suggestedTask = nil
        suggestedGeneration &+= 1
        state.suggestedEdit.reset(at: ProcessInfo.processInfo.systemUptime)
        offlineAnnouncement = ""
        feedbackToast = nil
        feedbackToastDeadline = nil
        ghostInput.synchronize(state.ghostText.value)
        email.stringValue = state.email
        objective.synchronize(state.objective)
        tagsInput.reset(to: state.tags)
        codeInput.reset()
        secretInput.reset()
        colorInput.synchronize(state.colorDraft)
        fileInput.reset()
        phoneInput.synchronize(state.phone.display)
        currencyInput.synchronize(state.currency.display)
        skeletonTask?.cancel()
        skeletonTask = nil
    }
}
