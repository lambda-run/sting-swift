import StingRender
import Foundation
@testable import OneShotUI

public struct UILibraryGlobeState: Sendable {
    public static let id = "diagrams.globe"
    public private(set) var model: UIGlobe, height = 0.0, metricRevision = 0,
        descriptionLines: [String] = []
    private var width = -1.0, contentY = 76.0
    private struct TouchPress: Sendable { let x, y, time: Double }
    private var touchPress: TouchPress?
    public init() { model = UILibraryGeographyFixture.globe() }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { model.nextDeadline }
    public var preferredFrameInterval: Double { model.preferredFrameInterval }
    public var isDragging: Bool { model.isDragging }
    public mutating func takeEffects() -> [UIGlobe.Effect] { model.takeEffects() }
    public mutating func measure(width: Double, viewportWidth: Double, coarse: Bool = false) {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0 else { return }
        if self.width != width {
            self.width = width
            descriptionLines = TextTypography.chunks(
                UILibraryGeographyFixture.globeCaption, width: max(1, width), size: 11, mono: false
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
        let clip = g.globe.clipped(to: viewport), area = g.globe.width * g.globe.height,
            fraction = area > 0 ? clip.width * clip.height / area : 0
        model.advance(
            at: now, visible: available && fraction >= 0.05, reducedMotion: reducedMotion,
            inView: available && fraction >= 0.3)
        if !model.visible { touchPress = nil }
    }
    public func contentBounds(in body: Rect) -> Rect? {
        guard body.width == width else { return nil }
        return Rect(body.x, body.y + contentY, body.width, model.contentSize.height)
    }
    public func layout(in body: Rect) -> UIGlobe.Layout? {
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
                        UILibraryGeographyFixture.globeTitle, .text, style: TextStyle(bold: true))
                ], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(id: Self.id, in: content, focused: focused, hovered: hovered, into: &list)
    }
    @discardableResult public mutating func activate(
        _ value: String, at now: Double, touch: Bool = false
    ) -> Bool { model.activate(value, id: Self.id, at: now, touch: touch) }
    @discardableResult public mutating func key(
        _ key: UIGlobe.Key, from value: String, at now: Double, modifiers: UICompositeModifiers = []
    ) -> Bool { model.key(key, from: value, id: Self.id, at: now, modifiers: modifiers) }
    public mutating func hover(_ value: String?, at now: Double) {
        model.highlight(value.flatMap { model.routeIndex(for: $0, id: Self.id) }, at: now)
    }
    public mutating func focus(_ value: String?, at now: Double) {
        model.focus(value.flatMap { model.routeIndex(for: $0, id: Self.id) }, at: now)
    }
    public mutating func outside(at now: Double) { model.outside(at: now) }
    @discardableResult public mutating func beginDrag(
        x: Double, y: Double, in body: Rect, at now: Double, touch: Bool = false
    ) -> Bool {
        guard now.isFinite, now >= model.lastTime, x.isFinite, y.isFinite,
            let content = contentBounds(in: body), let g = model.layout(in: content),
            g.globe.contains(x, y), model.visible
        else { return false }
        if touch {
            touchPress = TouchPress(x: x, y: y, time: now)
            return true
        }
        return model.beginDrag(x: x, y: y, in: content, at: now, id: Self.id)
    }
    /// Touch drags are claimed after horizontal intent; vertical intent returns
    /// false so the native page keeps its normal scrolling gesture.
    @discardableResult public mutating func drag(
        x: Double, y: Double, in body: Rect, at now: Double
    ) -> Bool {
        guard now.isFinite, now >= model.lastTime, x.isFinite, y.isFinite,
            let content = contentBounds(in: body)
        else { return false }
        if let press = touchPress {
            let dx = abs(x - press.x), dy = abs(y - press.y)
            if max(dx, dy) < 6 { return true }
            touchPress = nil
            if dy > dx { return false }
            let started = model.beginDrag(
                x: press.x, y: press.y, in: content, at: now, touch: true, id: Self.id,
                previousTime: press.time)
            if !started { return false }
        }
        return model.drag(x: x, y: y, in: content, at: now)
    }
    public mutating func endDrag(at now: Double, cancelled: Bool = false) {
        guard now.isFinite, now >= model.lastTime else { return }
        touchPress = nil
        model.endDrag(at: now, cancelled: cancelled)
    }
}
