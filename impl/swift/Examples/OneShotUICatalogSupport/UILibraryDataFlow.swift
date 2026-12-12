import StingRender
import Foundation
@testable import OneShotUI

/// The authored DiagramsSection Data flow specimen; all traffic is local demo
/// simulation. The gallery owns its frame scheduler and real input events.
public struct UILibraryDataFlowState: Sendable {
    public static let id = "diagrams.dataflow"
    public private(set) var model: UIDataFlow
    public private(set) var height = 0.0, metricRevision = 0, descriptionLines: [String] = []
    private var width = -1.0, contentY = 0.0, hoveredNode: UIDataFlow.Node?
    public init(seed: UInt64 = 0xDF013) {
        model = UIDataFlow(
            sources: [
                .init("Postgres", icon: .database, color: .accent, rate: 120),
                .init("Stripe", icon: .card, color: .syntaxNumber, rate: 64),
                .init("S3 bucket", icon: .cloud, color: .success, rate: 90),
                .init("Webhooks", icon: .webhook, color: .muted, rate: 40),
                .init("Kafka", icon: .stream, color: .accent, rate: 150),
            ],
            targets: [
                .init("Warehouse", icon: .warehouse, color: .accent, share: 0.45),
                .init("Dashboards", icon: .chart, color: .success, share: 0.3),
                .init("Alerts", icon: .bell, color: .warning, share: 0.1),
                .init("Public API", icon: .code, color: .syntaxNumber, share: 0.15),
            ], simulate: true, seed: seed)
    }
    public var isAnimating: Bool { model.isAnimating }
    public var preferredFrameInterval: Double { model.preferredFrameInterval }
    public var nextDeadline: Double? { model.nextDeadline }
    /// Intrinsic sizing does not sample a clock or change simulation visibility.
    /// Call before taking the gallery's immutable row-height snapshot.
    public mutating func measure(width: Double, viewportWidth: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0, viewportWidth.isFinite else { return }
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                "Sources stream into a processing engine and out to destinations. Hover or tap any node to trace its path.",
                width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        model.prepare(width: width, viewportWidth: viewportWidth, coarse: coarse)
        height = contentY + model.contentSize.height + 20
    }
    /// body.x is inset20; body.y is cardTop. Height includes title, description,
    /// controls, pipeline, metrics and the outer20pt bottom space.
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard body.width.isFinite, body.width >= 0, viewport.width.isFinite, now.isFinite,
            now >= model.lastTime
        else { return }
        measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        let content = Rect(body.x, body.y + contentY, width, model.contentSize.height),
            clip = content.clipped(to: viewport), area = content.width * content.height,
            fraction = area > 0 ? clip.width * clip.height / area : 0
        model.advance(
            at: now, visible: available && fraction >= 0.05, reducedMotion: reducedMotion,
            inView: available && fraction >= 0.3)
        model.prepare(width: width, viewportWidth: viewport.width, coarse: coarse)
        height = contentY + model.contentSize.height + 20
    }
    public func contentBounds(in body: Rect) -> Rect? {
        guard body.width == width else { return nil }
        return Rect(body.x, body.y + contentY, body.width, model.contentSize.height)
    }
    public func layout(in body: Rect) -> UIDataFlow.Layout? {
        contentBounds(in: body).flatMap { model.layout(in: $0) }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard let content = contentBounds(in: body) else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Data flow", .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(id: Self.id, in: content, focused: focused, hovered: hovered, into: &list)
    }
    @discardableResult public mutating func activate(
        _ value: String, at now: Double, touch: Bool = false
    ) -> Bool { model.activate(value, id: Self.id, at: now, touch: touch) }
    @discardableResult public mutating func key(
        _ key: UIDataFlow.Key, from value: String, at now: Double,
        modifiers: UICompositeModifiers = []
    ) -> Bool { model.key(key, from: value, id: Self.id, at: now, modifiers: modifiers) }
    @discardableResult public mutating func setSpeed(_ value: Double, at now: Double) -> Bool {
        model.setSpeed(value, at: now)
    }
    public mutating func hover(_ value: String?, at now: Double) {
        let node = value.flatMap { model.node(for: $0, id: Self.id) }
        guard node != hoveredNode else { return }
        hoveredNode = node
        model.hover(node, at: now)
    }
    public mutating func focus(_ value: String?, at now: Double) {
        model.focus(value.flatMap { model.node(for: $0, id: Self.id) }, at: now)
    }
    public mutating func dismissTrace(at now: Double) {
        hoveredNode = nil
        model.dismissTrace(at: now)
    }
    @discardableResult public mutating func scroll(by delta: Double) -> Bool {
        model.scroll(by: delta)
    }
    public func navigationCandidates(_ hits: [HitRegion]) -> [HitRegion] {
        model.navigationCandidates(hits, id: Self.id)
    }
    public func nodeRect(_ value: String, in body: Rect) -> Rect? {
        guard let content = contentBounds(in: body), let node = model.node(for: value, id: Self.id)
        else { return nil }
        return model.rect(for: node, in: content)
    }
}
