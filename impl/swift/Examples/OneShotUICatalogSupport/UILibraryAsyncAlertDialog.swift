import StingRender
import Foundation
@testable import OneShotUI

/// Deterministic OvAlertDemo provider. It models a local preview only: the
/// 1100ms deadline never contacts an API or changes a credential.
public struct UILibraryAsyncAlertDialogState: Sendable {
    public static let id = "overlays.alert.async"
    public static let failure = "Couldn’t reach the API, so nothing was revoked. Try again."
    public private(set) var dialog = UIAsyncAlertDialog(
        title: "Revoke the production API key?",
        description: "Apps using sk_live_…4f2a stop working immediately. This can’t be undone.",
        confirmLabel: "Revoke key", open: false,
        descriptionRuns: [
            StyledTextRun("Apps using ", .muted),
            StyledTextRun("sk_live_…4f2a", .text, style: TextStyle(code: true)),
            StyledTextRun(" stop working immediately. This can’t be undone.", .muted),
        ])
    public private(set) var revoked = false, fail = true, available = false, reducedMotion = false,
        lastTime = 0.0
    public private(set) var contentHeight = 0.0, measurementRevision = 0
    private var preparedCoarse = false, preparedViewportWidth = -1.0
    private struct CardLayout: Sendable {
        let width: Double, coarse: Bool, caption, status, previewTitle, previewDescription: [String]
        let rowHeight, previewPanelHeight, previewHeight, height: Double
        init(width: Double, coarse: Bool) {
            self.width = width
            self.coarse = coarse
            caption = UILibraryAsyncAlertDialogState.lines(
                "The first attempt fails on purpose, to show the error; the second succeeds.",
                width: width, size: 12)
            status = UILibraryAsyncAlertDialogState.lines(
                "Revoked. Open it again to replay.", width: max(1, width - 156), size: 12)
            let previewWidth = max(1, min(260, max(0, width - 24)) - 24)
            previewTitle = TextTypography.chunks(
                runs: [
                    StyledTextRun(
                        "Revoke the production API key?", .text, style: TextStyle(bold: true))
                ], width: previewWidth, size: 13, mono: false
            ).map(\.text)
            previewDescription = UILibraryAsyncAlertDialogState.lines(
                "Apps using it stop working immediately.", width: previewWidth, size: 12)
            rowHeight = max(coarse ? 44 : 36, Double(status.count) * 17)
            previewPanelHeight =
                24 + Double(previewTitle.count) * 19 + 4 + Double(previewDescription.count) * 16 + 8
                + 15 + 12 + 24
            previewHeight = max(156, previewPanelHeight + 24)
            height = 76 + rowHeight + 8 + Double(caption.count) * 17 + 20 + previewHeight + 20
        }
    }
    private var cardLayout: CardLayout?
    public private(set) var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0)
    private var provider: (request: UIAsyncAlertDialog.Request, deadline: Double)?
    public struct Toast: Sendable {
        public let id: Int, began: Double
        public var remaining, updatedAt: Double
        public var exitAt: Double?
        public let title = "API key revoked", description = "sk_live_…4f2a", tone = "bad"
    }
    public private(set) var toasts: [Toast] = [], toastPaused = false
    private var toastSerial = 0, toastLayout: ToastLayout?
    private var effects: [UIAsyncAlertDialog.Effect] = []
    public init() {}
    public var pending: Bool { dialog.pending }
    public var mounted: Bool { dialog.mounted }
    public var open: Bool { dialog.open }
    public var modalBounds: Rect { dialog.modalBounds }
    public var isAnimating: Bool {
        dialog.isAnimating
            || (available
                && toasts.contains { toast in
                    if let exit = toast.exitAt {
                        return lastTime < exit + (reducedMotion ? 0.1 : 0.2)
                    }
                    return lastTime < toast.began + (reducedMotion ? 0.15 : 0.45)
                })
    }
    public var nextDeadline: Double? {
        let toastDeadlines = toasts.compactMap { toast -> Double? in
            if let exit = toast.exitAt { return exit + (reducedMotion ? 0.1 : 0.2) }
            return available && !toastPaused ? toast.updatedAt + toast.remaining : nil
        }
        return ([provider?.deadline, dialog.nextDeadline].compactMap { $0 } + toastDeadlines).filter
        { $0 > lastTime }.min()
    }
    public var providerDeadline: Double? { provider?.deadline }
    private static func lines(_ text: String, width: Double, size: Double) -> [String] {
        TextTypography.chunks(text, width: max(1, width), size: size, mono: false).map(\.text)
    }
    /// Full card measurement. BODY starts at the card's y, with x+20 and w−40.
    /// Measurement never advances clocks, changes visibility, or starts work.
    public static func measuredHeight(width: Double, viewportWidth: Double, coarse: Bool = false)
        -> Double
    {
        guard width.isFinite, viewportWidth.isFinite, width > 0 else { return 0 }
        return CardLayout(width: width, coarse: coarse).height
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, viewportWidth.isFinite, width > 0 else {
            contentHeight = 0
            cardLayout = nil
            return 0
        }
        if cardLayout?.width != width || cardLayout?.coarse != coarse
            || preparedViewportWidth != viewportWidth
        {
            cardLayout = CardLayout(width: width, coarse: coarse)
            preparedViewportWidth = viewportWidth
            measurementRevision += 1
        }
        contentHeight = cardLayout?.height ?? 0
        return contentHeight
    }
    public var height: Double { contentHeight }
    private func accepts(_ now: Double) -> Bool {
        dialog.alive && now.isFinite && now >= lastTime && now >= dialog.lastTime
    }
    /// Service owned completion at its causal deadline before the paint/event
    /// clock. The previous visibility/interaction state owns the elapsed interval.
    private mutating func advanceOwnedWork(through now: Double) {
        if let work = provider, work.deadline <= now {
            let due = work.deadline
            advanceToasts(at: due, active: available)
            dialog.advance(
                at: due, visible: available && viewport.width > 0 && viewport.height > 0,
                reducedMotion: reducedMotion)
            provider = nil
            let firstFailure = fail
            let accepted = dialog.resolve(
                work.request, outcome: firstFailure ? .failed(Self.failure) : .completed, at: due)
            if accepted {
                if firstFailure {
                    fail = false
                } else {
                    revoked = true
                    enqueueToast(at: due)
                }
            }
            drain(at: due)
        }
        advanceToasts(at: now, active: available)
        dialog.advance(
            at: now, visible: available && viewport.width > 0 && viewport.height > 0,
            reducedMotion: reducedMotion)
        lastTime = now
        drain(at: now)
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool, reducedMotion: Bool,
        coarse: Bool = false
    ) {
        guard accepts(now) else { return }
        advanceOwnedWork(through: now)
        self.body = body
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        preparedCoarse = coarse
        prepareToastLayout(viewport: viewport)
        measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        // A visibility transition takes effect at now, after the prior interval.
        // Modal visibility belongs to the viewport, independently of its card.
        dialog.advance(
            at: now, visible: available && viewport.width > 0 && viewport.height > 0,
            reducedMotion: reducedMotion)
        dialog.prepare(viewport: viewport, coarse: coarse)
    }
    private mutating func drain(at now: Double) {
        let pending = dialog.takeEffects()
        for effect in pending {
            switch effect {
            case .requestConfirm(let request):
                provider = (request, now + 1.1)
                _ = dialog.resolve(request, outcome: .pending, at: now)
            case .openChanged(let value):
                dialog.synchronizeOpen(value, at: now)
                if !value { provider = nil }
            default: break
            }
            effects.append(effect)
        }
        // Focus from promise parking/open commits is part of this same turn.
        effects += dialog.takeEffects()
    }
    @discardableResult public mutating func activate(
        _ value: String, at now: Double, defaultPrevented: Bool = false
    ) -> Bool {
        guard accepts(now), !defaultPrevented else { return false }
        advanceOwnedWork(through: now)
        if let id = toastID(value), toasts.contains(where: { $0.id == id && $0.exitAt == nil }) {
            dismissToast(id, at: now)
            return true
        }
        if toasts.contains(where: { value == Self.id + ".toast.\($0.id)" && $0.exitAt == nil }) {
            return true
        }
        let suffix =
            value.hasPrefix(Self.id + ".") ? String(value.dropFirst(Self.id.count + 1)) : value
        let action: UIAsyncAlertDialog.Action
        switch suffix {
        case "trigger":
            if revoked {
                revoked = false
                fail = true
            }
            action = .trigger
        case "cancel": action = .cancel
        case "confirm": action = .confirm
        case "outside": action = .outside
        case "panel", "dialog": return dialog.open
        default: return false
        }
        let result = dialog.activate(action, at: now)
        drain(at: now)
        dialog.prepare(viewport: viewport, coarse: preparedCoarse)
        return result
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, shift: Bool = false, defaultPrevented: Bool = false,
        at now: Double
    ) -> Bool {
        guard accepts(now) else { return false }
        advanceOwnedWork(through: now)
        let focus: UIAsyncAlertDialog.Focus? =
            focused == Self.id + ".cancel"
            ? .cancel : (focused == Self.id + ".confirm" ? .confirm : nil)
        let result = dialog.key(
            key, focused: focus, shift: shift, defaultPrevented: defaultPrevented, at: now)
        drain(at: now)
        dialog.prepare(viewport: viewport, coarse: preparedCoarse)
        return result
    }
    @discardableResult public mutating func scrollModal(by delta: Double) -> Bool {
        dialog.scroll(by: delta)
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        provider = nil
        toasts = []
        toastPaused = false
        dialog.unmount(at: now)
        drain(at: now)
    }
    public mutating func takeEffects() -> [UIAsyncAlertDialog.Effect] {
        defer { effects = [] }
        return effects
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body.width > 0, body.height > 0, let prepared = cardLayout,
            prepared.width == body.width
        else { return }
        let id = Self.id, coarse = preparedCoarse
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Async alert dialog", .text, style: TextStyle(bold: true))], 14,
                false))
        list.text(
            "A failed confirm stays open, with an announced error.", body.x, body.y + 44,
            body.width, size: 11, ink: .muted)
        let button = Rect(body.x, body.y + 76, min(body.width, 148), coarse ? 44 : 36)
        UIControls.button(
            "Revoke API key", in: button,
            state: focused == id + ".trigger"
                ? .focused : (hovered == id + ".trigger" ? .hovered : .normal), action: .choose,
            value: id + ".trigger", into: &list)
        // The source outline-danger trigger is kept separate from the solid action.
        list.commands.append(.roundedStroke(button, 8, 1, .danger))
        list.commands.append(.centerText(button, "Revoke API key", 12, .danger, false))
        let statusWidth = max(1, body.width - 156), statusLines = prepared.status
        let rowHeight = prepared.rowHeight
        if revoked {
            for (index, line) in statusLines.enumerated() {
                list.text(
                    line, body.x + 156, button.y + Double(index) * 17, statusWidth, size: 12,
                    ink: .muted)
            }
        }
        if revoked {
            var status = HitRegion(
                Rect(body.x + 156, button.y, statusWidth, rowHeight), .choose, id + ".status",
                accessibility: .init(
                    label: "Revoked. Open it again to replay.",
                    role: .staticText))
            status.accessibility.only = true
            list.hits.append(status)
        }
        let caption = prepared.caption
        let captionY = button.y + rowHeight + 8
        for (index, line) in caption.enumerated() {
            list.text(
                line, body.x, captionY + Double(index) * 17, body.width, size: 12, ink: .muted)
        }
        let preview = Rect(
            body.x, captionY + Double(caption.count) * 17 + 20, body.width, prepared.previewHeight)
        list.commands.append(.rounded(preview, 8, .raised))
        list.commands.append(.rounded(preview, 8, .text.opacity(0.04)))
        let panel = Rect(
            preview.x + (preview.width - min(260, max(0, preview.width - 24))) / 2, preview.y + 12,
            min(260, max(0, preview.width - 24)), prepared.previewPanelHeight)
        list.commands.append(.backdrop(panel, 8, 1))
        list.commands.append(.rounded(panel, 8, .panel))
        list.commands.append(.roundedStroke(panel.inset(0.5), 8, 1, .line))
        let x = panel.x + 12, w = max(0, panel.width - 24)
        var y = panel.y + 12
        for line in prepared.previewTitle {
            list.commands.append(
                .styledText(
                    Rect(x, y, w, 19), [StyledTextRun(line, .text, style: TextStyle(bold: true))],
                    13, false))
            y += 19
        }
        y += 4
        for line in prepared.previewDescription {
            list.text(line, x, y, w, size: 12, ink: .muted)
            y += 16
        }
        y += 8
        list.commands.append(.icon(Rect(x, y + 2, 11, 11), .warning, .danger))
        list.text("Couldn’t reach the API.", x + 15, y, max(0, w - 15), size: 11, ink: .danger)
        y += 27
        let cancel = Rect(panel.x + panel.width - 164, y, 64, 24),
            confirm = Rect(panel.x + panel.width - 94, y, 82, 24)
        list.commands.append(.rounded(cancel, 6, .panel))
        list.commands.append(.roundedStroke(cancel, 6, 1, .line))
        list.commands.append(.centerText(cancel, "Cancel", 11, .text, false))
        list.commands.append(.rounded(confirm, 6, .danger))
        list.commands.append(.centerText(confirm, "Revoke key", 11, .onPrimary, false))
    }
    public func drawOverlay(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard available else { return }
        if dialog.mounted {
            dialog.draw(id: Self.id, focused: focused, hovered: hovered, into: &list)
        }
        drawToasts(viewport: viewport, focused: focused, hovered: hovered, into: &list)
    }
}

