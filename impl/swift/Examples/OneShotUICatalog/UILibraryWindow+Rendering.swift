import StingAppKit
import AppKit
@testable import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport
import os

@MainActor final class UILibraryPerformanceTrace {
    private let log = OSLog(subsystem: "dev.lantos.oneshotui.catalogqa", category: .pointsOfInterest)
    var enabled = false
    private var recording = false
    private var renderedCards = Set<Int>()

    func draw(_ frame: UILibrary.PreparedFrame, scroll: Double, on surface: SurfaceCanvas)
        -> DisplayList
    {
        let shouldRecord = enabled && log.signpostsEnabled
        if shouldRecord != recording {
            recording = shouldRecord
            if shouldRecord {
                surface.onFrameSubmitted = { [log] _, duration in
                    os_signpost(.event, log: log, name: "Catalog Frame Submitted",
                        "CPU %{public}.2f ms", duration * 1000)
                }
                surface.onFramePresented = { [log] time in
                    os_signpost(.event, log: log, name: "Catalog Frame Presented",
                        "Uptime %{public}.6f s", time)
                }
            } else {
                surface.onFrameSubmitted = nil
                surface.onFramePresented = nil
                renderedCards.removeAll()
            }
        }
        guard shouldRecord else { return UILibrary.draw(frame) }

        var visible = Set<Int>()
        let list = UILibrary.draw(frame) { id, _ in _ = visible.insert(id) }
        for id in visible.subtracting(renderedCards).sorted() {
            let card = frame.geometry.card(id, scroll: scroll)
            os_signpost(.event, log: log, name: "Catalog Card Entered",
                "%{public}@ (id %{public}ld), x %{public}.1f, y %{public}.1f, width %{public}.1f, height %{public}.1f",
                UILibrary.componentTitles[id], id, card.x, card.y, card.width, card.height)
        }
        for id in renderedCards.subtracting(visible).sorted() {
            os_signpost(.event, log: log, name: "Catalog Card Left",
                "%{public}@ (id %{public}ld)", UILibrary.componentTitles[id], id)
        }
        renderedCards = visible
        return list
    }
}

extension UILibraryWindow {
    // The binary palette and canvas preview theme are applied during native
    // synchronization. Their model placement samples the theme afterward.
    private static let preparedGalleryOwners: Set<GalleryOwnerID> = [
        .dates, .diagrams, .collaboration, .overlays, .pages, .maps, .layout, .media,
        .showcase, .containers, .forms,
    ]

    func renderGallery(
        _ list: inout DisplayList, width: Double, height: Double, at now: Double
    ) {
        let previousPlacements = preparedHostPlacements
        preparedHostPlacements = [:]
        defer { preparedHostPlacements = previousPlacements }
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let preparedOwnerOffset = prepareGalleryOwners(
            width: width, height: height, at: now, reducedMotion: reducedMotion)
        placeGhostInput(width: width, height: height)
        placeFormInputs(width: width, height: height)
        hostLifecycle.synchronize(width: width, height: height, at: now)

        // Native focus can reveal another card while editors synchronize.
        // Sample presentation and drawing from the offset it leaves behind.
        let frameScroll = offset
        markVisibleCharts(width: width, height: height, scroll: frameScroll, at: now)
        updateHints(width: width, height: height)
        let visibleComponents = UILibrary.geometry(width: width).visibleComponents(
            height: height, scroll: frameScroll)
        let presentation = galleryPresentation(
            width: width, height: height, scroll: frameScroll, at: now,
            visibleComponents: visibleComponents, reducedMotion: reducedMotion)
        taskPositions = presentation.taskPositions
        sortPositions = presentation.sortPositions
        surface.focusedImage = state.focusedValue

        let options = galleryRenderOptions(
            ownersPreparedForFrame: preparedOwnerOffset == frameScroll)
        let frame = UILibrary.prepare(
            state: &state, width: width, height: height, scroll: frameScroll,
            options: options, presentation: presentation)
        list = performanceTrace.draw(frame, scroll: frameScroll, on: surface)
        drawGalleryChrome(into: &list, width: width, presentation: presentation)
        let fileDropVisible = placeSpecimenInputs(
            presentation, width: width, height: height, scroll: frameScroll,
            at: now, reducedMotion: reducedMotion)
        drawGalleryToasts(into: &list, width: width, height: height)
        updateGalleryAccessibility(presentation)
        updateGalleryAnimations(
            width: width, height: height, scroll: frameScroll, at: now,
            fileDropVisible: fileDropVisible, reducedMotion: reducedMotion)
    }

