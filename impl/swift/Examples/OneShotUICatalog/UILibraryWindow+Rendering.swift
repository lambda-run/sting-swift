import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func renderGallery(
        _ list: inout DisplayList, width: Double, height: Double, at now: Double
    ) {
        state.themeLabel = playgroundAppearance.theme.title
        let viewport = NSSize(width: width, height: height)
        if inputViewport != .zero, inputViewport != viewport {
            cancelSliderAndSignatureInteractions(closePicker: true, at: now)
        }
        inputViewport = viewport
        if let target = navigationCardTarget {
            let destination = UILibrary.navigationScrollTarget(target, width: width, height: height)
            if var spring = navigationSpring {
                if abs(spring.target - destination) > 0.001 {
                    spring.retarget(destination, at: now)
                }
                spring.advance(to: now)
                offset = spring.value
                navigationSpring = spring.isAnimating ? spring : nil
                if spring.isAnimating { animateContinuously() } else { navigationCardTarget = nil }
            } else {
                offset = destination
                navigationCardTarget = nil
            }
        } else if var spring = navigationSpring {
            spring.advance(to: now)
            offset = spring.value
            navigationSpring = spring.isAnimating ? spring : nil
            if spring.isAnimating { animateContinuously() }
        }
        // All viewport-dependent work and the active section use this frame's
        // applied offset, including when a long navigation jump is in flight.
        offset = min(max(0, offset), max(0, UILibrary.contentHeight(width: width) - height))
        advanceCatalog(width: width, height: height, at: now)
        advanceGraphs(width: width, height: height, at: now)
        for (key, index) in UILibrary.chartComponentIDs {
            let body: Rect
            if index < 60 {
                body = UILibrary.card(index, width: width, scroll: offset)
            } else if index >= 67 {
                body = UILibrary.comparisonBody(index, width: width, scroll: offset)
            } else {
                body = UILibrary.moreBody(index, width: width, scroll: offset)
            }
            if state.compactSeen[key] == nil, body.y + body.height > UILibrary.contentTop - 8,
                body.y < height
            {
                state.compactSeen[key] = now
            }
        }
        let calendarWidth = UILibrary.moreBody(64, width: width).width
        if calendarViewportWidth != calendarWidth {
            state.calendarScroll = nil
            calendarViewportWidth = calendarWidth
        }
        state.timeline.advance(at: now)
        state.tasks.advance(at: now)
        if let began = state.sortLiftedAt, now - began >= 0.35 {
            state.sortLifted = nil
            state.sortLiftedAt = nil
        }
        offset = min(max(0, offset), max(0, UILibrary.contentHeight(width: width) - height))
        advanceAgents(width: width, height: height, at: now)
        hostLifecycle.prepare(width: width, height: height, at: now)
        advanceComponentPorts(width: width, height: height, at: now)
        updateHints(width: width, height: height)
        let visibleComponents = UILibrary.geometry(width: width).visibleComponents(
            height: height, scroll: offset)
        var presentation = UILibraryPresentation(
            state: state, pressed: surface.pressedHit?.value, hovered: state.hoveredValue,
            at: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : now,
            motion: &motion,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            visibleComponents: visibleComponents)
        presentation.hintTime = now
        let permissionBody = UILibrary.permissionRequestBody(width: width, scroll: offset)
        if permissionBody.y + permissionBody.height > UILibrary.contentTop - 8,
            permissionBody.y < height
        {
            let target = state.permissionRequest.height(width: permissionBody.width)
            presentation.permissionHeight = motion.value(
                target, for: "permission.height", style: .gentle)
        }
        traceCollapse = [:]
        let traceBody = UILibrary.traceBody(width: width, scroll: offset)
        if traceBody.y + traceBody.height > UILibrary.contentTop - 8, traceBody.y < height {
            for entry in state.agents.trace.entries {
                traceCollapse[entry.span.id] = min(
                    1,
                    max(
                        0,
                        motion.value(
                            state.agents.trace.closed.contains(entry.span.id) ? 0 : 1,
                            for: "trace.collapse." + entry.span.id, style: .gentle)))
            }
        }
        presentation.traceCollapse = traceCollapse
        if UILibrary.sidebarWidth(width) > 0 {
            let selected = UILibrary.navigationSelection(
                state, width: width, height: height, scroll: offset)
            let body = UILibrary.sidebarRect(width: width, height: height)
            // A rejected requested item already returned the automatic selection;
            // clearing it cannot change this frame's result.
            if navigationSpring == nil, let requested = state.navigationSelected,
                selected?.itemID != requested
            {
                state.navigationSelected = nil
            }
            for group in UILibrary.navigationGroups {
                presentation.navigationProgress[group.id] = min(
                    1,
                    max(
                        0,
                        motion.value(
                            group.id == selected?.groupID ? 1 : 0, for: "nav.expand." + group.id,
                            style: .gentle)))
            }
            if navigationLast != selected?.itemID {
                navigationLast = selected?.itemID
                navigationFollowing = true
            }
            if navigationFollowing {
                state.navigationScroll = UIScrollNavigation.reveal(
                    selected?.itemID, in: UILibrary.navigationGroups, height: body.height,
                    scroll: state.navigationScroll, progress: presentation.navigationProgress)
                if UILibrary.navigationGroups.allSatisfy({
                    presentation.navigationProgress[$0.id] == ($0.id == selected?.groupID ? 1 : 0)
                }) {
                    navigationFollowing = false
                }
            }
            // Expansion already animates row geometry. A second position spring
            // would leave the active indicator trailing behind manual scrolling.
            presentation.navigationSelectionY = UIScrollNavigation.selectionY(
                UILibrary.navigationGroups, selected: selected?.itemID,
                progress: presentation.navigationProgress)
        }
        if state.reviewMachine.isAnimating(
            at: now, reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        {
            let box = UILibrary.card(71, width: width, scroll: offset)
            if box.y + box.height > UILibrary.contentTop - 8, box.y < height {
                animateContinuously()
            }
        }
        if visibleComponents.contains(48) {
            let pageCard = UILibrary.card(48, width: width, scroll: offset)
            let pageArea = Rect(pageCard.x + 20, pageCard.y + 96, pageCard.width - 40, 32)
            presentation.paginationX = motion.value(
                UIPagination(page: state.page, total: 20).indicator(in: pageArea).x,
                for: "pagination.indicator",
                style: .gentle)
        }
        if visibleComponents.contains(54) {
            let bannerCard = UILibrary.card(54, width: width, scroll: offset)
            presentation.bannerHeight = motion.value(
                UIBannerLayout(
                    UILibrary.bannerText(long: state.bannerLong),
                    in: Rect(0, 0, bannerCard.width - 40, 0)
                )
                .bounds.height, for: "banner.height", style: UIBanner.motionStyle)
        }
        taskPositions = presentation.taskPositions
        sortPositions = presentation.sortPositions
        surface.focusedImage = state.focusedValue
        placeGhostInput(width: width, height: height)
        placeFormInputs(width: width, height: height)
        hostLifecycle.synchronize(width: width, height: height, at: now)
        let nativeInputs = hostLifecycle.nativeInputs()
        var options = GalleryRenderOptions()
        options.nativeField = true
        options.nativeRowSearch = rowHost.usesNativeSearch
        options.nativeInputs = [
            .collaboration: nativeInputs[.collaboration] ?? [],
            .overlays: nativeInputs[.overlay] ?? [], .pages: nativeInputs[.pages] ?? [],
            .layout: nativeInputs[.layout] ?? [], .data: nativeInputs[.data] ?? [],
            .composite: nativeInputs[.composite] ?? [], .forms: nativeInputs[.formWorkflow] ?? [],
            .containers: nativeInputs[.container] ?? [],
        ]
        options.ownerAvailability = [
            .overlays: overlayOwnerAvailable, .pages: pageOwnerAvailable,
            .maps: mapRunOwnerAvailable, .layout: layoutOwnerAvailable,
            .media: mediaOwnerAvailable, .data: dataOwnerAvailable,
            .composite: compositeOwnerAvailable, .showcase: compositeOwnerAvailable,
            .containers: compositeOwnerAvailable, .forms: formWorkflowOwnerAvailable,
        ]
        options.ghostHorizontalScroll = ghostHorizontalScroll
        options.preparedDocuments = surface.preparedDocuments
        options.defersDocumentPreparation = true
        let frame = UILibrary.prepare(
            state: &state, width: width, height: height, scroll: offset,
            options: options, presentation: presentation)
        list = UILibrary.draw(frame)
        if pageOwnerAvailable {
            pagesHost.drawOverlays(
                focused: state.focusedValue, hovered: state.hoveredValue, into: &list)
        }
        if !mediaHost.isModal, !state.drawerOpen, (presentation.drawerProgress ?? 0) <= 0.001 {
            list.commands.append(.icon(SurfaceChrome.closeIcon(width: width), .close, .muted))
            list.hits.append(
                HitRegion(
                    SurfaceChrome.closeTarget(width: width), .windowClose,
                    accessibilityLabel: "Close UI Library")
            )
        }
        let rect = UILibrary.emailRect(width: width, scroll: offset)
        email.isHidden = rect.y < UILibrary.contentTop - 8 || rect.y + rect.height > height
        email.frame = NSRect(x: rect.x + 12, y: rect.y + 7, width: rect.width - 44, height: 22)
        if email.isHidden, let editor = email.currentEditor(), window?.firstResponder === editor {
            window?.makeFirstResponder(surface)
        }
        let area = UITextAreaLayout(in: UILibrary.objectiveRect(width: width, scroll: offset))
        let hidden =
            area.field.y < UILibrary.contentTop - 8 || area.field.y + area.field.height > height
        if hidden, objective.focused { window?.makeFirstResponder(surface) }
        objective.place(in: area.editor, hidden: hidden)
        let tags = UILibrary.tagLayout(state, width: width, scroll: offset)
        tagsInput.place(
            in: tags.editor,
            hidden: tags.editor.y < UILibrary.contentTop - 8
                || tags.editor.y + tags.editor.height > height)
        codeInput.place(
            UIOneTimeCodeLayout(
                in: UILibrary.codeRect(width: width, scroll: offset),
                offsets: presentation.codeOffsets,
                horizontalOffset: presentation.codeErrorOffset),
            viewport: Rect(
                0, UILibrary.contentTop - 8, width, max(0, height - UILibrary.contentTop + 8)))
        func visible(_ rect: Rect) -> Bool {
            rect.y >= UILibrary.contentTop - 8 && rect.y + rect.height <= height
        }
        let secretCard = UILibrary.card(34, width: width, scroll: offset)
        let secret = UISecretFieldLayout(
            in: Rect(secretCard.x + 20, secretCard.y + 76, secretCard.width - 40, 40))
        secretInput.place(in: secret.editor, hidden: !visible(secret.field))
        state.passwordRevealed = secretInput.revealed
        let colorCard = UILibrary.card(35, width: width, scroll: offset)
        let color = UIColorPickerLayout(
            in: Rect(colorCard.x + 20, colorCard.y + 76, colorCard.width - 40, 160))
        colorInput.place(in: color.editor, hidden: !visible(color.field))
        let phoneCard = UILibrary.card(39, width: width, scroll: offset)
        let phone = UIPhoneInputLayout(
            in: Rect(phoneCard.x + 20, phoneCard.y + 76, phoneCard.width - 40, 40))
        phoneInput.field.placeholderString = state.phone.placeholder
        phoneInput.place(in: phone.editor, hidden: !visible(phone.field))
        let currencyCard = UILibrary.card(40, width: width, scroll: offset)
        let currency = UICurrencyInputLayout(
            in: Rect(currencyCard.x + 20, currencyCard.y + 76, currencyCard.width - 40, 40))
        currencyInput.field.placeholderString = state.currency.placeholder
        currencyInput.place(in: currency.editor, hidden: !visible(currency.field))
        let fileCard = UILibrary.card(36, width: width, scroll: offset)
        let drop = UIFileInputLayout(
            in: Rect(fileCard.x + 20, fileCard.y + 76, fileCard.width - 40, 180),
            count: state.files.items.count
        ).drop
        fileInput.place(in: drop, hidden: !visible(drop))
        let taskCard = UILibrary.card(50, width: width, scroll: offset)
        let taskLayout = UITaskListLayout(
            in: Rect(taskCard.x + 20, taskCard.y + 76, taskCard.width - 40, 168))
        let shake = UITaskList.errorOffset(
            at: now, began: state.taskErrorAt,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        taskInput.place(
            in: Rect(
                taskLayout.editor.x + shake, taskLayout.editor.y, taskLayout.editor.width,
                taskLayout.editor.height),
            hidden: !visible(taskLayout.field))
        placePermissionEditors(presentation, width: width, height: height)
        placeInlineEdit(width: width, height: height)
        placeHierarchyInputs(presentation, width: width, height: height)
        updateFormPopupOcclusion(width: width, height: height)
        refreshPlaygroundInputColors()
        if !mediaHost.isModal, let toast = feedbackToast {
            let r = Rect(
                max(16, (width - min(430, width - 32)) / 2), height - 64, min(430, width - 32), 44)
            list.commands.append(.rounded(r, 10, .raised))
            list.commands.append(.roundedStroke(r, 10, 1, .line))
            list.text(
                toast, r.x + 12, r.y + 17, max(0, r.width - 24), size: 12, ink: feedbackToastInk)
        }
        if !mediaHost.isModal, let toast = tagsToast {
            let r = Rect(max(16, width - 340), height - 74, min(324, width - 32), 52)
            list.commands.append(.rounded(r, 8, .raised))
            list.commands.append(.roundedStroke(r, 8, 1, .line))
            list.text(
                toast, r.x + 12, r.y + 18,
                r.width - (state.tagsOverTime.lastDeleted == nil ? 24 : 92), size: 12,
                ink: .text)
            if state.tagsOverTime.lastDeleted != nil {
                UIControls.button(
                    "Undo", in: Rect(r.x + r.width - 72, r.y + 10, 62, 32), action: .choose,
                    value: "charts.tags.undo",
                    into: &list)
            }
        }
        let taskActive =
            state.tasks.items.contains { $0.insertedAt.map { now - $0 < 0.8 } ?? false }
            || !state.tasks.removals.isEmpty || (state.taskErrorAt.map { now - $0 < 0.35 } ?? false)
        if taskActive, taskCard.y + taskCard.height > UILibrary.contentTop - 8, taskCard.y < height
        {
            animateContinuously()
        }
        let sortCard = UILibrary.card(51, width: width, scroll: offset)
        if state.sortLiftedAt != nil, sortCard.y + sortCard.height > UILibrary.contentTop - 8,
            sortCard.y < height
        {
            animateContinuously()
        }
        let skeleton = UILibrary.card(37, width: width, scroll: offset)
        let skeletonVisible =
            skeleton.y + 76 >= UILibrary.contentTop - 8 && skeleton.y + 208 <= height
        if skeletonVisible, !state.skeletonReady, !closed {
            if skeletonTask == nil { startSkeleton() }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { animateContinuously() }
        } else if !skeletonVisible {
            skeletonTask?.cancel()
            skeletonTask = nil
        }
        if state.files.reading, visible(drop),
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        {
            animateContinuously()
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for (index, began, duration) in [
                (25, state.ratingChosenAt, 0.65), (41, state.like.changedAt, 0.6),
                (42, state.celebrationBegan, UIConfetti.duration),
            ] {
                let card = UILibrary.card(index, width: width, scroll: offset)
                if let began, ProcessInfo.processInfo.systemUptime - began < duration,
                    card.y + card.height > UILibrary.contentTop - 8, card.y < height
                {
                    animateContinuously()
                }
            }
        }
        drawerPresented = (presentation.drawerProgress ?? 0) > 0.001 || state.drawerOpen
        let modal =
            drawerPresented || rowHost.isModal || overlayHost.isModal || mediaHost.isModal
            || containerHost.isModal
        let modalTitle =
            containerHost.isModal
            ? "Keyboard shortcuts"
            : mediaHost.isModal
                ? "Image viewer"
                : overlayHost.modalTitle
                    ?? (drawerPresented
                        ? "Preferences" : (rowHost.isModal ? "Commit details" : "UI Library"))
        if drawerAccessibility != modal || overlayAccessibilityTitle != modalTitle {
            overlayAccessibilityTitle = modalTitle
            drawerAccessibility = modal
            window?.setAccessibilityModal(modal)
            window?.setAccessibilitySubrole(modal ? .dialog : .standardWindow)
            window?.setAccessibilityTitle(modalTitle)
        }
        if drawerPresented {
            for view in surface.subviews { view.isHidden = true }
        }
        if tooltipIntent.state.isAnimating(at: presentation.hintTime)
            || profileIntent.state.isAnimating(at: presentation.hintTime)
        {
            animateContinuously()
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for (index, key) in ["donut", "gauge", "spark", "heat", "stats"].enumerated() {
                let card = UILibrary.card(55 + index, width: width, scroll: offset)
                if let began = state.compactSeen[key], now - began < 1.2,
                    card.y + card.height > UILibrary.contentTop - 8, card.y < height
                {
                    animateContinuously()
                }
            }
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for (key, index) in [
                ("bubble", 62), ("bars", 63), ("calendar", 64), ("waterfall", 67), ("radar", 68),
                ("funnel", 69),
                ("bullet", 70), ("stacked", 75), ("histogram", 76), ("candles", 77), ("errors", 78),
                ("box", 79),
                ("density", 80), ("regression", 81), ("forest", 82), ("polar", 83), ("treemap", 84),
                ("forecast", 85),
                ("combo", 86), ("sparks", 87), ("sankey", 93),
            ] {
                let card = UILibrary.card(index, width: width, scroll: offset)
                if let began = state.compactSeen[key], now - began < 1.2,
                    card.y + card.height > UILibrary.contentTop - 8, card.y < height
                {
                    animateContinuously()
                }
            }
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for (i, key) in UILibrary.catalogKeys.enumerated() {
                let card = UILibrary.card(84 + i, width: width, scroll: offset)
                if let began = state.catalog.changedAt[key], now - began < 0.9,
                    card.y + card.height > UILibrary.contentTop - 8, card.y < height
                {
                    animateContinuously()
                }
            }
        }
        let dataCard = UILibrary.card(61, width: width, scroll: offset)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for (i, key) in (UILibrary.statisticsKeys + UILibrary.inferenceKeys).enumerated() {
                let card = UILibrary.card(78 + i, width: width, scroll: offset)
                if let began = state.statistics.changedAt[key], now - began < 0.7,
                    card.y + card.height > UILibrary.contentTop - 8, card.y < height
                {
                    animateContinuously()
                }
            }
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            dataCard.y + dataCard.height > UILibrary.contentTop - 8, dataCard.y < height,
            state.timeline.entries.contains(where: {
                ($0.insertedAt.map { now - $0 < 0.9 } ?? false)
                    || ($0.removedAt.map { now - $0 < 0.9 } ?? false)
            })
        {
            animateContinuously()
        }
        let statCard = UILibrary.card(59, width: width, scroll: offset)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            statCard.y + statCard.height > UILibrary.contentTop - 8, statCard.y < height,
            let began = state.statAt,
            now - began < 0.8
        {
            animateContinuously()
        }
        let codeCard = UILibrary.card(30, width: width, scroll: offset)
        if let began = state.codeSuccessBegan,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            ProcessInfo.processInfo.systemUptime - began < 0.65,
            codeCard.y + codeCard.height > UILibrary.contentTop - 8, codeCard.y < height
        {
            animateContinuously()
        }
        if let began = state.codeFailureBegan,
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            ProcessInfo.processInfo.systemUptime - began < UIOneTimeCodeField.rejectionDuration,
            codeCard.y + codeCard.height > UILibrary.contentTop - 8, codeCard.y < height
        {
            animateContinuously()
        }
        let content = UILibrary.card(15, width: width, scroll: offset)
        if state.contentState == .loading, content.y + content.height > UILibrary.contentTop - 8,
            content.y < height
        {
            animateContinuously()
        }
        let editor = UILibrary.card(18, width: width, scroll: offset)
        if !state.editorExampleClosed, state.editorStatus == .saving,
            editor.y + editor.height > UILibrary.contentTop - 8, editor.y < height
        {
            animateContinuously()
        }
        let hex = UILibrary.card(19, width: width, scroll: offset)
        if !state.hexExampleClosed, state.hexStatus == .saving,
            hex.y + hex.height > UILibrary.contentTop - 8,
            hex.y < height
        {
            animateContinuously()
        }
        let feedback = UILibrary.card(7, width: width, scroll: offset)
        if state.feedbackIndex == 0, feedback.y + feedback.height > UILibrary.contentTop - 8,
            feedback.y < height
        {
            animateContinuously()
        }
    }
}