private extension UILibraryAsyncAlertDialogState {
    struct ToastLayout: Sendable {
        let viewport: Rect, width: Double, height: Double, titleLines, descriptionLines: [String]
        init(viewport: Rect) {
            self.viewport = viewport
            let margin = viewport.width < 640 ? 12.0 : 16.0
            width =
                viewport.width < 640
                ? max(0, viewport.width - 2 * margin) : min(260, max(0, viewport.width - 32))
            let textWidth = max(1, width - 96)
            titleLines = TextTypography.chunks(
                runs: [StyledTextRun("API key revoked", .text, style: TextStyle(bold: true))],
                width: textWidth, size: 13, mono: false
            ).map(\.text)
            descriptionLines = TextTypography.chunks(
                "sk_live_…4f2a", width: textWidth, size: 12, mono: false
            ).map(\.text)
            height =
                24 + max(32, Double(titleLines.count) * 19.5 + Double(descriptionLines.count) * 18)
        }
    }
    mutating func prepareToastLayout(viewport: Rect) {
        guard [viewport.x, viewport.y, viewport.width, viewport.height].allSatisfy(\.isFinite)
        else {
            toastLayout = nil
            return
        }
        if toastLayout?.viewport != viewport { toastLayout = ToastLayout(viewport: viewport) }
    }
    mutating func enqueueToast(at now: Double) {
        toastSerial += 1
        toasts.append(
            .init(id: toastSerial, began: now, remaining: 4.2, updatedAt: now, exitAt: nil))
        if toasts.count > 5 { toasts.removeFirst(toasts.count - 5) }
        // The source bad tone uses its assertive announcement seam exactly once.
        effects.append(.announce("Error: API key revoked. sk_live_…4f2a"))
    }
    mutating func advanceToasts(at now: Double, active: Bool) {
        for index in toasts.indices {
            if active, !toastPaused, toasts[index].exitAt == nil {
                let deadline = toasts[index].updatedAt + toasts[index].remaining
                toasts[index].remaining = max(
                    0, toasts[index].remaining - max(0, now - toasts[index].updatedAt))
                if toasts[index].remaining == 0 { toasts[index].exitAt = deadline }
            }
            toasts[index].updatedAt = now
        }
        toasts.removeAll { toast in
            toast.exitAt.map { now >= $0 + (reducedMotion ? 0.1 : 0.2) } ?? false
        }
    }
    func toastID(_ value: String) -> Int? {
        let prefix = Self.id + ".toast.close."
        guard value.hasPrefix(prefix) else { return nil }
        return Int(value.dropFirst(prefix.count))
    }
    func toastRect(at index: Int) -> Rect? {
        guard let layout = toastLayout, toasts.indices.contains(index) else { return nil }
        let margin = layout.viewport.width < 640 ? 12.0 : 16.0
        return Rect(
            layout.viewport.x + layout.viewport.width - layout.width - margin,
            layout.viewport.y + layout.viewport.height - 16 - layout.height - Double(
                toasts.count - index - 1) * (layout.height + 8), layout.width, layout.height)
    }
    func toastPresentation(_ toast: Toast) -> (
        opacity: Double, scale: Double, dx: Double, dy: Double
    ) {
        let progress = min(1, max(0, (lastTime - toast.began) / (reducedMotion ? 0.15 : 0.45)))
        let entering = reducedMotion ? progress : Self.toastSpring(progress)
        let exit =
            toast.exitAt.map { Self.toastExit((lastTime - $0) / (reducedMotion ? 0.1 : 0.2)) } ?? 0
        return (
            min(1, max(0, entering)) * (1 - exit), reducedMotion ? 1 : 0.95 + 0.05 * entering,
            reducedMotion ? 0 : 60 * exit, reducedMotion ? 0 : 20 * (1 - entering)
        )
    }
    static let toastSpringSamples: [Double] = {
        let z = 0.75
        func envelope(_ w: Double) -> Double { exp(-z * w) / sqrt(1 - z * z) }
        var lo = 0.5, hi = 200.0
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if envelope(mid) > 0.001 { lo = mid } else { hi = mid }
        }
        let w = hi, wd = w * sqrt(1 - z * z)
        return (0...32).map { index in
            if index == 32 { return 1 }
            let t = Double(index) / 32
            let value = 1 - exp(-z * w * t) * (cos(wd * t) + (z * w / wd) * sin(wd * t))
            return (value * 1000).rounded() / 1000
        }
    }()
    static func toastSpring(_ input: Double) -> Double {
        let fraction = min(1, max(0, input)) * 32, index = min(31, Int(fraction))
        return toastSpringSamples[index]
            + (toastSpringSamples[index + 1] - toastSpringSamples[index])
            * (fraction - Double(index))
    }
    static func toastExit(_ input: Double) -> Double {
        let x = min(1, max(0, input))
        if x == 0 || x == 1 { return x }
        func cubic(_ t: Double, _ a: Double, _ b: Double) -> Double {
            3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t
        }
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if cubic(mid, 0.4, 1) < x { lo = mid } else { hi = mid }
        }
        return cubic((lo + hi) / 2, 0, 1)
    }
}

