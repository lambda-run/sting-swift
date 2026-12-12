import StingRender
import Foundation
@testable import OneShotUI

/// Card153. Scripted source fixtures are a deterministic stand-in for a real
/// provider. The reusable SDK itself performs no timer, task, network or I/O.
public struct UILibraryAICanvasState: Sendable {
    public static let id = "ai.canvas"
    public static let caption =
        "Chat with a document. Stream edits, inspect versions, or ask about any line."
    public private(set) var model: UIAICanvas, height = 0.0, lastTime = 0.0, available = false
    public var fields: [UIAICanvas.FieldDescriptor] { model.fields }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? {
        [model.nextDeadline, scheduled?.deadline].compactMap { $0 }.min()
    }
    public var previewDescriptor: UIAICanvasPreview.Document? { model.previewDescriptor }
    public var generation: UInt64 { model.generation }
    private struct Scheduled: Sendable { let request: UIAICanvas.Request, deadline: Double }
    private var scheduled: Scheduled?, effects: [UIAICanvas.Effect] = [],
        lastBody = Rect(0, 0, 0, 0), lastViewport = Rect(0, 0, 0, 0), viewportWidth = 0.0,
        width = -1.0, lastReduced = false, lastCoarse = false, contentY = 76.0,
        captionLines: [String] = [], disposed = false
    public init() { model = UIAICanvasFixtures.model() }
    public init(model: UIAICanvas) {
        self.model = model
        lastTime = model.lastTime
    }
    private func accepts(_ time: Double) -> Bool {
        !disposed && time.isFinite && time >= lastTime && time >= model.lastTime
    }
    private static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy(\.isFinite)
            && r.width >= 0 && r.height >= 0
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, width <= 16384, viewportWidth >= 0
        else { return height }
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
            contentY + UIAICanvas.measuredHeight(width: width, viewportWidth: viewportWidth) + 20
        return height
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, max(0, height - contentY - 20))
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time), Self.valid(body), Self.valid(viewport), body.width <= 16384,
            body.height <= 65536
        else { return }
        lastTime = time
        lastBody = body
        lastViewport = viewport
        lastReduced = reducedMotion
        lastCoarse = coarse
        self.available = available
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        if let scheduled, time >= scheduled.deadline {
            self.scheduled = nil
            _ = model.complete(
                generation: scheduled.request.generation,
                reply: UIAICanvasFixtures.response(to: scheduled.request), at: time)
        }
        model.prepare(
            id: Self.id, in: contentBounds(in: body), viewport: viewport,
            viewportWidth: viewportWidth, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
        if !model.visible { discardUnavailableFocus() }
        collect()
    }
    private mutating func collect() {
        for effect in model.takeEffects() {
            switch effect {
            case .respond(let request), .explain(let request):
                scheduled = .init(request: request, deadline: lastTime + UIAICanvasFixtures.latency)
            case .cancelRequest(let generation):
                if scheduled?.request.generation == generation { scheduled = nil }
            default: effects.append(effect)
            }
        }
    }
    public mutating func takeEffects() -> [UIAICanvas.Effect] {
        collect()
        if !model.visible { discardUnavailableFocus() }
        defer { effects = [] }
        return effects
    }
    private mutating func discardUnavailableFocus() {
        effects.removeAll { effect in
            switch effect {
            case .focus, .reveal: return true
            default: return false
            }
        }
    }
    private mutating func refresh(at time: Double) {
        model.prepare(
            id: Self.id, in: contentBounds(in: lastBody), viewport: lastViewport,
            viewportWidth: viewportWidth, at: time, available: available,
            reducedMotion: lastReduced, coarse: lastCoarse)
        collect()
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        let handled = model.activate(value, at: time)
        collect()
        if handled { refresh(at: time) }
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
        if handled { refresh(at: time) }
        return handled
    }
    @discardableResult public mutating func prepareFocus(id: String, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        let handled = model.prepareFocus(id: id, at: time)
        collect()
        if handled { refresh(at: time) }
        return handled
    }
    public mutating func focus(_ value: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.focus(value, at: time)
        collect()
    }
    public mutating func updateField(
        _ value: String, text: String, isComposing: Bool = false, generation: UInt64? = nil,
        at time: Double
    ) {
        guard accepts(time) else { return }
        lastTime = time
        model.updateField(
            value, text: text, isComposing: isComposing, generation: generation, at: time)
        collect()
        refresh(at: time)
    }
    @discardableResult public mutating func commitField(_ value: String, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        lastTime = time
        let handled = model.commitField(value, at: time)
        collect()
        if handled { refresh(at: time) }
        return handled
    }
    public mutating func cancelField(_ value: String, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.cancelField(value, at: time)
        collect()
    }
    public mutating func acknowledgeCopy(_ generation: UInt64, success: Bool, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.acknowledgeCopy(generation, success: success, at: time)
        collect()
        refresh(at: time)
    }
    public mutating func acknowledgePreview(
        generation: UInt64, error: String? = nil, at time: Double
    ) {
        guard accepts(time) else { return }
        lastTime = time
        model.acknowledgePreview(generation: generation, error: error, at: time)
        collect()
    }
    public mutating func setPreviewTheme(_ theme: UIAICanvasPreview.Theme, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.setPreviewTheme(theme, at: time)
        collect()
        refresh(at: time)
    }
    @discardableResult public mutating func scroll(
        by dy: Double, horizontal dx: Double, x: Double, y: Double, at time: Double
    ) -> UIAICanvas.ScrollResult {
        guard accepts(time), available else {
            return .init(
                consumedVertical: 0, consumedHorizontal: 0, remainderVertical: dy.isFinite ? dy : 0,
                remainderHorizontal: dx.isFinite ? dx : 0)
        }
        lastTime = time
        let result = model.scroll(by: dy, horizontal: dx, x: x, y: y, at: time)
        collect()
        if result.handled { refresh(at: time) }
        return result
    }
    public mutating func cancel(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.cancel(at: time)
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
        hits.filter { hit in
            guard hit.value.hasPrefix(Self.id + "."), hit.acceptsInput else { return false }
            if hit.value.hasPrefix(Self.id + ".line.") {
                return hit.value == Self.id + ".line.\(model.activeLine)"
            }
            if hit.value.hasPrefix(Self.id + ".mode.") {
                return hit.value == Self.id + ".mode." + model.view.rawValue
            }
            return true
        }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout DisplayList
    ) {
        guard body == lastBody, !disposed else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init("AI canvas", .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(
            id: Self.id, focused: focused, hovered: hovered, nativeInputs: nativeInputs, into: &list
        )
    }
}
