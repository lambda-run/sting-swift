import StingRender
import Foundation
import OneShotUI

/// Exact local AddressAutocomplete showcase. This is one regular column card;
/// the four fields, menu and flash animation are the reusable SDK component.
public struct UILibraryAddressState: Sendable {
    public static let cardIndex = 151, id = "forms.address"
    public static let title = "Address autocomplete",
        caption = "Type a street; picking a result fills the rest"
    public private(set) var model = UIAddressAutocompleteFixtures.make(),
        layout = UIAddressAutocompleteLayout()
    public private(set) var height = 302.0, lastTime = 0.0, descriptionLines: [String] = [],
        metricRevision = 0
    private var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), contentY = 76.0,
        descriptionWidth = -1.0
    private var coarse = false, available = false, visible = false, reducedMotion = false,
        mounted = true
    public init() {}
    public var isAnimating: Bool { model.isAnimating }
    public var nextDeadline: Double? { mounted ? model.nextDeadline : nil }
    public var fields: [UIAddressAutocompleteLayout.FieldDescriptor] {
        available && visible && mounted ? layout.fields : []
    }
    public var overlayPanels: [Rect] { model.shown ? layout.popup.map { [$0.panel] } ?? [] : [] }
    public var isCapturing: Bool { false }
    private func accepts(_ now: Double) -> Bool { mounted && now.isFinite && now >= lastTime }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0 else {
            return 0
        }
        self.coarse = coarse
        if descriptionWidth != width {
            descriptionWidth = width
            descriptionLines = TextTypography.chunks(
                Self.caption, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            metricRevision += 1
        }
        contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
        height = contentY + UIAddressAutocompleteLayout.height + 20
        return height
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool = true,
        reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(now), UIAddressAutocompleteLayout.valid(body),
            UIAddressAutocompleteLayout.valid(viewport)
        else { return }
        lastTime = now
        self.body = body
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        let readable = body.clipped(to: viewport)
        visible = available && readable.width > 0 && readable.height > 0
        _ = measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
        model.advance(at: now, visible: visible, reducedMotion: reducedMotion, available: available)
        layout.prepare(
            &model,
            in: Rect(body.x, body.y + contentY, body.width, UIAddressAutocompleteLayout.height),
            viewport: viewport, coarse: coarse)
    }
    private mutating func reprepare() {
        prepare(
            in: body, viewport: viewport, at: lastTime, available: available,
            reducedMotion: reducedMotion, coarse: coarse)
    }
    public mutating func takeEffects() -> [UIAddressAutocomplete.Effect] { model.takeEffects() }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout DisplayList
    ) {
        guard mounted, body == self.body else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun(Self.title, .text, style: TextStyle(bold: true))], 14, false))
        for (i, line) in descriptionLines.enumerated() {
            list.text(line, body.x, body.y + 44 + Double(i) * 16, body.width, size: 11, ink: .muted)
        }
        UIAddressAutocompleteDrawing.draw(
            model, layout: layout, focused: focused, hovered: hovered, nativeInputs: nativeInputs,
            into: &list)
    }
    public func drawOverlays(viewport: Rect, into list: inout DisplayList) {
        guard mounted else { return }
        UIAddressAutocompleteDrawing.drawPopup(
            model, layout: layout, viewport: viewport, into: &list)
    }
    private func descriptor(_ id: String, generation: UInt64?) -> UIAddressAutocompleteLayout
        .FieldDescriptor?
    { fields.first { $0.id == id && (generation == nil || $0.generation == generation) } }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available else { return false }
        lastTime = now
        if let field = descriptor(value, generation: nil) {
            model.requestFocus(field.field, at: now)
            reprepare()
            return true
        }
        let prefix = Self.id + ".option."
        guard value.hasPrefix(prefix), let index = Int(value.dropFirst(prefix.count)),
            model.pick(index, at: now)
        else { return false }
        reprepare()
        return true
    }
    /// The host prevents focus loss on option pointer-down, then dispatches its
    /// ordinary click activation. Do not make a new native editor for a row.
    public func preservesNativeFocus(_ value: String) -> Bool {
        model.shown && value.hasPrefix(Self.id + ".option.")
    }
    @discardableResult public mutating func acknowledgeFocus(
        id: String, generation: UInt64? = nil, at now: Double
    ) -> Bool {
        guard accepts(now), let field = descriptor(id, generation: generation) else { return false }
        lastTime = now
        let accepted = model.acknowledgeFocus(field.field, generation: field.generation, at: now)
        reprepare()
        return accepted
    }
    @discardableResult public mutating func updateField(
        id: String, text: String, at now: Double, isComposing: Bool = false,
        generation: UInt64? = nil
    ) -> Bool {
        guard accepts(now), let field = descriptor(id, generation: generation) else { return false }
        lastTime = now
        model.input(text, field: field.field, isComposing: isComposing, at: now)
        reprepare()
        return true
    }
    @discardableResult public mutating func commitField(
        id: String, at now: Double, generation: UInt64? = nil
    ) -> Bool {
        guard accepts(now), descriptor(id, generation: generation) != nil else { return false }
        lastTime = now
        model.blur(at: now)
        reprepare()
        return true
    }
    @discardableResult public mutating func cancelField(
        id: String, at now: Double, generation: UInt64? = nil
    ) -> Bool {
        guard accepts(now), descriptor(id, generation: generation) != nil else { return false }
        lastTime = now
        model.dismiss(at: now)
        reprepare()
        return true
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at now: Double, isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), available, focused == Self.id + ".street" else { return false }
        lastTime = now
        let mapped: UIAddressAutocomplete.Key
        switch key {
        case "ArrowDown": mapped = .down
        case "ArrowUp": mapped = .up
        case "Enter": mapped = .enter
        case "Escape": mapped = .escape
        case "Tab": mapped = .tab
        case "Home": mapped = .home
        case "End": mapped = .end
        default: mapped = .other
        }
        let handled = model.key(mapped, isComposing: isComposing, at: now)
        reprepare()
        return handled
    }
    public mutating func hover(_ value: String?) {
        guard let value, value.hasPrefix(Self.id + ".option."),
            let index = Int(value.dropFirst((Self.id + ".option.").count))
        else { return }
        model.hover(index)
    }
    public mutating func dismissOverlays(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.dismiss(at: now)
        reprepare()
    }
    public struct ScrollResult: Sendable, Equatable {
        public let handled: Bool, consumedVertical, remainderVertical, remainderHorizontal: Double
        public init(
            handled: Bool, consumedVertical: Double, remainderVertical: Double,
            remainderHorizontal: Double
        ) {
            self.handled = handled
            self.consumedVertical = consumedVertical
            self.remainderVertical = remainderVertical
            self.remainderHorizontal = remainderHorizontal
        }
    }
    public mutating func scrollResult(
        by delta: Double, horizontal: Double = 0, x: Double, y: Double, at now: Double
    ) -> ScrollResult {
        let dv = delta.isFinite ? delta : 0, dh = horizontal.isFinite ? horizontal : 0
        guard accepts(now), model.shown, x.isFinite, y.isFinite, let popup = layout.popup,
            popup.panel.contains(x, y)
        else {
            return .init(
                handled: false, consumedVertical: 0, remainderVertical: dv, remainderHorizontal: dh)
        }
        lastTime = now
        let transfer = model.scroll(by: dv)
        return .init(
            handled: true, consumedVertical: dv - transfer.remainder,
            remainderVertical: transfer.remainder, remainderHorizontal: dh)
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        model.unmount(at: now)
        mounted = false
        available = false
        visible = false
    }
}