public extension UILibraryAsyncAlertDialogState {
    /// Supply the union of actual notification hover/focus/drag state. Scrolling
    /// the card offscreen is not a notification pause; hidden owner state is.
    mutating func pauseToasts(_ paused: Bool, at now: Double) {
        guard accepts(now) else { return }
        advanceOwnedWork(through: now)
        toastPaused = paused
    }
    mutating func dismissToast(_ id: Int, at now: Double) {
        guard accepts(now) else { return }
        advanceOwnedWork(through: now)
        if let index = toasts.firstIndex(where: { $0.id == id && $0.exitAt == nil }) {
            toasts[index].exitAt = now
            toastPaused = false
        }
    }
    /// Source bottom-end swipe threshold. A host may animate its direct drag;
    /// only release beyond the end edge dismisses this local notification.
    @discardableResult mutating func swipeToast(
        _ id: Int, offset: Double, velocity: Double, at now: Double
    ) -> Bool {
        guard accepts(now), offset.isFinite, velocity.isFinite, offset > 80 || velocity > 500 else {
            return false
        }
        advanceOwnedWork(through: now)
        guard toasts.contains(where: { $0.id == id && $0.exitAt == nil }) else { return false }
        dismissToast(id, at: now)
        return true
    }
    var toastBounds: [Rect] {
        guard available else { return [] }
        return toasts.indices.compactMap { index in
            guard let rect = toastRect(at: index) else { return nil }
            let p = toastPresentation(toasts[index])
            return Rect(
                rect.x + (rect.width - rect.width * p.scale) / 2 + p.dx,
                rect.y + (rect.height - rect.height * p.scale) / 2 + p.dy, rect.width * p.scale,
                rect.height * p.scale
            ).clipped(to: viewport)
        }
    }
    func drawToasts(
        viewport: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard available, let layout = toastLayout, layout.viewport == viewport else { return }
        for index in toasts.indices {
            let toast = toasts[index]
            guard let rect = toastRect(at: index), rect.width > 0 else { continue }
            let prefix = Self.id + ".toast.\(toast.id)",
                close = Self.id + ".toast.close.\(toast.id)", p = toastPresentation(toast)
            var part = DrawingList<HitAction>(width: viewport.width, height: viewport.height)
            part.commands.append(.backdrop(rect, 14, 1))
            part.commands.append(.rounded(rect, 14, .panel))
            part.commands.append(.roundedStroke(rect.inset(0.5), 14, 1, .line))
            let cy = rect.y + rect.height / 2
            part.commands.append(
                .ellipse(Rect(rect.x + 12, cy - 10, 20, 20), .danger.opacity(0.12)))
            part.commands.append(.icon(Rect(rect.x + 16.5, cy - 5.5, 11, 11), .warning, .danger))
            var y = rect.y + 12
            for line in layout.titleLines {
                part.commands.append(
                    .styledText(
                        Rect(rect.x + 44, y, max(0, rect.width - 96), 19.5),
                        [StyledTextRun(line, .text, style: TextStyle(bold: true))], 13, false))
                y += 19.5
            }
            for line in layout.descriptionLines {
                part.text(line, rect.x + 44, y, max(0, rect.width - 96), size: 12, ink: .muted)
                y += 18
            }
            var region = HitRegion(
                rect, .choose, prefix,
                accessibility: .init(
                    label: "Error: API key revoked. sk_live_…4f2a",
                    role: .group))
            region.accessibility.help =
                "Notification. Dismiss with the close button or swipe toward the right edge."
            part.hits.append(region)
            UIControls.button(
                "", in: Rect(rect.x + rect.width - 40, cy - 16, 32, 32), variant: .ghost,
                state: focused == close ? .focused : (hovered == close ? .hovered : .normal),
                icon: .close,
                action: .choose, value: close, accessibilityLabel: "Dismiss notification",
                into: &part)
            UIFeedbackDrawing.append(
                part, dx: p.dx, dy: p.dy, scale: p.scale,
                anchor: .init(rect.x + rect.width / 2, rect.y + rect.height / 2),
                opacity: p.opacity, interactive: toast.exitAt == nil, clip: viewport, into: &list)
        }
    }
}