    // Native focus and modal changes can alter placement during synchronization.
    // Repeat preparation only for the owners whose frame context actually changes.
    func needsHostPreparation(
        _ owner: UILibraryHostLifecycle.ID, for placement: GalleryPlacementContext
    ) -> Bool {
        guard preparedHostPlacements != nil else { return true }
        guard preparedHostPlacements?[owner] != placement else { return false }
        preparedHostPlacements?[owner] = placement
        return true
    }

    private func prepareGalleryOwners(
        width: Double, height: Double, at now: Double, reducedMotion: Bool
    ) -> Double {
        state.themeLabel = playgroundAppearance.theme.title
        let windowSize = NSSize(width: width, height: height)
        if inputViewport != .zero, inputViewport != windowSize {
            cancelSliderAndSignatureInteractions(closePicker: true, at: now)
        }
        inputViewport = windowSize
        advanceGalleryNavigation(width: width, height: height, at: now)
        advanceCatalog(width: width, height: height, at: now)
        advanceGraphs(width: width, height: height, at: now)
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
        advanceAgents(width: width, height: height, at: now)
        let preparedOwnerOffset = offset
        hostLifecycle.prepare(width: width, height: height, at: now)
        advanceComponentPorts(width: width, height: height, at: now, reducedMotion: reducedMotion)
        return preparedOwnerOffset
    }

    private func advanceGalleryNavigation(width: Double, height: Double, at now: Double) {
        let targetOffset = navigationCardTarget.map {
            UILibrary.navigationScrollTarget($0, width: width, height: height)
        }
        if var spring = navigationSpring {
            if let targetOffset, abs(spring.target - targetOffset) > 0.001 {
                spring.retarget(targetOffset, at: now)
            }
            spring.advance(to: now)
            offset = spring.value
            navigationSpring = spring.isAnimating ? spring : nil
        } else if let targetOffset {
            offset = targetOffset
        }
        if navigationSpring == nil {
            navigationCardTarget = nil
        } else {
            animateContinuously()
        }
        let maxOffset = max(0, UILibrary.contentHeight(width: width) - height)
        offset = min(max(0, offset), maxOffset)
    }

    private func markVisibleCharts(width: Double, height: Double, scroll: Double, at now: Double) {
        for (key, index) in UILibrary.chartComponentIDs where state.compactSeen[key] == nil {
            let body: Rect
            if index < 60 {
                body = UILibrary.card(index, width: width, scroll: scroll)
            } else if index >= 67 {
                body = UILibrary.comparisonBody(index, width: width, scroll: scroll)
            } else {
                body = UILibrary.moreBody(index, width: width, scroll: scroll)
            }
            guard crossesGalleryViewport(body, height: height) else { continue }
            state.compactSeen[key] = now
        }
    }

