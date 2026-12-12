import StingAppKit
import AppKit
import StingProtocol
import StingRender

private enum NotificationLayout {
    static let rowHeight = 60.0
    static let listTop = 84.0
    static let footerReserve = 36.0
    static let actionWidth = 124.0
    static let titleTop = 12.0
    static let detailTop = 33.0

    static func viewport(width: Double, height: Double) -> Rect {
        Rect(
            16, listTop,
            max(0, width - 32),
            max(0, height - listTop - footerReserve))
    }

    static func maximumOffset(count: Int, height: Double) -> Double {
        let contentHeight = Double(count) * rowHeight
        return max(0, contentHeight - viewport(width: 0, height: height).height)
    }

    static func dismissTarget(in row: Rect) -> Rect {
        Rect(
            row.x + row.width - SurfaceChrome.controlSide - 2,
            row.y + 2, SurfaceChrome.controlSide, SurfaceChrome.controlSide)
    }
}

@MainActor
final class NotificationController: SurfaceWindowController {
    private let store: WorkspaceStore
    private let composerOperations: ComposerOperations?
    private var offset = 0.0
    private var selection = RowSelection()
    private var keys = NormalKeyState()
    private var renderedIDs: [String] = []
    private var reviewingID: String?
    private var reviewScroll = 0.0
    private var replyComposer: FloatingComposer?
    private var replyComposers: [String: FloatingComposer] = [:]
    private var replyResourceID: String?
    private var reviewWindows: [ResourceWindowController] = []
    private var selectedReviewPin: String?

