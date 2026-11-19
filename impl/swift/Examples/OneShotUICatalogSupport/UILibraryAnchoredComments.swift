import StingRender
import Foundation
import OneShotUI

/// The exact CollabSection Comments fixture. Native reply fields are supplied
/// by the app; local model effects never imply remote submission or persistence.
public struct UILibraryAnchoredCommentsState: Sendable {
    public static let id = "collab.comments"
    public static let summary = "Anchored to highlighted text. Reply, react, resolve."
    public private(set) var model: UIAnchoredComments
    public private(set) var contentHeight = 0.0, metricRevision = 0, lastTime = 0.0
    public private(set) var descriptionLines: [String] = []
    public struct Toast: Sendable {
        public let id: Int, thread: String
        public var remaining, updatedAt: Double
        public let began: Double
        public var exitAt: Double?
    }
    public private(set) var toasts: [Toast] = [], toastPaused = false
    private var width = -1.0, contentY = 0.0, serial = 0, visible = false, ownerAvailable = false,
        reducedMotion = false, coarse = false
    private var effects: [UIAnchoredComments.Effect] = []
    public init() {
        model = UIAnchoredComments(
            doc: [
                [
                    .text("The new onboarding flow cuts setup from "),
                    .anchor(thread: "t0", text: "eleven steps to four"),
                    .text(", mostly by importing settings from the workspace."),
                ],
                [
                    .text("We still need to decide whether "),
                    .anchor(thread: "t1", text: "the team invite step"),
                    .text(" is optional or required for paid plans."),
                ],
            ],
            defaultThreads: [
                .init(
                    id: "t0",
                    messages: [
                        .init(
                            id: "a", author: "Bea Kim",
                            text: "Love this. Can we show the step count in the header?",
                            time: "2 h"),
                        .init(
                            id: "b", author: "Chris Moe",
                            text: "Yes, adding it to the progress bar.", time: "1 h"),
                    ], reactions: ["👍": 2]),
                .init(
                    id: "t1",
                    messages: [
                        .init(
                            id: "c", author: "Dana Ng",
                            text: "Required for Team and up, optional for Pro?", time: "35 min")
                    ]),
            ], me: "Alex Lee")
    }
    public var isAnimating: Bool {
        model.isAnimating
            || (ownerAvailable
                && toasts.contains { toast in
                    toast.exitAt.map { lastTime - $0 < (reducedMotion ? 0.1 : 0.2) }
                        ?? (lastTime - toast.began < (reducedMotion ? 0.15 : 0.45))
                })
    }
    public var nextDeadline: Double? {
        guard ownerAvailable else { return model.nextDeadline }
        let toastDeadlines = toasts.compactMap { toast -> Double? in
            if let exit = toast.exitAt { return exit + (reducedMotion ? 0.1 : 0.2) }
            return toastPaused ? nil : toast.updatedAt + toast.remaining
        }
        return ([model.nextDeadline].compactMap { $0 } + toastDeadlines).filter { $0 > lastTime }
            .min()
    }
    /// No clock, visibility or dummy-origin decisions belong to intrinsic sizing.
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite else { return contentHeight }
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                Self.summary, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        self.coarse = coarse
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        model.prepare(width: width, coarse: coarse)
        contentHeight = contentY + model.contentHeight + 20
        return contentHeight
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard now.isFinite, now >= lastTime else { return }
        let wasAvailable = ownerAvailable
        lastTime = now
        self.reducedMotion = reducedMotion
        ownerAvailable = available
        let overlap = body.clipped(to: viewport)
        visible = available && overlap.width > 0 && overlap.height > 0
        model.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        // Source toast timeouts pause while the document is hidden. Scrolling
        // this specimen out of view does not pause a page-level notification.
        advanceToasts(at: now, active: wasAvailable)
        drain()
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, model.contentHeight)
    }
    public func inputs(in body: Rect) -> [UIAnchoredComments.NativeInput] {
        model.nativeInputs(in: contentBounds(in: body), id: Self.id)
    }
    public func threadRect(_ id: String, in body: Rect) -> Rect? {
        model.layout(in: contentBounds(in: body))?.threads.first { $0.id == id }?.frame
    }
    public mutating func edit(at now: Double, _ action: (inout UIAnchoredComments) -> Void) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        action(&model)
        drain()
    }
    public mutating func input(_ text: String, thread: String, isComposing: Bool = false) {
        model.updateDraft(text, thread: thread, isComposing: isComposing)
    }
    /// Call from a genuine submit. The host injects wall time; the finite local
    /// counter supplies source uid semantics without randomness or I/O.
    @discardableResult public mutating func activate(
        _ value: String, at now: Double, createdAt: Double? = nil
    ) -> Bool {
        guard now.isFinite, now >= lastTime else { return false }
        lastTime = now
        advanceToasts(at: now, active: ownerAvailable)
        if let toastID = Self.toastID(value, action: "undo"),
            let toast = toasts.first(where: { $0.id == toastID && $0.exitAt == nil })
        {
            let result = model.undoResolve(thread: toast.thread, at: now)
            dismissToast(toastID, at: now)
            drain()
            return result
        }
        if let toastID = Self.toastID(value, action: "close"),
            toasts.contains(where: { $0.id == toastID })
        {
            dismissToast(toastID, at: now)
            return true
        }
        if model.threads.contains(where: { value == Self.id + ".thread." + $0.id }) { return true }
        guard let control = model.control(for: value, prefix: Self.id) else { return false }
        if case .reply = control {
            guard let createdAt else { return false }
            serial += 1
            model.setReferenceTime(createdAt)
        }
        let result = model.activate(
            control, at: now, coarse: coarse, replyID: "reply-\(serial)", createdAt: createdAt)
        drain()
        return result
    }
    public mutating func focus(_ value: String?, at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        model.focus(value.flatMap { model.control(for: $0, prefix: Self.id) }, at: now)
    }
    public mutating func hover(_ value: String?, at now: Double, touch: Bool = false) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        let thread = value.flatMap { value -> String? in
            if let control = model.control(for: value, prefix: Self.id) {
                return model.thread(for: control)
            }
            return model.threads.first { value == Self.id + ".thread." + $0.id }?.id
        }
        model.hover(thread: thread, touch: touch, at: now)
    }
    public mutating func pauseToasts(_ paused: Bool, at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        advanceToasts(at: now, active: ownerAvailable)
        toastPaused = paused
    }
    private mutating func advanceToasts(at now: Double, active: Bool) {
        for i in toasts.indices {
            if active, !toastPaused, toasts[i].exitAt == nil {
                let deadline = toasts[i].updatedAt + toasts[i].remaining
                toasts[i].remaining = max(
                    0, toasts[i].remaining - max(0, now - toasts[i].updatedAt))
                if toasts[i].remaining == 0 { toasts[i].exitAt = deadline }
            }
            toasts[i].updatedAt = now
        }
        toasts.removeAll { toast in
            toast.exitAt.map { now - $0 >= (reducedMotion ? 0.1 : 0.2) } ?? false
        }
    }
    public mutating func dismissToast(_ id: Int, at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        lastTime = now
        if let i = toasts.firstIndex(where: { $0.id == id }), toasts[i].exitAt == nil {
            toasts[i].exitAt = now
        }
    }
    private static func toastID(_ value: String, action: String) -> Int? {
        let prefix = Self.id + ".toast."
        guard value.hasPrefix(prefix), value.hasSuffix("." + action) else { return nil }
        return Int(value.dropFirst(prefix.count).dropLast(action.count + 1))
    }
    private mutating func drain() {
        for effect in model.takeEffects() {
            if case .resolved(let thread) = effect {
                serial += 1
                toasts.append(
                    .init(
                        id: serial, thread: thread, remaining: 6, updatedAt: lastTime,
                        began: lastTime, exitAt: nil))
                if toasts.count > 5 { toasts.removeFirst(toasts.count - 5) }
            }
            effects.append(effect)
        }
    }
    public mutating func takeEffects() -> [UIAnchoredComments.Effect] {
        drain()
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout DisplayList
    ) {
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init("Comments and threads", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            id: Self.id, in: contentBounds(in: body), focused: focused, hovered: hovered,
            nativeInputs: nativeInputs, into: &list)
    }
    /// Append globally after card/hint clips. The reusable SDK emits resolved
    /// intents; another host may route those to its existing ToastProvider.
    public func drawOverlays(viewport: Rect, focused: String? = nil, into list: inout DisplayList) {
        guard viewport.width > 0, viewport.height > 0 else { return }
        let width = min(360, max(0, viewport.width - 32)), height = 60.0
        for (index, toast) in toasts.enumerated() {
            let age = max(0, lastTime - toast.began),
                p = min(1, age / (reducedMotion ? 0.15 : 0.45)),
                exit =
                    toast.exitAt.map {
                        min(1, max(0, (lastTime - $0) / (reducedMotion ? 0.1 : 0.2)))
                    } ?? 0, opacity = p * (1 - exit), scale = reducedMotion ? 1 : 0.95 + 0.05 * p
            let
                rect = Rect(
                    viewport.x + viewport.width - width - 16,
                    viewport.y + viewport.height - 16 - height - Double(toasts.count - index - 1)
                        * (height + 8), width, height), dy = reducedMotion ? 0 : 20 * (1 - p)
            var part = DrawingList<HitAction>(width: width, height: height)
            part.commands.append(.backdrop(rect, 10, 1))
            part.commands.append(.rounded(rect, 10, .panel))
            part.commands.append(.roundedStroke(rect, 10, 1, .line))
            part.commands.append(.icon(Rect(rect.x + 12, rect.y + 20, 20, 20), .check, .success))
            part.text("Thread resolved", rect.x + 42, rect.y + 20, max(0, width - 170), size: 13)
            UIControls.button(
                "Undo", in: Rect(rect.x + max(0, width - 118), rect.y + 14, 70, 32),
                state: focused == Self.id + ".toast.\(toast.id).undo" ? .focused : .normal,
                action: .choose, value: Self.id + ".toast.\(toast.id).undo", into: &part)
            UIControls.button(
                "", in: Rect(rect.x + max(0, width - 42), rect.y + 14, 32, 32), variant: .ghost,
                icon: .close, action: .choose, value: Self.id + ".toast.\(toast.id).close",
                accessibilityLabel: "Dismiss notification", into: &part)
            UIFeedbackDrawing.append(
                part, dy: dy, scale: scale,
                anchor: .init(rect.x + rect.width / 2, rect.y + rect.height / 2), opacity: opacity,
                interactive: toast.exitAt == nil, clip: viewport, into: &list)
        }
    }
}
