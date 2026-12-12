import StingRender
import Foundation
@testable import OneShotUI

public struct UILibraryMapState: Sendable {
    public static let id = "diagrams.map"
    public private(set) var model: UIWorldMap, height = 0.0, metricRevision = 0,
        descriptionLines: [String] = []
    private var width = -1.0, contentY = 76.0
    public init(model: UIWorldMap = UILibraryGeographyFixture.map()) { self.model = model }
    public mutating func takeEffects() -> [UIWorldMap.Effect] { model.takeEffects() }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public var preferredFrameInterval: Double { model.preferredFrameInterval }
    public mutating func measure(width: Double, viewportWidth: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0 else { return }
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                UILibraryGeographyFixture.mapCaption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        model.prepare(width: width, viewportWidth: viewportWidth, coarse: coarse)
        height = contentY + model.contentSize.height + 20
    }
    /// body = (card.x+20, card.y, card.width-40, card.height).
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard
            [
                body.x, body.y, body.width, viewport.x, viewport.y, viewport.width, viewport.height,
                now,
            ].allSatisfy(\.isFinite), body.width >= 0, viewport.width >= 0, now >= model.lastTime
        else { return }
        measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        guard let g = layout(in: body) else { return }
        let clip = g.map.clipped(to: viewport), area = g.map.width * g.map.height,
            fraction = area > 0 ? clip.width * clip.height / area : 0
        model.advance(
            at: now, visible: available && fraction > 0, reducedMotion: reducedMotion,
            inView: available && fraction >= 0.25)
    }
    public func contentBounds(in body: Rect) -> Rect? {
        guard body.width == width else { return nil }
        return Rect(body.x, body.y + contentY, body.width, model.contentSize.height)
    }
    public func layout(in body: Rect) -> UIWorldMap.Layout? {
        contentBounds(in: body).flatMap { model.layout(in: $0) }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard let content = contentBounds(in: body) else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [
                    StyledTextRun(
                        UILibraryGeographyFixture.mapTitle, .text, style: TextStyle(bold: true))
                ], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        // Native Tab navigation owns one composite ID. Paint the selected
        // metric leaf while preserving the raw accessibility identities.
        let paintedFocus =
            focused == Self.id + ".metrics"
            ? model.id(for: .metric(model.metric), id: Self.id) : focused
        model.draw(id: Self.id, in: content, focused: paintedFocus, hovered: hovered, into: &list)
    }
    public func drawOverlays(in body: Rect, viewport: Rect, into list: inout DisplayList) {
        guard let content = contentBounds(in: body) else { return }
        model.drawTooltip(in: content, viewport: viewport, into: &list)
    }
    @discardableResult public mutating func activate(
        _ value: String, at now: Double, touch: Bool = false
    ) -> Bool { model.activate(value, id: Self.id, at: now, touch: touch) }
    @discardableResult public mutating func key(
        _ key: UIWorldMap.Key, from value: String, at now: Double,
        modifiers: UICompositeModifiers = []
    ) -> Bool { model.key(key, from: value, id: Self.id, at: now, modifiers: modifiers) }
    public mutating func hover(_ value: String?, at now: Double) {
        model.hover(value.flatMap { model.control(for: $0, id: Self.id) }, at: now)
    }
    public mutating func focus(_ value: String?, at now: Double) {
        model.focus(value.flatMap { model.control(for: $0, id: Self.id) }, at: now)
    }
    public mutating func outside(at now: Double) { model.outside(at: now) }
    public mutating func hideTooltip(at now: Double) { model.hideTooltip(at: now) }
    /// Call for the single map pointer surface; hit tests use exact country
    /// contours and hub radii instead of country bounding rectangles.
    public mutating func pointerMove(
        x: Double, y: Double, in body: Rect, at now: Double, touch: Bool = false
    ) {
        guard now.isFinite, now >= model.lastTime, x.isFinite, y.isFinite,
            let content = contentBounds(in: body)
        else { return }
        let point = UIChartVertex(x, y)
        if let hub = model.hubIndex(at: point, in: content) {
            model.hover(.hub(hub), point: point, touch: touch, at: now)
        } else if let country = model.countryID(at: point, in: content) {
            model.hover(.country(country), point: point, touch: touch, at: now)
        } else {
            model.hover(nil, at: now)
        }
    }
    public mutating func pointerDown(
        x: Double, y: Double, in body: Rect, at now: Double, touch: Bool = false
    ) { pointerMove(x: x, y: y, in: body, at: now, touch: touch) }
}
