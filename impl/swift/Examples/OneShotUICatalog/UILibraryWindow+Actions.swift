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
        if formWorkflowOwnerAvailable, formWorkflowHost.activate(hit) { return }
        if mediaHost.activate(hit) { return }
        if containerHost.isModal {
            _ = containerHost.activate(hit)
            return
        }
        if !mediaHost.isModal, !overlayHost.isModal, dataHost.activate(hit) { return }
        if !mediaHost.isModal, !overlayHost.isModal, !state.drawerOpen, !drawerPresented,
            showcaseHost.activate(hit)
        {
            return
        }
        if !mediaHost.isModal, !overlayHost.isModal, !state.drawerOpen, !drawerPresented,
            containerHost.activate(hit)
        {
            return
        }
        if !mediaHost.isModal, !overlayHost.isModal, compositeHost.activate(hit) { return }
        if mediaHost.isModal { return }
        if overlayHost.activate(hit) { return }
        if overlayHost.isModal { return }
        if !state.drawerOpen, !drawerPresented {
            if rowHost.activate(
                hit, shift: NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
            {
                return
            }
            if rowHost.isModal { return }
            if diagramHost.activate(hit) { return }
            if layoutHost.activate(hit) { return }
            if mapRunHost.activate(hit) { return }
            if pagesHost.activate(hit) { return }
            if collaborationHost.activate(hit) { return }
        }
        if !state.drawerOpen, !drawerPresented, dateHost.activate(hit.value) { return }
        if !state.drawerOpen, !drawerPresented, handleFormPort(hit) { return }
        if !state.drawerOpen, !drawerPresented, handleNavigationPort(hit) { return }
        if !state.drawerOpen, !drawerPresented, handleFeedbackPorts(hit) { return }
        if !state.drawerOpen, !drawerPresented, handleTimelineViews(hit) { return }
        if !state.drawerOpen, !drawerPresented, handleTextAssistanceAndTags(hit) { return }
        if magnetCapture != nil || state.signaturePad.isDrawing {
            cancelSliderAndSignatureInteractions(closePicker: false)
        }
        if monthYearPicker != nil, UILibraryMonthYearState.index(for: hit.value) == nil {
            closeMonthYearPicker()
        }
        if let index = UILibraryMonthYearState.index(for: hit.value), !state.drawerOpen,
            !drawerPresented
        {
            openMonthYear(index, at: hit.rect)
            return
        }
        if hit.value.hasPrefix("magnet.slider.pull."), !state.drawerOpen, !drawerPresented {
            if let pull = UIMagnet.Pull(
                rawValue: String(hit.value.dropFirst("magnet.slider.pull.".count)))
            {
                _ = state.magnetSliders.setPull(pull)
            }
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }
        if hit.action == .adjustSlider, let id = hit.keyboardID,
            id.hasPrefix("slider:magnet.slider."),
            let value = Double(hit.value), value.isFinite, !state.drawerOpen, !drawerPresented
        {
            state.focusedValue = id
            changeSlider(id, to: value)
            return
        }
        if hit.value.hasPrefix("signature.pad."), !state.drawerOpen, !drawerPresented {
            handleSignaturePad(hit.value)
            return
        }
        if hit.value == "library.theme", !state.drawerOpen, !drawerPresented {
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            showPlaygroundThemeMenu(at: hit.rect)
            return
        }
        if hit.value.hasPrefix("hold.confirm"), !state.drawerOpen, !drawerPresented {
            if hit.value == "hold.confirm.reset" {
                state.holdConfirm.reset(at: ProcessInfo.processInfo.systemUptime)
                state.holdConfirmCount = 0
            }
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }
        if hit.value.hasPrefix("sources.panel."), !state.drawerOpen, !drawerPresented {
            handleSourcesPanel(hit.value)
            return
        }
        if hit.value.hasPrefix("motion.playground."), !state.drawerOpen, !drawerPresented {
            handleMotionPlayground(hit.value)
            return
        }
        if hit.value.hasPrefix("media.carousel."), !state.drawerOpen, !drawerPresented {
            handleCarousel(hit.value)
            return
        }
        if hit.action == .adjustSlider, let id = hit.keyboardID,
            id.hasPrefix("slider:motion.playground."),
            let value = Double(hit.value), value.isFinite, !state.drawerOpen, !drawerPresented
        {
            changeSlider(id, to: value)
            return
        }
        if hit.value.hasPrefix("permission.request."), !state.drawerOpen, !drawerPresented {
            handlePermission(hit.value)
            return
        }
        if let index = citationIndex(hit.value), hit.value == "citation.\(index)",
            !state.drawerOpen, !drawerPresented
        {
            for other in state.citations.items.indices where other != index {
                state.citations.items[other].dismiss(at: ProcessInfo.processInfo.systemUptime)
            }
            state.citations.items[index].activate(at: ProcessInfo.processInfo.systemUptime)
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }
        if hit.value.hasPrefix("code.diff"), !state.drawerOpen, !drawerPresented {
            let now = ProcessInfo.processInfo.systemUptime
            if hit.value == "code.diff.copy" {
                _ = state.diff.copy(at: now, using: hierarchyCopy)
            } else if hit.value.hasPrefix("code.diff.mode."),
                let mode = UIDiff.Mode(
                    rawValue: String(hit.value.dropFirst("code.diff.mode.".count)))
            {
                _ = state.diff.select(mode, at: now)
            }
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }
        if hit.value.hasPrefix("code.tabs."), !state.drawerOpen, !drawerPresented {
            handleCodeTabs(hit.value)
            return
        }
        if hit.value.hasPrefix("install.command"), !state.drawerOpen, !drawerPresented {
            handleInstallCommand(hit.value)
            return
        }
        if hit.value.hasPrefix("confidence."), !state.drawerOpen, !drawerPresented {
            handleConfidence(hit.value)
            return
        }
        if hit.value.hasPrefix("graphs."), !state.drawerOpen, !drawerPresented {
            handleGraph(hit.value)
            return
        }
        if hit.value.hasPrefix("catalog."), !state.drawerOpen, !drawerPresented {
            handleCatalog(hit.value)
            return
        }
        if hit.value.hasPrefix("library.nav"), !state.drawerOpen, !drawerPresented {
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            if let target = UIScrollNavigation.target(
                for: hit.value, in: UILibrary.navigationGroups, id: "library.nav")
            {
                navigateToCard(target)
            } else {
                invalidate()
            }
            return
        }
        if hit.value.hasPrefix("example.nav"), !state.drawerOpen, !drawerPresented {
            selectExampleNavigation(hit.value)
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }
        if hit.value == "inline.edit", !state.drawerOpen, !drawerPresented {
            if state.inlineEdit.beginEditing() {
                inlineInput.text = state.inlineEdit.draft
                inlineNeedsFocus = true
            }
            invalidate()
            return
        }
        if hit.value == "agent.plan.replay", !state.drawerOpen, !drawerPresented {
            state.agentPlan.replay(at: ProcessInfo.processInfo.systemUptime)
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }
        if hit.action == .adjustSlider, hit.keyboardID == "slider:media.compare",
            let value = Double(hit.value),
            value.isFinite, !state.drawerOpen, !drawerPresented
        {
            changeSlider("slider:media.compare", to: value)
            return
        }
        if hit.value.hasPrefix("thinking."), !state.drawerOpen, !drawerPresented {
            if hit.value == "thinking.replay" {
                replayThinking()
            } else if hit.value == "thinking.header" {
                state.thinking.toggleOpen()
            } else if let index = Int(hit.value.dropFirst("thinking.step.".count)) {
                _ = state.thinking.selectCompleted(index)
            }
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }
        if hit.value.hasPrefix("state."), !state.drawerOpen, !drawerPresented {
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
            return
        }
        if hit.value.hasPrefix("hierarchy."), !state.drawerOpen, !drawerPresented {
            handleHierarchy(hit.value)
            return
        }
        if hit.action == .adjustSlider, hit.keyboardID == "slider:stat.density.bins",
            let value = Double(hit.value),
            value.isFinite, !state.drawerOpen, !drawerPresented
        {
            changeSlider("slider:stat.density.bins", to: value)
            return
        }
        if hit.action == .adjustSlider, let id = hit.keyboardID,
            id.hasPrefix("slider:agent.transit."),
            let value = Double(hit.value), value.isFinite, !state.drawerOpen, !drawerPresented
        {
            changeSlider(id, to: value)
            return
        }
        if hit.value.hasPrefix("agent.transit") || hit.value.hasPrefix("trace.waterfall"),
            !state.drawerOpen,
            !drawerPresented
        {
            handleAgents(hit.value)
            return
        }
        if hit.value.hasPrefix("subscription"), !state.drawerOpen, !drawerPresented {
            handleSubscription(hit.value)
            return
        }
        if hit.value.hasPrefix("stat."), !state.drawerOpen, !drawerPresented {
            handleStatistics(hit.value)
            return
        }
        if hit.value.hasPrefix("more."), !state.drawerOpen, !drawerPresented {
            guard state.activate(hit, at: ProcessInfo.processInfo.systemUptime) else { return }
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }

        if hit.value.hasPrefix("data."), hit.accessibilityRole != .staticText, !state.drawerOpen,
            !drawerPresented
        {
            guard state.activate(hit, at: ProcessInfo.processInfo.systemUptime) else { return }
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }

        if hit.value.hasPrefix("compact."), !state.drawerOpen, !drawerPresented {
            guard state.activate(hit, at: ProcessInfo.processInfo.systemUptime) else { return }
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }

        if !state.drawerOpen, !drawerPresented,
            ["badge.next", "delta.reverse", "banner.dismiss", "banner.restore", "banner.text"]
                .contains(hit.value)
        {
            guard state.activate(hit, at: ProcessInfo.processInfo.systemUptime) else { return }
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }

        if hit.value.hasPrefix("tasks."), !state.drawerOpen, !drawerPresented {
            if hit.value == "tasks.input" {
                state.focusedValue = hit.value
                taskInput.focus()
                invalidate()
                return
            }
            if hit.value == "tasks.add" {
                addTask()
                return
            }
            if hit.value.hasPrefix("tasks.toggle.") {
                _ = state.tasks.toggle(String(hit.value.dropFirst("tasks.toggle.".count)))
                state.focusedValue = hit.value
            }
            if hit.value.hasPrefix("tasks.remove.") {
                let id = String(hit.value.dropFirst("tasks.remove.".count))
                guard let index = state.tasks.items.firstIndex(where: { $0.id == id }) else {
                    return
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
            return
        }
        if hit.value.hasPrefix("sort."), !state.drawerOpen, !drawerPresented {
            guard state.sortable.items.contains(where: { "sort." + $0.id == hit.value }) else {
                return
            }
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }

        if hit.value.hasPrefix("nav."), !state.drawerOpen, !drawerPresented {
            guard hit.accessibilityRole != .staticText else { return }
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
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }

        if hit.value == "context.trigger", !state.drawerOpen, !drawerPresented {
            _ = showContextMenu()
            return
        }
        if hit.value == "reset" {
            cancelSort()
            taskInput.text = ""
            contextMenu?.close()
            contextMenu = nil
            tooltipIntent.cancel()
            profileIntent.cancel()
            state.tooltipID = nil
        }
        if !state.drawerOpen, !drawerPresented, hit.value.hasPrefix("hint.") {
            state.focusedValue = hit.value
            if state.formatting.contains(hit.value) {
                state.formatting.remove(hit.value)
            } else {
                state.formatting.insert(hit.value)
            }
            window?.makeFirstResponder(surface)
            invalidate()
            return
        }
        if !state.drawerOpen, !drawerPresented, hit.value.hasPrefix("profile.") {
            if hit.value == "profile.trigger" {
                state.focusedValue = hit.value
                window?.makeFirstResponder(surface)
                profileIntent.togglePin()
                invalidate()
            }
            if hit.value == "profile.message", profileIntent.state.isOpen {
                state.previewMessage = true
                profileIntent.dismiss()
                state.focusedValue = "profile.trigger"
                invalidate()
            }
            return
        }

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
            return
        }
        if state.drawerOpen || drawerPresented {
            guard state.drawerOpen else { return }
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
            return
        }
        if hit.value.hasPrefix("drawer.") { return }

        if hit.value == "library.catalog", hit.action == .choose {
            calendarPicker?.close()
            calendarPicker = nil
            choices?.close()
            choices = nil
            overlayHost.openCatalog()
            return
        }
        if hit.action == .disclosureToggle,
            hit.keyboardID == UIAccordion.focusID("library.faq", hit.value)
        {
            window?.makeFirstResponder(surface)
            if state.activate(hit) { invalidate() }
            return
        }
        if hit.action == .editSecret, hit.value == "input.password" {
            secretInput.focus()
            return
        }
        if hit.action == .editPhone {
            phoneInput.focus()
            return
        }
        if hit.action == .editCurrency {
            currencyInput.focus()
            return
        }
        if hit.action == .choosePhoneCountry || hit.action == .chooseCurrency {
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
                choices?.show(
                    above: NSRect(
                        x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height
                    ),
                    in: surface)
            } catch {
                state.pickerStatus = error.localizedDescription
                invalidate()
            }
            return
        }
        if hit.action == .toggleSecret, hit.value == "input.password" {
            secretInput.toggle()
            state.passwordRevealed = secretInput.revealed
            invalidate()
            return
        }
        if hit.action == .editColor {
            colorInput.focus()
            return
        }
        if hit.action == .colorSwatch {
            window?.makeFirstResponder(surface)
            state.activate(hit)
            colorInput.text = state.colorDraft
            invalidate()
            return
        }
        if hit.action == .browseFiles {
            state.focusedValue = "files.browse"
            fileInput.browse()
            return
        }
        if hit.action == .removeFile {
            fileInput.remove(hit.value)
            return
        }
        if hit.action == .retryFile {
            fileInput.retry(hit.value)
            return
        }
        if hit.value == "skeleton.reload" {
            state.activate(hit)
            skeletonTask?.cancel()
            skeletonTask = nil
            invalidate()
            return
        }
        if hit.action == .editCode, let index = Int(hit.value), (0..<6).contains(index) {
            codeInput.focus(index)
            return
        }
        if hit.action == .calendarControl, ["input.date", "input.period"].contains(hit.value) {
            openCalendar(hit)
            return
        }
        if hit.action == .choose, hit.value == "input.time" {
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
                choices?.show(
                    above: NSRect(
                        x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height
                    ),
                    in: surface)
            } catch {
                state.tagStatus = error.localizedDescription
                invalidate()
            }
            return
        }
        if hit.action == .editTags, hit.value == "input.tags" {
            state.focusedValue = "taginput:input.tags"
            tagsInput.focus()
            invalidate()
            return
        }
        if hit.action == .removeTag {
            tagsInput.remove(hit.value)
            return
        }
        if hit.value == "input.labels", hit.action == .choose {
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
                choices?.show(
                    above: NSRect(
                        x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height
                    ),
                    in: surface)
            } catch {
                state.tagStatus = error.localizedDescription
                invalidate()
            }
            return
        }
        if hit.value == "library.inputs" {
            state.focusedValue = "secret:input.password"
            window?.makeFirstResponder(surface)
            navigateToCard(34, animated: false)
            secretInput.focus()
            return
        }
        if UIHexEditor.owner(of: hit) == UILibrary.hexOwner {
            if hit.action == .editorSave {
                guard !state.hexExampleClosed, state.hexStatus != .saving,
                    state.hexStatus != .saved,
                    state.hexStatus != .clean
                else { return }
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
            return
        }
        if hit.value == "hex.next" || hit.value == "hex.flip" {
            hexTask?.cancel()
            hexTask = nil
        }
        if hit.value == "editor.example.save" {
            guard !state.editorExampleClosed, state.editorStatus != .saving,
                state.editorStatus != .saved
            else {
                return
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
            return
        }
        if hit.value == "editor.next" || hit.value == "editor.example.done" {
            editorTask?.cancel()
            editorTask = nil
        }
        if [.mediaRetry, .playAudio, .audioPlayback, .seekAudio, .playVideo].contains(hit.action) {
            surface.perform(hit)
            invalidate()
            return
        }
        if hit.action == .imageRetry {
            surface.perform(hit)
            invalidate()
            return
        }
        if hit.action == .openMedia {
            surface.perform(hit)
            return
        }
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
                choices?.show(
                    above: NSRect(
                        x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height
                    ),
                    in: surface)
            } catch { state.pickerStatus = error.localizedDescription }
            return
        }
        if ["dialog.rename", "dialog.review", "dialog.remove"].contains(hit.value) {
            openDialog(hit.value)
            return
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
                choices?.show(
                    above: NSRect(
                        x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height
                    ),
                    in: surface)
            } catch { state.pickerStatus = error.localizedDescription }
            state.focusedValue = hit.value
            invalidate()
            return
        }
        if hit.value == "save" {
            savePreview()
            return
        }
        if hit.value == "email" {
            state.focusedValue = "email"
            window?.makeFirstResponder(email)
            invalidate()
            return
        }
        if hit.value == "objective" {
            state.focusedValue = "objective"
            window?.makeFirstResponder(objective.textView)
            invalidate()
            return
        }
        if hit.accessibilityRole == .checkbox || hit.accessibilityRole == .radio
            || hit.accessibilityRole == .tab
        {
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
        }
        if hit.value.hasPrefix("table.") || hit.value == "empty.clear" {
            state.focusedValue = hit.value
            window?.makeFirstResponder(surface)
        }
        // Reset replaces the entire value owner; cancel jobs/generations while
        // the native host can still read the old aggregate through its hooks.
        if hit.value == "reset" {
            mediaHost.remove(at: ProcessInfo.processInfo.systemUptime)
            dataHost.remove(at: ProcessInfo.processInfo.systemUptime)
            compositeHost.remove(at: ProcessInfo.processInfo.systemUptime)
            showcaseHost.remove(at: ProcessInfo.processInfo.systemUptime)
            containerHost.remove(at: ProcessInfo.processInfo.systemUptime)
            formWorkflowHost.remove(at: ProcessInfo.processInfo.systemUptime)
            state.codeTabs.model.cancelCopy()
            _ = state.codeTabs.model.drainEffects()
        }
        guard state.activate(hit, at: ProcessInfo.processInfo.systemUptime) else { return }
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
        if hit.value == "reset" {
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
            objective.text = state.objective
            tagsInput.reset(to: state.tags)
            codeInput.reset()
            secretInput.reset()
            colorInput.text = state.colorDraft
            fileInput.reset()
            phoneInput.synchronize(state.phone.display)
            currencyInput.synchronize(state.currency.display)
            skeletonTask?.cancel()
            skeletonTask = nil
        }
        if hit.value == "run" { runPreview() }
        invalidate()
    }
}
