import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum CollaborationPose: String, CaseIterable {
        case commentsSource = "comments-source"
        case commentsReply = "comments-anchor-nudge-reply"
        case commentsResolved = "comments-resolved-undo"
        case presenceLive = "presence-own-cursor-glide"
        case presenceBell = "presence-bell-open"
        case inboxSource = "inbox-source-list"
        case inboxPending = "inbox-selected-pending"
        case inboxTyping = "inbox-typing"
        case inboxReplyDetails = "inbox-reply-details"
        case notificationsSource = "notifications-source"
        case notificationsNew = "notifications-new-shake"
        case notificationsCascade = "notifications-open-cascade"
        var card: Int {
            switch self {
            case .commentsSource, .commentsReply, .commentsResolved: 127
            case .presenceLive, .presenceBell: 128
            case .inboxSource, .inboxPending, .inboxTyping, .inboxReplyDetails: 129
            default: 130
            }
        }
        // Every sample and action lies on an integer logical 60 Hz frame.
        var frames: Int {
            switch self {
            case .commentsSource, .inboxSource, .notificationsSource: 48
            case .commentsReply: 66
            case .commentsResolved: 96
            case .presenceLive: 222
            case .presenceBell: 234
            case .inboxPending: 69
            case .inboxTyping: 114
            case .inboxReplyDetails: 222
            case .notificationsNew: 72
            case .notificationsCascade: 95
            }
        }
        var time: Double { Double(frames) / 60 }
    }
    private struct CollaborationRowEvidence: Codable {
        let owner, id, title, state: String
        let bounds: Rect?
        let progress: Double?
    }
    private struct CollaborationCursorEvidence: Codable {
        let id, name: String
        let target, displayed: UILivePresence.Point?
    }
    private struct CollaborationRequestEvidence: Codable {
        let generation: Int
        let conversation, message, text: String
    }
    private struct CollaborationBellEvidence: Codable {
        let owner: String
        let unread, shown: Int
        let open, mounted, animating: Bool
        let popup: Rect?
        let rotation, badge, panelOpacity: Double
        let digits: [Double]
    }
    private struct CollaborationEvidence: Codable {
        let file, pose, theme: String
        let coverageCards: [Int], catalogComponentCount, targetCard: Int
        let width, height, time, scroll: Double
        let commands, hits: Int
        let cards: [String: Rect]
        let states: [String: String], counts: [String: Int], clocks: [String: Double],
            deadlines: [String: Double]
        let rows: [CollaborationRowEvidence], cursors: [CollaborationCursorEvidence]
        let pendingProviders: [CollaborationRequestEvidence], bells: [CollaborationBellEvidence]
        let floatingBackdrops: [Rect], globalPopupClipsVerified: Bool?
        let undoProbeSucceeded: Bool?
    }
    private enum CollaborationRenderError: Error { case invalid(String) }

    /// Twelve genuine catalog poses × two widths × three palettes. The caller
    /// supplies a Metal device; only private offscreen textures are rendered.
    /// This fixture has no application/window/event/cursor/clipboard/network API.
    @MainActor static func renderCollaboration(to output: URL, device: MTLDevice) throws {
        guard UILibrary.componentCount >= 131 else {
            throw CollaborationRenderError.invalid("Expected at least131 integrated catalog cards")
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var evidence: [CollaborationEvidence] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for pose in CollaborationPose.allCases {
                    let height = 1400.0,
                        viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    prepareCollaborationBackground(&state, width: width, viewport: viewport)
                    var scroll = placeCollaborationFrame(
                        &state, width: width, height: height, viewport: viewport, pose: pose, at: 0)
                    for frame in 1...pose.frames {
                        let now = Double(frame) / 60
                        scroll = placeCollaborationFrame(
                            &state, width: width, height: height, viewport: viewport, pose: pose,
                            at: now)
                        try applyCollaborationActions(
                            pose, frame: frame, to: &state, width: width, scroll: scroll, at: now)
                        scroll = placeCollaborationFrame(
                            &state, width: width, height: height, viewport: viewport, pose: pose,
                            at: now)
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = pose.time
                    presentation.hintTime = pose.time
                    presentation.reduceMotion = false
                    try withCollaborationHeights(state: state, at: pose.time) {
                        let bodies = UILibrary.collaborationBodies(width: width, scroll: scroll)
                        guard let body = bodies[pose.card] else {
                            throw CollaborationRenderError.invalid(
                                "Missing actual collaboration body")
                        }
                        let card = UILibrary.card(pose.card, width: width, scroll: scroll),
                            overlap = card.clipped(to: viewport)
                        guard overlap.width > 0, overlap.height > 0, card.height > 0,
                            body.x == card.x + 20, body.y == card.y, body.width == card.width - 40
                        else {
                            throw CollaborationRenderError.invalid(
                                "Target card/body is not actually visible and placed")
                        }
                        let fullWidth = UILibrary.contentWidth(width) - UILibrary.inset * 2
                        if pose.card == 127 || pose.card == 129 {
                            guard abs(card.width - fullWidth) < 1e-8 else {
                                throw CollaborationRenderError.invalid(
                                    "Comments and inbox must span the full row")
                            }
                        } else if width == 1280 {
                            guard card.width < fullWidth else {
                                throw CollaborationRenderError.invalid(
                                    "Presence and notifications must retain ordinary column spans")
                            }
                        }
                        for index in 127...130 {
                            guard let expected = state.collaborationPorts.heights[index],
                                abs(UILibrary.card(index, width: width).height - expected) < 1e-8
                            else {
                                throw CollaborationRenderError.invalid(
                                    "Collaboration height snapshot is not shared")
                            }
                        }
                        let undo = try assertCollaborationPose(
                            pose, state: state, body: body, width: width)
                        // Fallback glyphs are intentionally drawn; no synthetic or
                        // live native editor is created by this offscreen fixture.
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            nativeField: false, presentation: presentation)
                        var overlays = DisplayList(width: width, height: height)
                        state.collaborationPorts.drawOverlays(viewport: viewport, into: &overlays)
                        let backdrops = overlays.commands.compactMap { command -> Rect? in
                            if case .backdrop(let r, _, _) = command { return r }
                            return nil
                        }
                        try assertCollaborationOverlays(
                            pose, list: list, overlays: overlays, backdrops: backdrops,
                            viewport: viewport, width: width, height: height)
                        let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard
                            let destination = CGImageDestinationCreateWithURL(
                                output.appendingPathComponent(name) as CFURL,
                                UTType.png.identifier as CFString, 1, nil)
                        else { throw CollaborationRenderError.invalid("PNG destination") }
                        CGImageDestinationAddImage(destination, image, nil)
                        guard CGImageDestinationFinalize(destination) else {
                            throw CollaborationRenderError.invalid("PNG write")
                        }
                        evidence.append(
                            collaborationEvidence(
                                state: state, pose: pose, file: name, theme: theme.rawValue,
                                width: width, height: height, scroll: scroll, bodies: bodies,
                                list: list, backdrops: backdrops, undo: undo))
                    }
                }
            }
        }
        guard evidence.count == 72 else {
            throw CollaborationRenderError.invalid(
                "Expected72 collaboration frames; got \(evidence.count)")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(evidence).write(
            to: output.appendingPathComponent("collaboration-fixtures.json"), options: .atomic)
        print(
            "Exported72 offscreen collaboration PNGs and logical evidence for cards127–130. These are bounded native poses, not browser pixel equivalence or all variants."
        )
    }

    private static func prepareCollaborationBackground(
        _ state: inout UILibraryState, width: Double, viewport: Rect
    ) {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(128, width: width).width - 40)
        state.tagsOverTime.prepare(width: full, at: 0, visible: false, reducedMotion: true)
        state.upgradePrompt.prepare(width: max(0, UILibrary.card(112, width: width).width - 40))
        state.upgradePrompt.advance(at: 0, visible: false, reducedMotion: true)
        state.advancedTabs.prepare(
            width: max(0, UILibrary.card(115, width: width).width - 40), viewportWidth: width,
            at: 0, visible: false, reducedMotion: true)
        state.toolbar.prepare(width: max(0, UILibrary.card(116, width: width).width - 40))
        state.toolbar.advance(at: 0, visible: false, reducedMotion: true)
        state.linksAsButtons.prepare(width: max(0, UILibrary.card(117, width: width).width - 40))
        state.linksAsButtons.advance(at: 0, visible: false, reducedMotion: true)
        state.asyncOptions.prepare(
            width: full, viewportWidth: width, viewportHeight: viewport.height, at: 0,
            comboVisible: false, multipleVisible: false, reducedMotion: true)
        state.emojiPicker.advance(at: 0, visible: false, reducedMotion: true)
        state.emojiPicker.prepare(width: column, viewportHeight: viewport.height)
        state.datePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        state.diagramPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
    }
    @discardableResult private static func placeCollaborationFrame(
        _ state: inout UILibraryState, width: Double, height: Double, viewport: Rect,
        pose: CollaborationPose, at now: Double
    ) -> Double {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(128, width: width).width - 40)
        // Settle exits using prior actual visibility before intrinsic sizing.
        // This API advances presentation only, never owned provider work.
        state.collaborationPorts.advancePresentation(at: now, reducedMotion: false)
        state.collaborationPorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport))
        var scroll = 0.0
        // First preparation observes actual body visibility. A second bounded
        // scope reflects any resulting layout extent before draw/input geometry.
        for _ in 0..<2 {
            scroll = withCollaborationHeights(state: state, at: now) {
                let scroll = UILibrary.navigationScrollTarget(
                    pose.card, width: width, height: height)
                state.collaborationPorts.prepare(
                    .init(
                        bodies: UILibrary.collaborationBodies(width: width, scroll: scroll),
                        viewport: viewport,
                        at: now,
                        reducedMotion: false))
                return scroll
            }
            state.collaborationPorts.measure(
                .init(
                    fullWidth: full,
                    columnWidth: column,
                    viewport: viewport))
        }
        return scroll
    }
    private static func applyCollaborationActions(
        _ pose: CollaborationPose, frame: Int, to state: inout UILibraryState, width: Double,
        scroll: Double, at now: Double
    ) throws {
        if frame == 60 {
            switch pose {
            case .commentsReply:
                guard
                    state.collaborationPorts.comments.activate(
                        "collab.comments.anchor.0.1", at: now)
                else { throw CollaborationRenderError.invalid("Source anchor activation rejected") }
                state.collaborationPorts.comments.input(
                    "  I’ll review the four-step flow.  ", thread: "t0")
                guard
                    state.collaborationPorts.comments.activate(
                        "collab.comments.thread.t0.reply", at: now,
                        createdAt: UILibraryChatInboxState.fixtureWallTime + now * 1000)
                else { throw CollaborationRenderError.invalid("Source reply rejected") }
            case .commentsResolved:
                guard
                    state.collaborationPorts.comments.activate(
                        "collab.comments.thread.t0.resolve", at: now)
                else { throw CollaborationRenderError.invalid("Resolve rejected") }
            case .inboxPending, .inboxTyping, .inboxReplyDetails:
                guard state.collaborationPorts.inbox.activate("chat.inbox.conversation.cm", at: now)
                else { throw CollaborationRenderError.invalid("Source Chris selection rejected") }
                state.collaborationPorts.inbox.setDraft("  Can you review the launch plan?  ")
                guard state.collaborationPorts.inbox.send(at: now) else {
                    throw CollaborationRenderError.invalid("Source inbox send rejected")
                }
            case .notificationsNew:
                guard
                    state.collaborationPorts.notifications.activate(
                        "overlays.notifications.simulate", at: now)
                else { throw CollaborationRenderError.invalid("Simulate new rejected") }
            case .notificationsCascade:
                guard
                    state.collaborationPorts.notifications.activate(
                        "overlays.notifications.trigger", at: now)
                else { throw CollaborationRenderError.invalid("Open notifications rejected") }
            default: break
            }
        }
        if frame == 90, pose == .notificationsCascade {
            guard
                state.collaborationPorts.notifications.activate(
                    "overlays.notifications.all", at: now)
            else { throw CollaborationRenderError.invalid("Mark all read rejected") }
        }
        if frame == 192, pose == .inboxReplyDetails {
            guard state.collaborationPorts.inbox.activate("chat.inbox.details", at: now) else {
                throw CollaborationRenderError.invalid("Conversation details rejected")
            }
        }
        if frame == 210, pose == .presenceLive || pose == .presenceBell {
            try withCollaborationHeights(state: state, at: now) {
                guard let body = UILibrary.collaborationBodies(width: width, scroll: scroll)[128],
                    let canvas = state.collaborationPorts.presence.canvasBounds(in: body)
                else { throw CollaborationRenderError.invalid("Actual presence canvas missing") }
                let point = UILivePresence.Point(
                    canvas.x + canvas.width * 0.62, canvas.y + canvas.height * 0.68)
                guard state.collaborationPorts.presence.pointer(point, in: body, at: now) else {
                    throw CollaborationRenderError.invalid("Injected canvas pointer rejected")
                }
                if pose == .presenceBell {
                    guard
                        state.collaborationPorts.presence.activate(
                            UILibraryLivePresenceState.bellID + ".trigger", at: now)
                    else { throw CollaborationRenderError.invalid("Presence bell rejected") }
                }
            }
        }
    }

    private static func assertCollaborationPose(
        _ pose: CollaborationPose, state: UILibraryState, body: Rect, width: Double
    ) throws -> Bool? {
        let ports = state.collaborationPorts, comments = ports.comments.model,
            presence = ports.presence.model, inbox = ports.inbox.model,
            notifications = ports.notifications.bell
        guard comments.me == "Alex Lee", comments.threads.map(\.id) == ["t0", "t1"],
            presence.people.map(\.name) == ["Alex Lee", "Bea Kim", "Chris Moe", "Dana Ng"],
            inbox.conversations.map(\.id) == ["bk", "cm", "dn", "ep"]
        else { throw CollaborationRenderError.invalid("Authored source people/threads changed") }
        let epsilon = 1e-8
        switch pose {
        case .commentsSource:
            guard comments.threads.map({ $0.messages.count }) == [2, 1], comments.hot == nil,
                comments.threads.allSatisfy({ !$0.resolved })
            else { throw CollaborationRenderError.invalid("Initial source comments changed") }
        case .commentsReply:
            guard comments.hot == "t0", comments.nudge(thread: "t0") < 0, comments.isAnimating,
                comments.threads[0].messages.count == 3,
                comments.threads[0].messages.last?.text == "I’ll review the four-step flow.",
                comments.drafts["t0"] == ""
            else {
                throw CollaborationRenderError.invalid(
                    "Anchor nudge and trimmed reply pose missing")
            }
        case .commentsResolved:
            guard comments.threads[0].resolved, ports.comments.inputs(in: body).count == 1,
                let toast = ports.comments.toasts.last, toast.exitAt == nil
            else {
                throw CollaborationRenderError.invalid("Resolved thread and Undo toast missing")
            }
            // Prove the rendered Undo control against a value copy, preserving
            // the resolved-with-Undo image rather than mutating its subject.
            var probe = ports.comments
            let undone = probe.activate("collab.comments.toast.\(toast.id).undo", at: pose.time)
            guard undone, !probe.model.threads[0].resolved,
                probe.model.threads[0].messages == comments.threads[0].messages,
                probe.toasts.last?.exitAt == pose.time
            else {
                throw CollaborationRenderError.invalid("Undo failed to restore the current thread")
            }
            return true
        case .presenceLive, .presenceBell:
            guard let mine = presence.mine, abs(mine.x - body.width * 0.62) < epsilon,
                abs(mine.y - 136) < epsilon, presence.mineOpacity > 1 - epsilon,
                ports.presence.randomDrawCount > 3,
                ports.presence.nextDeadline.map({ $0 > pose.time }) == true
            else {
                throw CollaborationRenderError.invalid(
                    "Injected own cursor or visible seeded demo missing")
            }
            guard
                presence.cursors.contains(where: { cursor in
                    guard let p = presence.displayedPosition(for: cursor.key) else { return false }
                    return abs(p.x - cursor.x * body.width) + abs(p.y - cursor.y * 200) > 0.5
                })
            else {
                throw CollaborationRenderError.invalid(
                    "Expected collaborator glide after seeded destinations")
            }
            if pose == .presenceBell {
                guard ports.presence.bell.isOpen, ports.presence.bell.rows.count == 3,
                    ports.presence.bell.unread == 2
                else {
                    throw CollaborationRenderError.invalid("Source presence bell panel missing")
                }
            }
        case .inboxSource:
            guard inbox.selectedID == "bk", inbox.conversations[0].unread == 2,
                inbox.pendingRequests.isEmpty
            else { throw CollaborationRenderError.invalid("Initial source inbox changed") }
            if body.width < 620 {
                guard inbox.layout?.mode == .narrow, inbox.layout?.thread == nil,
                    inbox.pane == .list
                else {
                    throw CollaborationRenderError.invalid(
                        "Narrow inbox must start with its source list")
                }
            }
        case .inboxPending:
            guard inbox.current?.id == "cm", inbox.current?.messages.count == 3,
                inbox.current?.messages.last?.status == .sending, inbox.pendingRequests.count == 1,
                ports.inbox.nextOwnerDeadline.map({ $0 > pose.time - epsilon }) == true
            else {
                throw CollaborationRenderError.invalid(
                    "Selected thread pending-delivery pose missing")
            }
        case .inboxTyping:
            guard inbox.current?.id == "cm", inbox.isTyping,
                inbox.current?.messages.last?.status == nil, inbox.pendingRequests.isEmpty,
                ports.inbox.nextOwnerDeadline.map({ $0 > pose.time - epsilon }) == true
            else { throw CollaborationRenderError.invalid("Owned completion/typing pose missing") }
        case .inboxReplyDetails:
            guard inbox.current?.id == "cm", inbox.current?.messages.count == 4,
                inbox.current?.messages.last?.from == .them, !inbox.isTyping, inbox.details,
                inbox.pendingRequests.isEmpty
            else { throw CollaborationRenderError.invalid("Causal reply/details pose missing") }
            if body.width < 860 {
                guard let overlay = inbox.layout?.overlay, let thread = inbox.layout?.thread,
                    abs(overlay.x + overlay.width - thread.x - thread.width) < epsilon
                else {
                    throw CollaborationRenderError.invalid(
                        "Settled source details slide-over missing")
                }
            } else {
                guard inbox.layout?.details != nil, inbox.layout?.overlay == nil else {
                    throw CollaborationRenderError.invalid("Wide inbox must retain its third pane")
                }
            }
        case .notificationsSource:
            guard notifications.unread == 3,
                notifications.items.map(\.plainTitle) == [
                    "Bea Kim commented on Homepage hero", "Chris Moe assigned you Pricing page",
                    "Dana Ng shared Q4 research",
                ], !notifications.isOpen
            else {
                throw CollaborationRenderError.invalid("Standalone notification source changed")
            }
        case .notificationsNew:
            guard notifications.items.count == 4, notifications.unread == 4,
                notifications.items.first?.time == "now", abs(notifications.bellRotation) > epsilon,
                notifications.isAnimating
            else { throw CollaborationRenderError.invalid("New notification/shake pose missing") }
        case .notificationsCascade:
            guard notifications.isOpen, notifications.unread == 0, notifications.rows.count == 3,
                notifications.items.allSatisfy(\.read),
                let first = notifications.dotScale(for: "n1"),
                let second = notifications.dotScale(for: "n2"),
                let third = notifications.dotScale(for: "n3"), first < 1 - epsilon,
                second < 1 - epsilon, abs(third - 1) < epsilon
            else {
                throw CollaborationRenderError.invalid(
                    "60ms source dot cascade did not retain its delayed third dot")
            }
        }
        return nil
    }
    private static func assertCollaborationOverlays(
        _ pose: CollaborationPose, list: DisplayList, overlays: DisplayList, backdrops: [Rect],
        viewport: Rect, width: Double, height: Double
    ) throws {
        let prefix: String?
        switch pose {
        case .commentsResolved: prefix = "collab.comments.toast."
        case .presenceBell: prefix = UILibraryLivePresenceState.bellID + ".item."
        case .notificationsCascade: prefix = "overlays.notifications.item."
        case .inboxReplyDetails: prefix = width == 390 ? "chat.inbox.details.close" : nil
        default: prefix = nil
        }
        if let prefix {
            guard !backdrops.isEmpty,
                overlays.hits.contains(where: { $0.value.hasPrefix(prefix) && $0.acceptsInput }),
                list.hits.contains(where: { $0.value.hasPrefix(prefix) && $0.acceptsInput })
            else {
                throw CollaborationRenderError.invalid(
                    "Full catalog omitted floating control metadata")
            }
            guard
                overlays.hits.filter({ $0.acceptsInput }).allSatisfy({ viewport.contains($0.rect) })
            else {
                throw CollaborationRenderError.invalid("Floating hit escaped the readable viewport")
            }
        }
        // Bell/toast layers escape the card; inbox details intentionally stay
        // clipped to their source thread. Verify each relevant backdrop at the
        // command location, before its own rounded surface clip is applied.
        if pose == .commentsResolved || pose == .presenceBell || pose == .notificationsCascade {
            var clips = DisplayClipStack(viewport: Rect(0, 0, width, height)), found = 0
            for command in list.commands {
                if case .backdrop(let rect, _, _) = command, backdrops.contains(rect) {
                    guard clips.current == viewport else {
                        throw CollaborationRenderError.invalid(
                            "Floating collaboration popup inherited a card clip")
                    }
                    found += 1
                }
                clips.consume(command)
            }
            guard found >= backdrops.count else {
                throw CollaborationRenderError.invalid(
                    "Full catalog omitted a global collaboration backdrop")
            }
        }
    }

    private static func collaborationEvidence(
        state: UILibraryState, pose: CollaborationPose, file: String, theme: String, width: Double,
        height: Double, scroll: Double, bodies: [Int: Rect], list: DisplayList, backdrops: [Rect],
        undo: Bool?
    ) -> CollaborationEvidence {
        let p = state.collaborationPorts, c = p.comments.model, live = p.presence.model,
            inbox = p.inbox.model
        var rows: [CollaborationRowEvidence] = []
        if let body = bodies[127], let layout = c.layout(in: p.comments.contentBounds(in: body)) {
            for thread in layout.threads {
                for message in thread.messages {
                    rows.append(
                        .init(
                            owner: "comments", id: thread.id + "/" + message.id,
                            title: message.author,
                            state: c.threads.first(where: { $0.id == thread.id })?.resolved == true
                                ? "resolved" : "open", bounds: message.frame, progress: nil))
                }
            }
        }
        if let conversation = inbox.current {
            for message in conversation.messages {
                rows.append(
                    .init(
                        owner: "inbox", id: message.id, title: message.text,
                        state: message.status?.rawValue ?? "delivered",
                        bounds: inbox.bubbleRect(message.id), progress: nil))
            }
        }
        for (owner, bell) in [
            ("presence", p.presence.bell), ("notifications", p.notifications.bell),
        ] {
            for row in bell.rows {
                let bounds = bell.popup.map {
                    Rect(
                        $0.x + row.bounds.x, $0.y + row.bounds.y, row.bounds.width,
                        row.bounds.height)
                }
                rows.append(
                    .init(
                        owner: owner, id: row.id,
                        title: bell.items.first(where: { $0.id == row.id })?.plainTitle ?? "",
                        state: bell.items.first(where: { $0.id == row.id })?.read == true
                            ? "read" : "unread", bounds: bounds,
                        progress: bell.dotScale(for: row.id)))
            }
        }
        var cards: [String: Rect] = [:]
        for index in 127...130 {
            cards[String(index)] = UILibrary.card(index, width: width, scroll: scroll)
        }
        var deadlines: [String: Double] = [:]
        for (id, value) in [
            ("comments", p.comments.nextDeadline), ("presence", p.presence.nextDeadline),
            ("inbox.owner", p.inbox.nextOwnerDeadline),
            ("inbox.visible", p.inbox.nextVisibleDeadline),
            ("notifications", p.notifications.nextDeadline),
        ] { if let value { deadlines[id] = value } }
        var cursors = live.cursors.map {
            CollaborationCursorEvidence(
                id: $0.key, name: $0.name, target: .init($0.x, $0.y),
                displayed: live.displayedPosition(for: $0.key))
        }
        if let mine = live.mine, let body = bodies[128], body.width > 0 {
            cursors.append(
                .init(
                    id: "me", name: "You", target: .init(mine.x / body.width, mine.y / 200),
                    displayed: mine))
        }
        let requests = inbox.pendingRequests.map {
            CollaborationRequestEvidence(
                generation: $0.generation, conversation: $0.conversationID, message: $0.messageID,
                text: $0.text)
        }
        let bells = [("presence", p.presence.bell), ("notifications", p.notifications.bell)].map {
            owner, bell in
            CollaborationBellEvidence(
                owner: owner, unread: bell.unread, shown: bell.shown.count, open: bell.isOpen,
                mounted: bell.mounted, animating: bell.isAnimating, popup: bell.popup,
                rotation: bell.bellRotation, badge: bell.badgeProgress,
                panelOpacity: bell.panelOpacity, digits: bell.displayedDigits)
        }
        let mode: String
        switch inbox.layout?.mode {
        case .threePanes: mode = "three"
        case .twoPanes: mode = "two"
        case .narrow: mode = "narrow"
        case nil: mode = "unprepared"
        }
        return .init(
            file: file, pose: pose.rawValue, theme: theme, coverageCards: [127, 128, 129, 130],
            catalogComponentCount: UILibrary.componentCount, targetCard: pose.card, width: width,
            height: height, time: pose.time, scroll: scroll, commands: list.commands.count,
            hits: list.hits.count, cards: cards,
            states: [
                "comments.hot": c.hot ?? "",
                "comments.resolved": c.threads.filter(\.resolved).map(\.id).joined(separator: ","),
                "presence.own": live.mine == nil ? "hidden" : "shown",
                "inbox.selected": inbox.selectedID, "inbox.current": inbox.current?.id ?? "",
                "inbox.pane": inbox.pane == .list ? "list" : "thread", "inbox.mode": mode,
                "inbox.typing": inbox.isTyping ? "yes" : "no",
                "inbox.details": inbox.details ? "open" : "closed",
            ],
            counts: [
                "comments.threads": c.threads.count,
                "comments.messages": c.threads.reduce(0) { $0 + $1.messages.count },
                "comments.toasts": p.comments.toasts.count, "presence.people": live.people.count,
                "presence.randomDraws": p.presence.randomDrawCount,
                "inbox.conversations": inbox.conversations.count,
                "inbox.messages": inbox.current?.messages.count ?? 0,
                "inbox.providers": inbox.pendingRequests.count,
                "inbox.pingsRemaining": p.inbox.pingsRemaining,
                "notifications.items": p.notifications.bell.items.count,
            ],
            clocks: [
                "comments": c.lastTime, "presence": live.lastTime,
                "presence.ownOpacity": live.mineOpacity, "inbox": inbox.lastTime,
                "inbox.threadScroll": inbox.threadOffset,
                "inbox.maximumScroll": inbox.maximumThreadScroll,
                "notifications": p.notifications.bell.lastTime,
            ], deadlines: deadlines, rows: rows, cursors: cursors, pendingProviders: requests,
            bells: bells, floatingBackdrops: backdrops,
            globalPopupClipsVerified: pose == .commentsResolved || pose == .presenceBell
                || pose == .notificationsCascade ? true : nil, undoProbeSucceeded: undo)
    }
    private static func withCollaborationHeights<T>(
        state: UILibraryState, at now: Double, perform: () throws -> T
    ) rethrows -> T {
        try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: now)) {
            try UILibrary.withUpgradeHeight(UILibrary.upgradePromptCardHeight(state: state)) {
                try UILibrary.withNavigationHeights(state: state) {
                    try UILibrary.withComponentHeights(state: state, perform: perform)
                }
            }
        }
    }
}
