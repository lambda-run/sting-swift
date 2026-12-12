import StingRender
import Foundation
@testable import OneShotUI

/// The four source conversations and deterministic, owned showcase callbacks.
/// Animation visibility and provider ownership use independent deadlines.
public struct UILibraryChatInboxState: Sendable {
    public static let id = "chat.inbox"
    public static let summary =
        "Three panes: conversations, thread, details. Unread counts, typing indicator, replies arrive."
    public static let fixtureWallTime = 1_794_223_320_000.0
    public enum Effect: Sendable { case inbox(UIChatInbox.Effect) }
    private enum Work: Sendable {
        case delivered(UIChatInbox.SendRequest)
        case typing(String)
        case reply(String, String)
    }
    private struct Scheduled: Sendable { let sequence: Int, deadline: Double, work: Work }
    public var model: UIChatInbox
    /// Milliseconds: epoch wall time minus monotonic seconds*1000. Inject once
    /// for the native host; offscreen fixtures keep the fixed authored epoch.
    public var wallTimeOffset: Double
    public var automaticProvider = true
    public private(set) var lastTime = 0.0, available = false, reducedMotion = false,
        contentHeight = 576.0, body: Rect?, component: Rect?, descriptionLines: [String] = [],
        pingsRemaining = 3
    private var componentY = 76.0, width = -1.0, events: [Scheduled] = [], nextSequence = 0,
        messageSequence = 0, rng: UInt64, pingDeadline: Double?, active = false, mounted = true,
        selected = "bk", effects: [Effect] = [], visibleViewport: Rect?
    public init(
        wallTime: Double = Self.fixtureWallTime, at referenceTime: Double = 0, seed: UInt64 = 7
    ) {
        wallTimeOffset = wallTime - referenceTime * 1000
        rng = seed
        model = UIChatInbox(conversations: Self.conversations, sendMode: .pending)
    }
    public static let conversations: [UIInboxConversation] = [
        .init(
            id: "bk", name: "Bea Kim", role: "Design lead", location: "London",
            timeZone: "Europe/London", online: true, last: "11:42", unread: 2,
            messages: [
                .init(id: "m1", from: .them, text: "Morning! Did you see the new pricing mock?"),
                .init(id: "m2", from: .me, text: "Yes, looks great. One question on the toggle."),
                .init(id: "m3", from: .them, text: "Shoot"),
                .init(id: "m4", from: .them, text: "Also can you review the deck before 3?"),
            ], files: ["Pricing mock v3.fig", "Onboarding flow.pdf", "Hero spacing.png"]),
        .init(
            id: "cm", name: "Chris Moe", role: "Staff engineer", location: "Zürich",
            timeZone: "Europe/Zurich", online: true, last: "10:05",
            messages: [
                .init(id: "m5", from: .them, text: "Shipped the auth fix 🚀"),
                .init(id: "m6", from: .me, text: "Legend, thanks Chris"),
            ],
            files: [
                "auth-fix.diff", "Incident notes.md", "Load test.csv", "Session tokens.pdf",
                "Rollout plan.md",
            ]),
        .init(
            id: "dn", name: "Dana Ng", role: "VP Engineering", location: "Berlin",
            timeZone: "Europe/Berlin", online: false, last: "Yesterday", unread: 1,
            messages: [.init(id: "m7", from: .them, text: "Lunch on Friday?")],
            files: [
                "Q4 roadmap.pdf", "Hiring plan.xlsx", "Org chart.png", "Offsite agenda.md",
                "Budget.xlsx", "Team health.pdf", "Retro.md",
            ]),
        .init(
            id: "ep", name: "Eli Park", role: "VP Sales", location: "New York",
            timeZone: "America/New_York", online: false, last: "Mon",
            messages: [
                .init(id: "m8", from: .me, text: "Sent you the contract"),
                .init(id: "m9", from: .them, text: "Got it, signing today"),
            ],
            files: [
                "Northwind MSA.pdf", "Order form.pdf", "Pricing sheet.xlsx", "Security review.pdf",
                "Renewal deck.key", "Call notes.md", "Quote.pdf", "Logo.svg", "W-9.pdf",
            ]),
    ]
    public static let replies = [
        "Sounds good 👍", "On it", "Can we chat at 4?", "Perfect, thanks!",
        "Let me check and get back to you",
    ]
    public static let pings = [
        "Quick one: are we still on for the review?", "Sent you the notes from today",
        "Can you take a look when you have a sec?", "Heads up, the build is green again",
    ]
    public var isAnimating: Bool { model.isAnimating }
    public var nextOwnerDeadline: Double? { events.map(\.deadline).min() }
    public var nextVisibleDeadline: Double? {
        active ? [pingDeadline, model.nextDeadline].compactMap { $0 }.min() : nil
    }
    public var nextDeadline: Double? {
        [nextOwnerDeadline, nextVisibleDeadline].compactMap { $0 }.min()
    }
    public var editors: [UIChatInbox.EditorDescription] {
        model.editors(id: Self.id, viewport: visibleViewport)
    }
    public var overlay: Rect? { model.layout?.overlay }
    public var hasOverlay: Bool { model.layout?.mode != .threePanes && model.detailsAreMounted }
    public mutating func takeEffects() -> [Effect] {
        drain()
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    public mutating func configureWallTime(_ epochMilliseconds: Double, at now: Double) {
        guard epochMilliseconds.isFinite, now.isFinite else { return }
        wallTimeOffset = epochMilliseconds - now * 1000
    }
    /// No clock, visibility, provider, or dummy-origin preparation side effects.
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width > 0 else { return contentHeight }
        if width != self.width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                Self.summary, width: width, size: 11, mono: false
            ).map(\.text)
            componentY = 44 + Double(descriptionLines.count) * 16 + 16
        }
        contentHeight = componentY + 480 + 20
        return contentHeight
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool, reducedMotion: Bool,
        coarse: Bool = false, wallTime: Double? = nil
    ) {
        guard mounted,
            [
                body.x, body.y, body.width, viewport.x, viewport.y, viewport.width, viewport.height,
                now,
            ].allSatisfy(\.isFinite), body.width > 0, now >= lastTime
        else { return }
        if let wallTime, wallTime.isFinite { configureWallTime(wallTime, at: now) }
        lastTime = now
        self.body = body
        self.available = available
        self.reducedMotion = reducedMotion
        visibleViewport = viewport
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        let box = Rect(body.x, body.y + componentY, body.width, 480)
        component = box
        let clip = box.clipped(to: viewport), wasActive = active
        active = available && clip.width > 0 && clip.height > 0
        if !active {
            pingDeadline = nil
        } else if !wasActive, pingsRemaining > 0 {
            schedulePing(after: now)
        }
        // Owner completions that were already scheduled survive offscreen.
        processWork(through: now)
        if active, let due = pingDeadline, due <= now {
            pingDeadline = nil
            let others = model.conversations.filter { $0.id != selected }
            if !others.isEmpty {
                pingsRemaining -= 1
                let conversation = others[pick(others.count)].id,
                    text = Self.pings[pick(Self.pings.count)]
                schedule(.typing(conversation), at: due)
                schedule(.reply(conversation, text), at: due + 1.5)
            }
            if pingsRemaining > 0 { schedulePing(after: now) }
            processWork(through: now)
        }
        model.advance(
            at: now, visible: active, reducedMotion: reducedMotion,
            wallTime: wallTimeOffset + now * 1000)
        model.prepare(in: box, coarse: coarse, viewport: viewport)
        drain()
    }
    private mutating func random() -> Double {
        rng &+= 0x9e3779b97f4a7c15
        var z = rng
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return Double((z ^ (z >> 31)) >> 11) / 9007199254740992
    }
    private mutating func pick(_ count: Int) -> Int { Int(random() * Double(max(1, count))) }
    private mutating func schedulePing(after now: Double) { pingDeadline = now + 14 + random() * 8 }
    private mutating func schedule(_ work: Work, at deadline: Double) {
        guard deadline.isFinite else { return }
        nextSequence += 1
        events.append(.init(sequence: nextSequence, deadline: deadline, work: work))
        events.sort {
            $0.deadline == $1.deadline ? $0.sequence < $1.sequence : $0.deadline < $1.deadline
        }
    }
    private mutating func processWork(through now: Double) {
        while let event = events.first, event.deadline <= now {
            events.removeFirst()
            switch event.work {
            case .delivered(let request):
                // Consume due owner events even across a render-clock jump;
                // all mutations use now, followups retain their causal due time.
                if model.complete(request, result: .success(()), at: now) {
                    drain()
                    let reply = Self.replies[pick(Self.replies.count)]
                    schedule(.typing(request.conversationID), at: event.deadline + 0.4)
                    schedule(.reply(request.conversationID, reply), at: event.deadline + 1.8)
                }
            case .typing(let id):
                var typing = model.typing
                typing.insert(id)
                model.setTyping(typing, at: now)
            case .reply(let id, let text):
                var typing = model.typing
                typing.remove(id)
                model.setTyping(typing, at: now)
                messageSequence += 1
                var list = model.conversations
                if let k = list.firstIndex(where: { $0.id == id }) {
                    list[k].messages.append(
                        .init(id: "demo-\(messageSequence)", from: .them, text: text))
                    list[k].last = "now"
                    list[k].unread = id == selected ? 0 : (list[k].unread ?? 0) + 1
                    model.synchronize(conversations: list, at: now)
                }
            }
        }
    }
    private mutating func drain() {
        let incoming = model.takeEffects()
        for effect in incoming {
            switch effect {
            case .conversationsChanged(let list):
                model.synchronize(conversations: list, at: lastTime)
            case .selectedChanged(let id): selected = id
            case .send(let request):
                if automaticProvider {
                    schedule(.delivered(request), at: lastTime + 0.3)
                } else {
                    effects.append(.inbox(effect))
                }
            case .cancel(let request):
                events.removeAll {
                    if case .delivered(let r) = $0.work { return r == request }
                    return false
                }
                if !automaticProvider { effects.append(.inbox(effect)) }
            default: effects.append(.inbox(effect))
            }
        }
    }
    public mutating func setDraft(_ text: String) { model.setDraft(text) }
    public mutating func setQuery(_ text: String) { model.setQuery(text) }
    @discardableResult public mutating func send(at now: Double, isComposing: Bool = false) -> Bool
    {
        guard mounted, now.isFinite, now >= lastTime, !isComposing, model.canSend else {
            return false
        }
        lastTime = now
        messageSequence += 1
        _ = model.send(
            messageID: "inbox-msg-\(messageSequence)", at: now,
            wallTime: wallTimeOffset + now * 1000)
        drain()
        return true
    }
    public mutating func complete(
        _ request: UIChatInbox.SendRequest, result: Result<Void, UIChatInbox.Failure>,
        at now: Double
    ) {
        guard mounted, now.isFinite, now >= lastTime else { return }
        lastTime = now
        _ = model.complete(request, result: result, at: now)
        drain()
    }
    @discardableResult public mutating func activate(
        _ value: String, at now: Double, coarse: Bool = false
    ) -> Bool {
        guard mounted, now.isFinite, now >= lastTime else { return false }
        lastTime = now
        let prefix = Self.id + "."
        guard value.hasPrefix(prefix) else { return false }
        let action = String(value.dropFirst(prefix.count))
        if action.hasPrefix("conversation.") {
            model.select(String(action.dropFirst(13)), at: now, coarse: coarse)
        } else if action == "send" {
            return send(at: now)
        } else if action == "back" {
            model.back()
        } else if action == "details" {
            model.setDetails(!model.details, at: now)
        } else if action == "details.close" {
            model.setDetails(false, at: now)
        } else if action == "details.shield" {
            return true
        } else if action == "call" {
            model.call()
        } else if action == "profile" {
            model.profile()
        } else if action == "search" {
            effects.append(.inbox(.focus(.search, preventScroll: true)))
        } else if action == "composer" {
            effects.append(.inbox(.focus(.composer, preventScroll: true)))
        } else if action.hasPrefix("retry.") {
            let tail = String(action.dropFirst(6))
            guard let c = model.current, tail.hasPrefix(c.id + ".") else { return false }
            _ = model.retry(
                conversationID: c.id, messageID: String(tail.dropFirst(c.id.count + 1)), at: now,
                wallTime: wallTimeOffset + now * 1000)
        } else {
            return false
        }
        drain()
        return true
    }
    @discardableResult public mutating func key(
        _ key: UIChatInbox.Key, conversationID: String, at now: Double, coarse: Bool = false,
        modifiers: UICompositeModifiers = [], isComposing: Bool = false
    ) -> Bool {
        guard mounted, now.isFinite, now >= lastTime else { return false }
        lastTime = now
        let handled = model.key(
            key, conversationID: conversationID, at: now, coarse: coarse, modifiers: modifiers,
            isComposing: isComposing)
        drain()
        return handled
    }
    /// Reports an inner offset change. The host compares offsets before/after
    /// to forward any remaining wheel delta through its shared scroll chain.
    @discardableResult public mutating func scroll(by delta: Double, at point: (Double, Double))
        -> Bool
    {
        guard mounted, delta.isFinite, point.0.isFinite, point.1.isFinite, let g = model.layout
        else { return false }
        if let overlay = g.overlay, overlay.contains(point.0, point.1) {
            return model.scrollDetails(by: delta)
        }
        if let pane = g.details, pane.contains(point.0, point.1) {
            return model.scrollDetails(by: delta)
        }
        if g.thread != nil, g.log.contains(point.0, point.1) {
            return model.scrollThread(by: delta)
        }
        if let pane = g.list, pane.contains(point.0, point.1) { return model.scrollList(by: delta) }
        return false
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hits.map { raw in
            guard raw.value.hasPrefix(Self.id + ".conversation."), raw.accessibility.role == .option
            else { return raw }
            var keyboard = raw
            keyboard.accessibility.role = .button
            keyboard.accessibility.only = false
            keyboard.accessibility.hidden = false
            return keyboard
        }
    }
    public mutating func focusNavigationTarget(_ value: String) {
        let prefix = Self.id + ".conversation."
        guard value.hasPrefix(prefix),
            let rect = model.conversationRect(String(value.dropFirst(prefix.count))),
            let list = model.layout?.list
        else { return }
        let top = list.y + (model.coarse ? 64 : 52), bottom = list.y + list.height
        if rect.y < top {
            _ = model.scrollList(by: rect.y - top)
        } else if rect.y + rect.height > bottom {
            _ = model.scrollList(by: rect.y + rect.height - bottom)
        }
    }
    public mutating func unmount(at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        mounted = false
        events = []
        pingDeadline = nil
        active = false
        model.unmount(at: now)
        drain()
    }
    public func draw(
        nativeEditors: Set<UIChatInbox.Editor> = [], focused: String? = nil, hovered: String? = nil,
        into list: inout DisplayList
    ) {
        guard let body else { return }
        list.text("Chat inbox", body.x, body.y + 12, body.width, size: 14)
        for (index, line) in descriptionLines.enumerated() {
            list.text(
                line, body.x, body.y + 36 + Double(index) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            id: Self.id, nativeEditors: nativeEditors, focused: focused, hovered: hovered,
            into: &list)
    }
    public func drawOverlays(into list: inout DisplayList) {
        model.drawOverlay(id: Self.id, into: &list)
    }
}
