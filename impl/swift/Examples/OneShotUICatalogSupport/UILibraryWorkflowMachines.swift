import StingRender
import Foundation
@testable import OneShotUI

/// DiagramsSection's generic StateMachine, using the exact AGENT_WORKFLOWS.
public struct UILibraryWorkflowMachinesState: Sendable {
    public static let id = "diagrams.workflows", cardIndex = 170, title = "State machine"
    public static let caption =
        "Statechart of the agent workflows, live. Lit states hold jobs right now, dots travel each transition as it happens, guards and fork / join are labelled."
    public typealias Effect = UIWorkflowMachinesState.Effect
    public typealias ScrollResult = UIWorkflowMachinesState.ScrollResult
    public private(set) var model: UIWorkflowMachinesState
    public private(set) var height = 0.0, lastTime = 0.0, metricRevision = 0,
        contentBounds = Rect(0, 0, 0, 0)
    public var chartViewport: Rect { model.chartViewport }
    public var pickerViewport: Rect { model.pickerViewport }
    public var queueViewport: Rect { model.queueViewport }
    public var pickerHorizontalOffset: Double { model.pickerHorizontalOffset }
    public var maximumPickerOffset: Double { model.maximumPickerOffset }
    public var queueHorizontalOffset: Double { model.queueHorizontalOffset }
    public var maximumQueueOffset: Double { model.maximumQueueOffset }
    public func scrollArea(x: Double, y: Double) -> UIWorkflowMachinesState.ScrollArea? {
        model.scrollArea(x: x, y: y)
    }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public var focusedID: String? { model.focusedID }
    private var width = -1.0, top = 0.0, captionLines: [String] = [], body = Rect(0, 0, 0, 0),
        viewport = Rect(0, 0, 0, 0)
    private var available = false, reduced = false, coarse = false, disposed = false,
        headerCommands: [DrawCommand] = []
    public init() {
        model = try! .init(
            graph: UIWorkflowMachinesExamples.agentWorkflows,
            order: UIWorkflowMachinesExamples.order,
            options: .init(speed: 1.5, intake: "request.received"))
    }
    /// Also supports an empty/custom graph so offscreen verification exercises
    /// exactly the same wrapper and drawing path as an application caller.
    public init(
        graph: UIWorkflowMachinesGraph, order: [String]? = nil,
        options: UIWorkflowMachinesOptions? = nil, defaultValue: String? = nil
    ) throws {
        model = try .init(graph: graph, order: order, options: options, defaultValue: defaultValue)
    }
    private func accepts(_ t: Double) -> Bool { !disposed && t.isFinite && t >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, at time: Double = 0, coarse: Bool = false
    ) -> Double {
        guard accepts(time), width.isFinite, width >= 0, width <= 16384, viewportWidth.isFinite,
            viewportWidth >= 0
        else { return height }
        if self.width != width {
            captionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            self.width = width
            metricRevision += 1
        }
        top = 44 + Double(max(1, captionLines.count)) * 16 + 16
        height = top + model.recommendedHeight(width: width, coarse: coarse) + 20
        lastTime = time
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite), body.width > 0, body.width <= 16384, body.height >= 0,
            viewport.width >= 0, viewport.height >= 0
        else { return }
        _ = measure(width: body.width, viewportWidth: viewport.width, at: time, coarse: coarse)
        self.body = body
        self.viewport = viewport
        self.available = available
        reduced = reducedMotion
        self.coarse = coarse
        contentBounds = Rect(
            body.x, body.y + top, body.width,
            model.recommendedHeight(width: body.width, coarse: coarse))
        model.prepare(
            in: contentBounds, viewport: viewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse, id: Self.id)
        var list = DisplayList(width: body.width, height: height)
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init(Self.title, .text, style: .init(bold: true))], 14, false))
        for (i, line) in captionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        headerCommands = list.commands
    }
    private mutating func refresh(at time: Double) {
        prepare(
            in: body, viewport: viewport, at: time, available: available, reducedMotion: reduced,
            coarse: coarse)
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        let accepted = model.activate(value, at: time)
        if accepted { refresh(at: time) }
        return accepted
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String? = nil, at time: Double,
        modifiers: UICompositeModifiers = [], isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard accepts(time) else { return false }
        let accepted = model.key(
            key, focused: focused, at: time, modifiers: modifiers, isEditing: isEditing,
            isComposing: isComposing)
        if accepted { refresh(at: time) }
        return accepted
    }
    @discardableResult public mutating func scrollResult(
        by vertical: Double, horizontal: Double = 0, x: Double, y: Double, at time: Double
    ) -> ScrollResult {
        guard accepts(time) else {
            return .init(
                consumedVertical: 0, consumedHorizontal: 0,
                remainderVertical: vertical.isFinite ? vertical : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        }
        let result = model.scrollResult(by: vertical, horizontal: horizontal, x: x, y: y, at: time)
        if result.handled { refresh(at: time) }
        return result
    }
    public mutating func focus(_ actualID: String?, at time: Double) {
        guard accepts(time) else { return }
        model.focus(actualID, at: time)
        lastTime = time
    }
    public mutating func takeEffects() -> [Effect] { model.takeEffects() }
    public mutating func updateEngine(_ update: (UIWorkflowMachinesEngine) -> Void) {
        guard !disposed else { return }
        model.updateEngine(update)
    }
    @discardableResult public mutating func revealQueuedEvent(_ id: Int, at time: Double) -> Bool {
        guard accepts(time) else { return false }
        let revealed = model.revealQueuedEvent(id, at: time)
        if revealed { refresh(at: time) }
        return revealed
    }
    public mutating func unmount(at time: Double) {
        guard accepts(time) else { return }
        model.unmount(at: time)
        disposed = true
        available = false
        lastTime = time
        headerCommands = []
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard !disposed, body == self.body else { return }
        list.commands.append(contentsOf: headerCommands)
        model.draw(id: Self.id, focused: focused, hovered: hovered, into: &list)
    }
}