    private weak var previousWindow: NSWindow?
    init(store: WorkspaceStore, composerOperations: ComposerOperations? = nil) throws {
        self.store = store
        self.composerOperations = composerOperations
        try super.init(title: "Notifications", width: 620, height: 420)
        surface.pixelScrollAction = { [weak self] pixels in self?.scroll(pixels) }
        store.observe(self) { [weak self] in
            self?.reconcile()
            self?.invalidate()
        }
        surface.keyAction = { [weak self] event in self?.key(event) ?? false }
        surface.keyEquivalentAction = { [weak self] event in
            guard !event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
                return false
            }
            return self?.key(event) ?? false
        }
        surface.selectAllAction = { [weak self] in
            guard let self, self.reviewingID == nil else { return }
            self.selection.selectAll(self.ids)
            self.invalidate()
        }
        surface.mouseAction = { [weak self] event, hit in
            guard let self, let hit, hit.action == .select else { return false }
            let gesture: RowSelection.Gesture =
                event.modifierFlags.contains(.shift)
                ? .extend : (event.modifierFlags.contains(.command) ? .toggle : .replace)
            self.selection.select(hit.value, gesture: gesture, visible: self.ids)
            self.invalidate()
            if gesture == .replace { self.openSelection() }
            return true
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func showWindow(_ sender: Any?) {
        if NSApp.keyWindow !== window { previousWindow = NSApp.keyWindow }
        keys.reset()
        if window?.isVisible != true, reviewingID == nil,
            let first = store.inbox.notices.first(where: \.isPending)
        {
            selection.replace(first.id)
            offset = 0
        }
        reconcile()
        super.showWindow(sender)
        window?.makeFirstResponder(surface)
    }
    override func close() {
        releaseReplyComposer()
        super.close()
        previousWindow?.makeKeyAndOrderFront(nil)
    }
    override func windowWillClose(_ notification: Notification) {
        reviewingID = nil
        releaseReplyComposer()
        super.windowWillClose(notification)
    }
    func reviewResource(_ id: String) {
        guard
            let notice = store.inbox.notices.first(where: {
                $0.kind == .review && $0.resourceID == id
            })
        else { return }
        selection.replace(notice.id)
        openSelection()
    }
    private func returnToInbox() {
        reviewingID = nil
        releaseReplyComposer()
        window?.makeFirstResponder(surface)
        invalidate()
    }

    private func releaseReplyComposer() {
        replyComposer?.hide()
        replyComposer = nil
        replyResourceID = nil
        pruneReplyComposers()
    }
    private func pruneReplyComposers() {
        replyComposers = replyComposers.filter {
            $0.value === replyComposer || $0.value.protectsDraft
        }
    }
    private func reconcile() {
        pruneReplyComposers()
        let notices = store.inbox.orderedNotices
        let ids = notices.map(\.id)
        selection.retain(Set(ids))
        if selection.focus == nil,
            let first = notices.first(where: { $0.isPending || !$0.read }) ?? notices.first
        {
            selection.replace(first.id)
        }
        offset = min(
            offset,
            NotificationLayout.maximumOffset(count: ids.count, height: surface.bounds.height))
    }
    private var ids: [String] { store.inbox.orderedNotices.map(\.id) }
    private func move(_ delta: Int, extend: Bool = false) {
        let ids = self.ids
        guard !ids.isEmpty else { return }
        let row = max(
            0, min(ids.count - 1, (ids.firstIndex(of: selection.focus ?? "") ?? 0) + delta))
        selection.select(
            ids[row], gesture: (extend || selection.visualRows) ? .extend : .replace, visible: ids)
        let y = Double(row) * NotificationLayout.rowHeight
        let visible = NotificationLayout.viewport(
            width: surface.bounds.width, height: surface.bounds.height
        ).height
        if y < offset {
            offset = y
        } else if y + NotificationLayout.rowHeight > offset + visible {
            offset = max(0, y + NotificationLayout.rowHeight - visible)
        }
        invalidate()
    }
    private func openSelection() {
        guard let id = selection.focus,
            let notice = store.inbox.notices.first(where: { $0.id == id })
        else { return }
        selection.replace(notice.id)
        reviewingID = notice.id
        reviewScroll = 0
        store.markNoticeRead(notice.id)
        invalidate()
    }
    private func act(_ action: NotificationAction) {
        switch action {
        case .open: openSelection()
        case .read: store.markNoticesRead(selection.ids)
        case .readAll: store.markNoticesRead()
        case .dismiss:
            let row = ids.firstIndex(of: selection.focus ?? "") ?? 0
            store.dismissNotices(selection.ids)
            if !ids.isEmpty { selection.replace(ids[min(row, ids.count - 1)]) }
            reconcile()
        case .approve, .decline:
            let targets = store.inbox.decisionIDs(selected: selection.ids, reviewing: reviewingID)
            store.respondToNotices(targets, approved: action == .approve)
        }
        invalidate()
    }
    private func key(_ event: NSEvent) -> Bool {
        if event.keyCode == 53 {
            if reviewingID != nil {
                returnToInbox()
                return true
            }
            if selection.visualRows {
                selection.toggleVisualRows()
                invalidate()
            } else {
                close()
            }
            return true
        }
        let text = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if reviewingID == nil, event.modifierFlags.contains(.command), text == "a" {
            selection.selectAll(ids)
            invalidate()
            return true
        }
        let special: [UInt16: String] = [
            36: "return", 49: "space", 51: "backspace", 123: "left", 124: "right", 125: "down",
            126: "up",
        ]
        let modifiers: [(NSEvent.ModifierFlags, String)] = [
            (.command, "cmd"), (.control, "ctrl"), (.option, "alt"), (.shift, "shift"),
        ]
        let chord =
            (modifiers.filter { event.modifierFlags.contains($0.0) }.map(\.1) + [
                special[event.keyCode] ?? text
            ]).joined(separator: "+")
        if let id = store.commandRegistry.resolve(chord, scope: .notifications),
            let action = NotificationAction(rawValue: id.rawValue)
        {
            keys.reset()
            if action == .approve || action == .decline {
                if !event.isARepeat { act(action) }
            } else if reviewingID == nil {
                act(action)
            }
            return true
        }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        if reviewingID != nil {
            if event.keyCode == 125 {
                scroll(60)
                return true
            }
            if event.keyCode == 126 {
                scroll(-60)
                return true
            }
            return false
        }
        if NamedKey(rawValue: chord) == .space || NamedKey(rawValue: chord) == .right {
            openSelection()
            return true
        }
        if NamedKey(rawValue: chord) == .backspace {
            act(.dismiss)
            return true
        }
        if let command = keys.consume(chord, registry: store.commandRegistry) {
            switch command.id {
            case .next, .nextArrow: move(command.count)
            case .previous, .previousArrow: move(-command.count)
            case .extendNext, .extendDown: move(command.count, extend: true)
            case .extendPrevious, .extendUp: move(-command.count, extend: true)
            case .firstRow: move(-ids.count)
            case .lastRow: move(ids.count)
            case .visualRows:
                selection.toggleVisualRows()
                invalidate()
            default: break
            }
        }
        return true
    }
    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        if let id = reviewingID, let notice = store.inbox.notices.first(where: { $0.id == id }) {
            renderReview(notice, into: &list, width: width, height: height)
            return
        }
        if reviewingID != nil {
            reviewingID = nil
            releaseReplyComposer()
        }
        let notices = store.inbox.orderedNotices
        let currentIDs = notices.map(\.id)
        let retainedIDs = Set(currentIDs)
        let orderChanged = currentIDs != renderedIDs.filter { retainedIDs.contains($0) }
        renderedIDs = currentIDs
        // A resize can happen without a store update. Keep the final row at the
        // bottom of the viewport instead of retaining the old scroll extent.
        offset = min(
            offset,
            NotificationLayout.maximumOffset(count: store.inbox.notices.count, height: height))
        let contentInset = SurfaceChrome.contentInset
        let actionX = width - contentInset - NotificationLayout.actionWidth
        let actionY = SurfaceChrome.headerHeight + 2
        let badge = store.inbox.badge
        let context = selection.ids.count > 1 ? " · \(selection.ids.count) selected" : ""
        list.text(
            badge.label + (notices.isEmpty ? "" : context), contentInset, actionY + 9,
            max(0, actionX - contentInset - 8), size: 11,
            ink: badge.needsDecision ? .warning : store.unreadCount > 0 ? .text : .muted)
        button(
            &list, Rect(actionX, actionY, NotificationLayout.actionWidth, 32),
            "Mark all read", .readAll, enabled: store.unreadCount > 0, variant: .ghost)
        list.commands.append(
            .line(
                contentInset, NotificationLayout.listTop - 6, width - contentInset,
                NotificationLayout.listTop - 6, 1, .line.opacity(0.6)))
        let viewport = NotificationLayout.viewport(width: width, height: height)
        let selected = notices.filter { selection.ids.contains($0.id) }
        var hints: [(CommandID, String)] = [(.noticeOpen, "Open"), (.noticeRead, "Read")]
        if selected.contains(where: { !$0.isPending }) { hints.append((.noticeDismiss, "Dismiss")) }
        if selected.contains(where: store.isActionable) {
            hints += [(.noticeApprove, "Approve"), (.noticeDecline, "Decline")]
        }
        let footer = hints.compactMap { id, label in
            store.commandRegistry.binding(for: id).map { $0 + " " + label }
        }.joined(separator: " · ")
        if !store.inbox.notices.isEmpty {
            list.commands.append(
                .line(
                    contentInset, height - 36, width - contentInset, height - 36, 1,
                    .line.opacity(0.6)))
            list.text(
                "V Select · " + footer, contentInset, height - 23, width - 2 * contentInset,
                size: 9, ink: .muted)
        }
        let contentHeight = Double(notices.count) * NotificationLayout.rowHeight
        if contentHeight > viewport.height, viewport.height > 0 {
            let thumbHeight = min(
                viewport.height, max(28, viewport.height * viewport.height / contentHeight))
            let thumbY =
                viewport.y + (viewport.height - thumbHeight) * offset
                / (contentHeight - viewport.height)
            list.commands.append(
                .rounded(Rect(width - 7, thumbY, 2, thumbHeight), 1, .muted.opacity(0.35)))
        }
        list.commands.append(.clip(viewport))
        defer { list.commands.append(.unclip) }
        if store.inbox.notices.isEmpty {
            UIControls.emptyState(
                "You’re all caught up", detail: "Updates and requests will appear here.",
                icon: .check, in: viewport, into: &list)
            return
        }
        var previousPosition = -NotificationLayout.rowHeight
        for (i, notice) in notices.enumerated() {
            // Snap insertions and attention changes. Dismissals keep the
            // surviving rows in order and can animate without crossing.
            let animated = motion.value(
                Double(i) * NotificationLayout.rowHeight, for: "notification:" + notice.id,
                style: .gentle, snap: orderChanged)
            // A batch dismissal can move adjacent cards by different distances.
            // Constrain spring overshoot so their painted and clickable rows
            // retain the same minimum gap throughout the transition.
            let position = max(previousPosition + NotificationLayout.rowHeight, animated)
            previousPosition = position
            let row = Rect(
                viewport.x, viewport.y + position - offset,
                viewport.width, NotificationLayout.rowHeight)
            guard row.y + row.height > viewport.y, row.y < viewport.y + viewport.height else {
                continue
            }
            let selected = selection.ids.contains(notice.id)
            let hovered = surface.hoveredHit.map { $0.value == notice.id } ?? false
            if selected || hovered {
                list.commands.append(.rounded(row, 6, .raised.opacity(selected ? 0.85 : 0.5)))
            }
            let dismissTarget = NotificationLayout.dismissTarget(in: row)
            let textX = row.x + 12
            let label: String
            switch notice.kind {
            case .finished: label = "Finished"
            case .failed, .error: label = "Failed"
            case .connection: label = "Connected"
            case .review: label = "Review"
            case .approval: label = notice.isPending ? "Awaiting approval" : "Resolved"
            }
            let title = notice.heading(in: store.index)
            list.text(
                title, textX, row.y + NotificationLayout.titleTop,
                max(0, dismissTarget.x - textX - 4), size: 12,
                ink: notice.isPending ? .warning : notice.read ? .muted : .text)
            let detail =
                notice.detail == "Ready to view"
                ? "Ready to open" : notice.detail.replacingOccurrences(of: "\n", with: " ")
            list.text(
                detail, textX, row.y + NotificationLayout.detailTop,
                max(0, row.x + row.width - textX - 112), size: 10, ink: .muted)
            let date: String
            if Calendar.current.isDateInToday(notice.createdAt) {
                date = notice.createdAt.formatted(date: .omitted, time: .shortened)
            } else if Calendar.current.isDateInYesterday(notice.createdAt) {
                date = "Yesterday"
            } else {
                date = notice.createdAt.formatted(date: .abbreviated, time: .omitted)
            }
            list.commands.append(
                .rightText(
                    Rect(row.x + row.width - 104, row.y + NotificationLayout.detailTop, 92, 14),
                    date, 9, .muted, false))
            let spoken =
                title + ", " + label + ", " + (notice.read ? "Read" : "Unread")
                + (selection.ids.contains(notice.id) ? ", selected" : "") + ". " + notice.detail
            list.hits.append(
                HitRegion(row.clipped(to: viewport), .select, notice.id, accessibility: .init(label: spoken))
            )
            guard !notice.isPending else { continue }
            let iconInset = (SurfaceChrome.controlSide - SurfaceChrome.iconSide) / 2
            if hovered || selection.focus == notice.id {
                list.commands.append(
                    .icon(dismissTarget.inset(iconInset + 1), .close, .muted.opacity(0.7)))
            }
            let visibleDismissTarget = dismissTarget.clipped(to: viewport)
            if visibleDismissTarget.width > 0, visibleDismissTarget.height > 0 {
                list.hits.append(
                    HitRegion(
                        visibleDismissTarget, .dismiss, notice.id,
                        accessibility: .init(label: "Dismiss " + notice.displayTitle)))
            }
        }
    }
    private func renderReview(
        _ notice: WorkspaceNotice, into list: inout DisplayList, width: Double, height: Double
    ) {
        button(&list, Rect(16, 46, 84, 32), "← Inbox", .noticeBack, variant: .ghost)
        list.text(notice.heading(in: store.index), 108, 55, max(0, width - 288), size: 12)
        if store.index.node(notice.resourceID) != nil {
            button(
                &list, Rect(width - 176, 46, 160, 32), "Open in workspace", .noticeWorkspace,
                variant: .ghost)
        }
        let node =
            notice.kind == .approval
            ? nil
            : notice.resourceID.flatMap { id in
                let root =
                    SessionIdentity.root(for: id, snapshot: store.snapshot, index: store.index)
                    ?? id
                return store.index.node(root)
        }
        let actionable = store.isActionable(notice)
        let footer = actionable ? 44.0 : 0
        var inputHeight = 0.0
        if let node {
            if replyResourceID != node.id {
                releaseReplyComposer()
                replyComposer = replyComposers[node.id]
                replyResourceID = node.id
            }
            if replyComposer == nil {
                do {
                    let composer = try FloatingComposer(
                        store: store, operations: composerOperations,
                        onEscape: { [weak self] in self?.returnToInbox() })
                    composer.mayPresentResults = { false }
                    composer.onClose = { [weak self] in self?.returnToInbox() }
                    composer.onDockChanged = { [weak self] in self?.invalidate() }
                    composer.onSubmitted = { [weak self] _, _ in
                        self?.reviewScroll = Double.greatestFiniteMagnitude
                        self?.invalidate()
                        Task { @MainActor [weak self] in self?.pruneReplyComposers() }
                    }
                    replyComposer = composer
                    replyComposers[node.id] = composer
                } catch {
                    list.text(
                        error.localizedDescription, 24, height - 28, width - 48, size: 10,
                        ink: .danger)
                }
            }
            inputHeight = min(
                max(100, replyComposer?.preferredDockHeight ?? 100), max(100, height * 0.45))
            replyComposer?.dock(
                in: surface,
                frame: NSRect(x: 0, y: height - inputHeight, width: width, height: inputHeight),
                resourceID: node.id, shellID: nil, focus: false)
        } else {
            releaseReplyComposer()
        }
        let body = Rect(12, 84, max(0, width - 24), max(0, height - 84 - inputHeight - footer))
        if let node {
            let notebook = Notebook(
                root: node, snapshot: store.snapshot, includeRoot: node.content.kind == .message,
                index: store.index)
            reviewScroll = notebook.scrollOffset(reviewScroll, in: body)
            notebook.draw(
                snapshot: store.snapshot, in: body, scroll: reviewScroll,
                selectedPinID: selectedReviewPin, into: &list)
        } else {
            let content = UIDialogContent(
                store.reviewMessage(notice),
                width: body.width, format: notice.kind == .approval ? .code : .markdown)
            reviewScroll = min(reviewScroll, max(0, content.height - body.height))
            content.draw(in: body, scroll: reviewScroll, into: &list)
        }
        guard actionable else { return }
        let y = body.y + body.height + 4
        button(
            &list, Rect(24, y, 104, 32), "Approve", .noticeApprove, value: notice.id, primary: true)
        button(
            &list, Rect(136, y, 104, 32), "Decline", .noticeDecline, value: notice.id,
            variant: .ghost)
    }

