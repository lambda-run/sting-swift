import StingRender
import Foundation
@testable import OneShotUI

/// Card157, AISection.tsx:403. The source demo's local async vote callback
/// resolves true after 300 ms. This adapter is caller-clock driven, with no tasks.
public struct UILibraryModelComparisonState: Sendable {
    public static let id = "ai.comparison"
    public static let caption =
        "Same prompt, three models, streamed side by side with latency, speed and cost. Vote for the best."
    public private(set) var model: UIModelComparison, height = 0.0, metricRevision = 0,
        lastTime = 0.0, available = false
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? {
        [model.nextDeadline, scheduled?.deadline].compactMap { $0 }.min()
    }
    public var preferredFrameInterval: Double { model.preferredFrameInterval }
    public var layout: UIModelComparison.Layout? { model.layout }
    public var descriptionLines: [String] { captionLines }
    private struct Scheduled: Sendable {
        let request: UIModelComparison.VoteRequest, deadline: Double
    }
    private var scheduled: Scheduled?, effects: [UIModelComparison.Effect] = [],
        captionLines: [String] = [], contentY = 76.0, width = -1.0, viewportWidth = 0.0,
        lastCoarse = false, lastReduced = false, disposed = false, lastBody = Rect(0, 0, 0, 0),
        lastViewport = Rect(0, 0, 0, 0)
    public init() { model = UIModelComparisonFixtures.model() }
    public init(model: UIModelComparison) {
        self.model = model
        lastTime = model.lastTime
    }
    private func accepts(_ t: Double) -> Bool {
        !disposed && t.isFinite && t >= lastTime && t >= model.lastTime
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, width <= 16384, viewportWidth.isFinite, viewportWidth >= 0
        else { return height }
        let changed =
            self.width != width || self.viewportWidth != viewportWidth || lastCoarse != coarse
        if self.width != width {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        self.width = width
        self.viewportWidth = viewportWidth
        lastCoarse = coarse
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
        height =
            contentY + model.measure(width: width, viewportWidth: viewportWidth, coarse: coarse)
            + 20
        if changed { metricRevision += 1 }
        return height
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, height - contentY - 20))
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width >= 0, body.width <= 16384, body.height >= 0,
            viewport.width >= 0, viewport.height >= 0
        else { return }
        lastTime = time
        lastBody = body
        lastViewport = viewport
        lastReduced = reducedMotion
        self.available = available
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        if let scheduled, time >= scheduled.deadline {
            self.scheduled = nil
            _ = model.completeVote(
                generation: scheduled.request.generation, result: .recorded, at: time)
        }
        model.prepare(
            id: Self.id, in: contentBounds(in: body), viewport: viewport,
            viewportWidth: viewportWidth, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
        collect()
    }
    private mutating func collect() {
        for effect in model.takeEffects() {
            switch effect {
            case .vote(let request):
                scheduled = .init(
                    request: request, deadline: lastTime + UIModelComparisonFixtures.voteLatency)
            case .cancelVote(let generation):
                if scheduled?.request.generation == generation { scheduled = nil }
            default: effects.append(effect)
            }
        }
        if !model.visible {
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
        }
    }
    public mutating func takeEffects() -> [UIModelComparison.Effect] {
        collect()
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    public mutating func advance(
        at time: Double, visible: Bool = true, reducedMotion: Bool = false, coarse: Bool = false
    ) {
        prepare(
            in: lastBody, viewport: lastViewport, at: time, available: visible,
            reducedMotion: reducedMotion, coarse: coarse)
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        let handled = model.activate(value, at: time)
        collect()
        return handled
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        let handled = model.key(
            key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
            isComposing: isComposing)
        collect()
        return handled
    }
    @discardableResult public mutating func prepareFocus(id: String, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        let handled = model.prepareFocus(id: id, at: time)
        collect()
        return handled
    }
    public mutating func focus(_ value: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.focus(value, at: time)
        collect()
    }
    @discardableResult public mutating func scroll(
        by dy: Double, horizontal dx: Double = 0, x: Double = 0, y: Double = 0, at time: Double
    ) -> UIModelComparison.ScrollResult {
        if accepts(time) { lastTime = time }
        return model.scroll(by: dy, horizontal: dx, x: x, y: y, at: time)
    }
    public mutating func cancelVote(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.cancelVote(at: time)
        collect()
    }
    public mutating func stop(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.stop(at: time)
        collect()
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        effects.removeAll(keepingCapacity: true)
        scheduled = nil
        model.unmount(at: time)
        collect()
        disposed = true
        available = false
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hits.filter { $0.value.hasPrefix(Self.id + ".") && $0.acceptsInput }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body == lastBody, !disposed else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init("Model comparison", .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(id: Self.id, focused: focused, hovered: hovered, into: &list)
    }
}
