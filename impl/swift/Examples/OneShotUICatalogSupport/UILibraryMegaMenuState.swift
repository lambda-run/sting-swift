import StingRender
import Foundation
@testable import OneShotUI

/// Native NAV_MEGA specimen. The upstream demo accidentally pins Products with
/// `open={seen ? 0 : null}` and no acknowledgment callback. This gallery uses an
/// intentionally UNCONTROLLED menu so every authored panel remains explorable;
/// a pure SDK test separately preserves the literal controlled-source behavior.
public struct UILibraryMegaMenuState: Sendable {
    public static let componentIndex = 152, id = "navigation.mega"
    public private(set) var model = UIMegaMenuFixtures.menu(), height = 0.0, lastTime = 0.0,
        metricRevision = 0, seen = false, descriptionLines: [String] = []
    private var contentY = 76.0, body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0),
        preparedWidth = -1.0, preparedCoarse = false, descriptionWidth = -1.0, available = false,
        mounted = true
    public init() {}
    public var title: String { "Mega menu" }
    public var caption: String {
        "Hover, tap or focus a top item. The panel morphs between menus instead of closing and reopening."
    }
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { mounted ? model.nextDeadline : nil }
    public var overlayPanels: [Rect] { model.overlayPanels }
    public var host: Rect { Rect(body.x, body.y + contentY, body.width, 420) }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0 else {
            return height
        }
        if width != descriptionWidth {
            descriptionWidth = width
            descriptionLines = TextTypography.chunks(
                caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        height = contentY + 420 + 20
        if preparedWidth != width || preparedCoarse != coarse {
            preparedWidth = width
            preparedCoarse = coarse
            UIMegaMenuFixtures.configureChrome(&model, width: width, coarse: coarse)
        }
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at time: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard mounted, accepts(time), UIMegaMenu.valid(body), UIMegaMenu.valid(viewport) else {
            return
        }
        self.body = body
        self.viewport = viewport
        self.available = available
        lastTime = time
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        model.advance(
            at: time, visible: available && body.clipped(to: viewport).height > 0,
            reducedMotion: reducedMotion)
        model.prepare(
            in: host, viewport: viewport, at: time, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
        let intersection = host.clipped(to: viewport),
            fraction =
                host.width > 0 && host.height > 0
                ? intersection.width * intersection.height / (host.width * host.height) : 0
        if !seen, available, fraction >= 0.6 {
            seen = true
            model.open(0, at: time)
        }
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body == self.body else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [.init(title, .text, style: .init(bold: true))], 14, false))
        for (index, line) in descriptionLines.enumerated() {
            list.text(
                line, body.x, body.y + 44 + Double(index) * 16, body.width, size: 11, ink: .muted)
        }
        model.draw(focused: focused, hovered: hovered, into: &list)
    }
    public mutating func takeEffects() -> [UIMegaMenu.Effect] { model.takeEffects() }
    @discardableResult public mutating func activate(
        _ value: String, at time: Double, activation: UILinkActivation = .primary,
        modifiers: UICompositeModifiers = []
    ) -> Bool {
        guard mounted, available, accepts(time) else { return false }
        lastTime = time
        return model.activate(value, at: time, activation: activation, modifiers: modifiers)
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        isEditing: Bool = false, isComposing: Bool = false
    ) -> Bool {
        guard mounted, accepts(time), !isComposing else { return false }
        let converted: UICompositeKey
        switch key {
        case "ArrowLeft": converted = .left
        case "ArrowRight": converted = .right
        case "ArrowUp": converted = .up
        case "ArrowDown": converted = .down
        case "Home": converted = .home
        case "End": converted = .end
        case "Enter": converted = .enter
        case " ": converted = .space
        case "Escape": converted = .escape
        case "Tab": converted = .tab
        default: return false
        }
        lastTime = time
        return model.key(
            converted, focused: focused, at: time, modifiers: modifiers, editing: isEditing)
    }
    @discardableResult public mutating func acknowledgeFocus(id: String, at time: Double) -> Bool {
        guard mounted, accepts(time) else { return false }
        lastTime = time
        return model.acknowledgeFocus(id: id, at: time)
    }
    public mutating func hover(
        _ value: String?, x: Double, y: Double, at time: Double, mouse: Bool = true
    ) {
        guard mounted, accepts(time) else { return }
        lastTime = time
        model.hover(
            value, at: time, mouse: mouse,
            insidePanel: model.current != nil && model.panelRect.contains(x, y))
    }
    public mutating func outside(at time: Double, escape: Bool = false, focusInside: Bool = false) {
        guard mounted, accepts(time) else { return }
        lastTime = time
        model.outside(at: time, escape: escape, focusInside: focusInside)
    }
    public mutating func blur(outside: Bool, at time: Double) {
        guard mounted, accepts(time) else { return }
        lastTime = time
        model.blur(outside: outside, at: time)
    }
    public mutating func scrollResult(
        by delta: Double, horizontal: Double = 0, x: Double, y: Double, at time: Double
    ) -> UIMegaMenu.ScrollResult {
        guard mounted, accepts(time) else {
            return .init(
                remainderVertical: delta.isFinite ? delta : 0,
                remainderHorizontal: horizontal.isFinite ? horizontal : 0)
        }
        lastTime = time
        return model.scrollResult(by: delta, horizontal: horizontal, x: x, y: y, at: time)
    }
    @discardableResult public mutating func prepareFocus(id: String, at time: Double) -> Bool {
        guard mounted, available, accepts(time) else { return false }
        lastTime = time
        return model.prepareFocus(id: id, at: time)
    }
    public mutating func unmount(at time: Double) {
        guard mounted, accepts(time) else { return }
        lastTime = time
        model.unmount(at: time)
        mounted = false
        available = false
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
}