    override func scroll(_ delta: Double) {
        if reviewingID != nil {
            reviewScroll = max(0, reviewScroll + delta)
            invalidate()
            return
        }
        offset = min(
            NotificationLayout.maximumOffset(
                count: store.inbox.notices.count, height: surface.bounds.height),
            max(0, offset + delta))
        invalidate()
    }
    override func handle(_ hit: HitRegion) {
        switch hit.action {
        case .readAll: store.markNoticesRead()
        case .dismiss: store.dismissNotice(hit.value)
        case .select:
            selection.replace(hit.value)
            openSelection()
        case .noticeBack: returnToInbox()
        case .noticeWorkspace:
            if let id = reviewingID, let notice = store.inbox.notices.first(where: { $0.id == id })
            {
                close()
                store.openNotice(notice)
            }
        case .noticeApprove, .noticeDecline:
            guard hit.value == reviewingID else { return }
            act(hit.action == .noticeApprove ? .approve : .decline)
        case .chatPinToggle:
            guard let node = store.snapshot.node(hit.value) else { return }
            store.send(.setChatPin(id: node.id, pinned: node.chatPin?.isPinned != true))
        case .chatPinSelect:
            selectedReviewPin = PaneControlTarget.decode(hit.value)?.itemID
            invalidate()
        case .actionRaw, .actionResource, .chatOutputOpen:
            guard let node = store.snapshot.node(hit.value) else { return }
            let output =
                hit.action == .chatOutputOpen
                ? ChatPin.outputResource(node, in: store.snapshot) : node
            do {
                let reader = try ResourceWindowController(
                    store: store, id: output.id, view: hit.action == .actionRaw ? .text : .automatic
                )
                reader.didClose = { [weak self, weak reader] in
                    self?.reviewWindows.removeAll { $0 === reader }
                }
                reviewWindows.append(reader)
                reader.showWindow(nil)
            } catch { store.error = error.localizedDescription }
        default: break
        }
    }
}