    private func galleryPresentation(
        width: Double, height: Double, scroll: Double, at now: Double,
        visibleComponents: Set<Int>, reducedMotion: Bool
    ) -> UILibraryPresentation {
        var presentation = UILibraryPresentation(
            state: state, pressed: surface.pressedHit?.value, hovered: state.hoveredValue,
            at: reducedMotion ? 0 : now,
            motion: &motion,
            reduceMotion: reducedMotion,
            visibleComponents: visibleComponents, previous: interactions)
        interactions = presentation.interactions
        presentation.hintTime = now
        let permissionBody = UILibrary.permissionRequestBody(width: width, scroll: scroll)
        if crossesGalleryViewport(permissionBody, height: height) {
            let target = state.permissionRequest.height(width: permissionBody.width)
            presentation.permissionHeight = motion.value(
                target, for: "permission.height", style: .gentle)
        }
        traceCollapse = [:]
        let traceBody = UILibrary.traceBody(width: width, scroll: scroll)
        if crossesGalleryViewport(traceBody, height: height) {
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
        updateGallerySidebar(&presentation, width: width, height: height, scroll: scroll)
        if visibleComponents.contains(48) {
            let pageCard = UILibrary.card(48, width: width, scroll: scroll)
            let pageArea = Rect(pageCard.x + 20, pageCard.y + 96, pageCard.width - 40, 32)
            presentation.paginationX = motion.value(
                UIPagination(page: state.page, total: 20).indicator(in: pageArea).x,
                for: "pagination.indicator",
                style: .gentle)
        }
        if visibleComponents.contains(54) {
            let bannerCard = UILibrary.card(54, width: width, scroll: scroll)
            presentation.bannerHeight = motion.value(
                UIBannerLayout(
                    UILibrary.bannerText(long: state.bannerLong),
                    in: Rect(0, 0, bannerCard.width - 40, 0)
                )
                .bounds.height, for: "banner.height", style: UIBanner.motionStyle)
        }
        return presentation
    }

    private func updateGallerySidebar(
        _ presentation: inout UILibraryPresentation, width: Double, height: Double, scroll: Double
    ) {
        guard UILibrary.sidebarWidth(width) > 0 else { return }
        let selected = UILibrary.navigationSelection(
            state, width: width, height: height, scroll: scroll)
        let sidebar = UILibrary.sidebarRect(width: width, height: height)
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
                selected?.itemID, in: UILibrary.navigationGroups, height: sidebar.height,
                scroll: state.navigationScroll, progress: presentation.navigationProgress)
            if UILibrary.navigationGroups.allSatisfy({
                presentation.navigationProgress[$0.id] == ($0.id == selected?.groupID ? 1 : 0)
            }) {
                navigationFollowing = false
            }
        }
    }

    private func galleryRenderOptions(ownersPreparedForFrame: Bool) -> GalleryRenderOptions {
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
        // A focus reveal can scroll while the native inputs synchronize.
        // In that case place the owners against the final frame offset.
        if ownersPreparedForFrame {
            options.preparedOwners = Self.preparedGalleryOwners
        }
        return options
    }

    private func drawGalleryChrome(
        into list: inout DisplayList, width: Double, presentation: UILibraryPresentation
    ) {
        if pageOwnerAvailable {
            pagesHost.drawOverlays(
                focused: state.focusedValue, hovered: state.hoveredValue, into: &list)
        }
        if !mediaHost.isModal, !state.drawerOpen, (presentation.drawerProgress ?? 0) <= 0.001 {
            list.commands.append(.icon(SurfaceChrome.closeIcon(width: width), .close, .muted))
            list.hits.append(
                HitRegion(
                    SurfaceChrome.closeTarget(width: width), .windowClose,
                    accessibility: .init(label: "Close UI Library"))
            )
        }
    }

    private func placeSpecimenInputs(
        _ presentation: UILibraryPresentation, width: Double, height: Double, scroll: Double,
        at now: Double, reducedMotion: Bool
    ) -> Bool {
        let rect = UILibrary.emailRect(width: width, scroll: scroll)
        let emailHidden = rect.y < UILibrary.contentTop - 8 || rect.y + rect.height > height
        if email.isHidden != emailHidden { email.isHidden = emailHidden }
        if !emailHidden {
            let frame = NSRect(x: rect.x + 12, y: rect.y + 7, width: rect.width - 44, height: 22)
            if email.frame != frame { email.frame = frame }
        } else if let editor = email.currentEditor(), window?.firstResponder === editor {
            window?.makeFirstResponder(surface)
        }
        let area = UITextAreaLayout(in: UILibrary.objectiveRect(width: width, scroll: scroll))
        let hidden =
            area.field.y < UILibrary.contentTop - 8 || area.field.y + area.field.height > height
        if hidden, objective.focused { window?.makeFirstResponder(surface) }
        let textInk = playgroundAppearance.theme.resolve(.text)
        objective.place(area.editor, font: 13, ink: textInk, hidden: hidden)
        let tags = UILibrary.tagLayout(state, width: width, scroll: scroll)
        tagsInput.place(
            in: tags.editor, ink: textInk,
            hidden: tags.editor.y < UILibrary.contentTop - 8
                || tags.editor.y + tags.editor.height > height)
        let inputColor = playgroundInputColor
        codeInput.place(
            UIOneTimeCodeLayout(
                in: UILibrary.codeRect(width: width, scroll: scroll),
                offsets: presentation.codeOffsets,
                horizontalOffset: presentation.codeErrorOffset),
            viewport: Rect(
                0, UILibrary.contentTop - 8, width, max(0, height - UILibrary.contentTop + 8)),
            color: inputColor)
        func visible(_ rect: Rect) -> Bool {
            rect.y >= UILibrary.contentTop - 8 && rect.y + rect.height <= height
        }
        let secretCard = UILibrary.card(34, width: width, scroll: scroll)
        let secret = UISecretFieldLayout(
            in: Rect(secretCard.x + 20, secretCard.y + 76, secretCard.width - 40, 40))
        secretInput.place(in: secret.editor, hidden: !visible(secret.field))
        state.passwordRevealed = secretInput.revealed
        let colorCard = UILibrary.card(35, width: width, scroll: scroll)
        let color = UIColorPickerLayout(
            in: Rect(colorCard.x + 20, colorCard.y + 76, colorCard.width - 40, 160))
        colorInput.place(color.editor, font: 13, mono: true, ink: textInk, hidden: !visible(color.field))
        let phoneCard = UILibrary.card(39, width: width, scroll: scroll)
        let phone = UIPhoneInputLayout(
            in: Rect(phoneCard.x + 20, phoneCard.y + 76, phoneCard.width - 40, 40))
        let phonePlaceholder = state.phone.placeholder
        if phoneInput.field.placeholderString != phonePlaceholder {
            phoneInput.field.placeholderString = phonePlaceholder
        }
        phoneInput.place(in: phone.editor, hidden: !visible(phone.field))
        let currencyCard = UILibrary.card(40, width: width, scroll: scroll)
        let currency = UICurrencyInputLayout(
            in: Rect(currencyCard.x + 20, currencyCard.y + 76, currencyCard.width - 40, 40))
        let currencyPlaceholder = state.currency.placeholder
        if currencyInput.field.placeholderString != currencyPlaceholder {
            currencyInput.field.placeholderString = currencyPlaceholder
        }
        currencyInput.place(in: currency.editor, hidden: !visible(currency.field))
        let fileCard = UILibrary.card(36, width: width, scroll: scroll)
        let drop = UIFileInputLayout(
            in: Rect(fileCard.x + 20, fileCard.y + 76, fileCard.width - 40, 180),
            count: state.files.items.count
        ).drop
        fileInput.place(in: drop, hidden: !visible(drop))
        let taskCard = UILibrary.card(50, width: width, scroll: scroll)
        let taskLayout = UITaskListLayout(
            in: Rect(taskCard.x + 20, taskCard.y + 76, taskCard.width - 40, 168))
        let shake = UITaskList.errorOffset(
            at: now, began: state.taskErrorAt, reduceMotion: reducedMotion)
        taskInput.place(
            Rect(
                taskLayout.editor.x + shake, taskLayout.editor.y, taskLayout.editor.width,
                taskLayout.editor.height),
            font: 13, ink: textInk, hidden: !visible(taskLayout.field))
        placePermissionEditors(presentation, width: width, height: height)
        placeInlineEdit(width: width, height: height)
        placeHierarchyInputs(presentation, width: width, height: height)
        updateFormPopupOcclusion(width: width, height: height)
        refreshPlaygroundInputColors(inputColor)
        return visible(drop)
    }

    private func drawGalleryToasts(into list: inout DisplayList, width: Double, height: Double) {
        guard !mediaHost.isModal else { return }
        if let toast = feedbackToast {
            let r = Rect(
                max(16, (width - min(430, width - 32)) / 2), height - 64, min(430, width - 32), 44)
            list.commands.append(.rounded(r, 10, .raised))
            list.commands.append(.roundedStroke(r, 10, 1, .line))
            list.text(
                toast, r.x + 12, r.y + 17, max(0, r.width - 24), size: 12, ink: feedbackToastInk)
        }
        if let toast = tagsToast {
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
    }

    private func updateGalleryAccessibility(_ presentation: UILibraryPresentation) {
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
    }

    private func crossesGalleryViewport(_ rect: Rect, height: Double) -> Bool {
        rect.y + rect.height > UILibrary.contentTop - 8 && rect.y < height
    }

    private func updateGalleryAnimations(
        width: Double, height: Double, scroll: Double, at now: Double,
        fileDropVisible: Bool, reducedMotion: Bool
    ) {
        let geometry = UILibrary.geometry(width: width)
        func cardIsVisible(_ id: Int) -> Bool {
            crossesGalleryViewport(geometry.card(id, scroll: scroll), height: height)
        }
        func isRecent(_ start: Double?, duration: Double) -> Bool {
            guard let start else { return false }
            return now - start < duration
        }

        let skeleton = geometry.card(37, scroll: scroll)
        let skeletonVisible =
            skeleton.y + 76 >= UILibrary.contentTop - 8
            && skeleton.y + 208 <= height
        if !skeletonVisible {
            skeletonTask?.cancel()
            skeletonTask = nil
        } else if !state.skeletonReady, !closed, skeletonTask == nil {
            startSkeleton()
        }

        let taskAnimating =
            !state.tasks.removals.isEmpty
            || state.tasks.items.contains { isRecent($0.insertedAt, duration: 0.8) }
            || isRecent(state.taskErrorAt, duration: 0.35)
        let alwaysSampled =
            (taskAnimating && cardIsVisible(50))
            || (state.sortLiftedAt != nil && cardIsVisible(51))
            || tooltipIntent.state.isAnimating(at: now)
            || profileIntent.state.isAnimating(at: now)
            || (state.contentState == .loading && cardIsVisible(15))
            || (!state.editorExampleClosed && state.editorStatus == .saving && cardIsVisible(18))
            || (!state.hexExampleClosed && state.hexStatus == .saving && cardIsVisible(19))
            || (state.feedbackIndex == 0 && cardIsVisible(7))
        if alwaysSampled {
            animateContinuously()
            return
        }

        guard !reducedMotion else { return }
        if (skeletonVisible && !state.skeletonReady && !closed)
            || (state.files.reading && fileDropVisible)
            || (state.reviewMachine.isAnimating(at: now, reducedMotion: false) && cardIsVisible(71))
        {
            animateContinuously()
            return
        }

        func timedCardIsVisible(_ card: Int, since start: Double?, duration: Double) -> Bool {
            isRecent(start, duration: duration) && cardIsVisible(card)
        }
        let recentCardAnimation = [
            (25, state.ratingChosenAt, 0.65), (41, state.like.changedAt, 0.6),
            (42, state.celebrationBegan, UIConfetti.duration), (59, state.statAt, 0.8),
            (30, state.codeSuccessBegan, 0.65),
            (30, state.codeFailureBegan, UIOneTimeCodeField.rejectionDuration),
        ].contains { timedCardIsVisible($0.0, since: $0.1, duration: $0.2) }
        if recentCardAnimation || galleryChartIsAnimating(isVisible: timedCardIsVisible)
            || (cardIsVisible(61)
                && state.timeline.entries.contains {
                    isRecent($0.insertedAt, duration: 0.9) || isRecent($0.removedAt, duration: 0.9)
                })
        {
            animateContinuously()
        }
    }

    private func galleryChartIsAnimating(
        isVisible: (Int, Double?, Double) -> Bool
    ) -> Bool {
        // Motion IDs already map to the cards whose first appearance starts animation.
        if UILibrary.chartComponentIDs.contains(where: { key, card in
            isVisible(card, state.compactSeen[key], 1.2)
        }) {
            return true
        }
        if UILibrary.catalogKeys.enumerated().contains(where: { index, key in
            isVisible(84 + index, state.catalog.changedAt[key], 0.9)
        }) {
            return true
        }
        return (UILibrary.statisticsKeys + UILibrary.inferenceKeys).enumerated().contains {
            index, key in isVisible(78 + index, state.statistics.changedAt[key], 0.7)
        }
    }
}
