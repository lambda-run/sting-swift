import StingRender
import Foundation
@testable import OneShotUI

/// Exact DataSection.tsx composable accordion demo. The switch is real panel
/// state, owned by the value panel and kept alive by Content(forceMount).
public struct UILibraryAccordionPanel: UIComposableAccordionPanel {
    public let text: String, hasSwitch: Bool
    public private(set) var emailReturnLabel = false, mountCount = 0, unmountCount = 0
    private var lines: [String] = [], switchLines: [String] = [], width = -1.0, coarse = false
    public init(text: String, hasSwitch: Bool = false) {
        self.text = text
        self.hasSwitch = hasSwitch
    }
    public mutating func mount() { mountCount += 1 }
    public mutating func unmount() {
        unmountCount += 1
        emailReturnLabel = false
    }
    public mutating func measure(width: Double, coarse: Bool) -> Double {
        if self.width != width || self.coarse != coarse {
            self.width = width
            self.coarse = coarse
            lines = TextTypography.chunks(text, width: max(1, width), size: 13, mono: false).map(
                \.text)
            switchLines =
                hasSwitch
                ? TextTypography.chunks(
                    "Email me a return label", width: max(1, width - 52), size: 13, mono: false
                ).map(\.text) : []
        }
        return Double(max(1, lines.count)) * 20
            + (hasSwitch ? 8 + max(coarse ? 44 : 32, Double(max(1, switchLines.count)) * 20) : 0)
    }
    public mutating func prepare(_ context: UIComposableAccordionPanelContext) -> DrawingList<
        ControlAction
    > {
        var list = DrawingList<ControlAction>(
            width: context.bounds.width, height: context.bounds.height)
        for (i, line) in lines.enumerated() {
            list.text(line, 0, Double(i) * 20, context.bounds.width, size: 13, ink: .muted)
        }
        if hasSwitch {
            let id = context.id + ".email", y = Double(max(1, lines.count)) * 20 + 8,
                h = max(context.coarse ? 44 : 32, Double(max(1, switchLines.count)) * 20),
                rect = Rect(0, y, context.bounds.width, h)
            // Shared Switch chrome; the label wraps independently at narrow widths.
            UIControls.toggle(
                "", on: emailReturnLabel, in: rect,
                state: !context.enabled ? .disabled : (context.focused == id ? .focused : .normal),
                value: id, into: &list)
            for (i, line) in switchLines.enumerated() {
                list.text(
                    line, 0, y + (h - Double(switchLines.count) * 20) / 2 + Double(i) * 20,
                    max(0, context.bounds.width - 52), size: 13)
            }
            if let i = list.hits.indices.last {
                list.hits[i].accessibility.label = "Email me a return label"
                list.hits[i].accessibility.role = .checkbox
                list.hits[i].accessibility.checked = emailReturnLabel
                list.hits[i].keyboardID = id
            }
        }
        return list
    }
    public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard hasSwitch, value.hasSuffix(".email") else { return false }
        emailReturnLabel.toggle()
        return true
    }
}

public struct UILibraryComposableAccordionState: Sendable {
    public typealias Model = UIComposableAccordion<UILibraryAccordionPanel>
    public static let id = "data.accordion.parts"
    public static let caption =
        "Built from parts: single choice that can close again (collapsible), a disabled item, and a panel kept mounted while closed (forceMount) so its switch keeps its state."
    public private(set) var model: Model, height = 0.0, metricRevision = 0, lastTime = 0.0,
        available = false
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public var preferredFrameInterval: Double { model.preferredFrameInterval }
    public var layout: Model.Layout? { model.layout }
    public var descriptionLines: [String] { captionLines }
    private var captionLines: [String] = [], width = -1.0, viewportWidth = 0.0, contentY = 76.0,
        lastCoarse = false, lastReduced = false, disposed = false
    private var lastBody = Rect(0, 0, 0, 0), lastViewport = Rect(0, 0, 0, 0)
    public init() {
        model = .init(
            items: [
                .init(
                    value: "shipping", title: "Shipping",
                    content: .init(
                        text: "Free over €50. Arrives in 2–4 working days across the EU.")),
                .init(
                    value: "returns", title: "Returns", forceMount: true,
                    content: .init(text: "30 days, no questions asked.", hasSwitch: true)),
                .init(
                    value: "warranty", title: "Warranty", badge: "Soon", disabled: true,
                    content: .init(text: "Two years on every product.")),
            ], mode: .single(collapsible: true), defaultValue: ["shipping"])
    }
    private func accepts(_ t: Double) -> Bool { !disposed && t.isFinite && t >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at time: Double? = nil, coarse: Bool = false
    ) -> Double {
        let t = time ?? lastTime
        guard accepts(t), width.isFinite, width >= 0, width <= 16384, viewportWidth.isFinite,
            viewportWidth >= 0
        else { return height }
        lastTime = t
        if self.width != width {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
        }
        self.width = width
        self.viewportWidth = viewportWidth
        lastCoarse = coarse
        contentY = 44 + Double(max(1, captionLines.count)) * 16 + 16
        let previous = height
        height = contentY + model.measure(width: width, at: t, coarse: coarse) + 20
        if previous != height { metricRevision += 1 }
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
        _ = measure(width: body.width, viewportWidth: viewport.width, at: time, coarse: coarse)
        model.prepare(
            id: Self.id, in: contentBounds(in: body), viewport: viewport, at: time,
            available: available, reducedMotion: reducedMotion, coarse: coarse)
        height = contentY + model.height + 20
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
        height = contentY + model.height + 20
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
        height = contentY + model.height + 20
        return handled
    }
    @discardableResult public mutating func prepareFocus(id: String, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        return model.prepareFocus(id: id, at: time)
    }
    public mutating func focus(_ id: String?, at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.focus(id, at: time)
    }
    public mutating func takeEffects() -> [Model.Effect] { model.takeEffects() }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        model.unmount(at: time)
        available = false
        disposed = true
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
                [.init("Accordion · composable", .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(focused: focused, hovered: hovered, into: &list)
    }
}
