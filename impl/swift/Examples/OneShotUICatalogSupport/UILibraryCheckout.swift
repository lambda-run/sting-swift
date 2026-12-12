import StingRender
import Foundation
@testable import OneShotUI

/// The PagesSection local pretend provider. Exactly the source delays, no charge,
/// network request, persistence, or wall-clock read. Expiry date is host-injected.
public struct UILibraryCheckoutState: Sendable {
    public static let prefix = "pages.checkout"
    public static let summary =
        "Steps with an order summary. Demo only: nothing is charged. Try the promo code SAVE10, a card number to see the brand detected, and 4000 0000 0000 0002 for a declined payment."
    public static let demoPromo = "SAVE10", declinedCard = "4000000000000002"
    public private(set) var checkout: UICheckout
    public private(set) var lastTime = 0.0, visible = false, reducedMotion = false, mounted = true
    public private(set) var bounds = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0)
    private enum Work: Sendable {
        case promo(UInt64, String)
        case payment(UInt64, Bool)
    }
    private struct Pending: Sendable {
        let deadline: Double
        let work: Work
    }
    private var pending: [Pending] = [], effects: [UICheckout.Effect] = []
    private var measuredWidth = -1.0, descriptionLines: [String] = [], contentY = 76.0
    public private(set) var metricRevision = 0
    public init(currentYear: Int = 2026, currentMonth: Int = 11) {
        checkout = UICheckout(
            items: [
                UICheckoutItem(
                    id: "pro", name: "Pro plan", detail: "Annual · 5 seats", price: 1152, qty: 1,
                    swatch: [.accent, .success]),
                UICheckoutItem(
                    id: "storage", name: "Extra storage", detail: "100 GB add-on", price: 48,
                    qty: 1, swatch: [.syntaxString, .warning]),
            ],
            defaultDetails: UICheckoutDetails(
                name: "Alex Lee", email: "alex@northwind.example",
                address: "Bahnhofstrasse 21, 8001 Zürich"), promoEnabled: true,
            currentYear: currentYear, currentMonth: currentMonth, localeIdentifier: "en-GB")
    }
    public var contentHeight: Double { contentY + checkout.contentHeight + 20 }
    public var height: Double { contentHeight }
    public var isAnimating: Bool { checkout.isAnimating }
    public var nextDeadline: Double? { checkout.nextDeadline }
    /// Must remain scheduled while this gallery card is offscreen.
    public var providerDeadline: Double? { pending.map(\.deadline).min() }
    public var hasPendingWork: Bool { !pending.isEmpty }
    public var editors: [UICheckout.Editor] {
        checkout.editors(id: Self.prefix, in: contentBounds(in: bounds))
    }
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0 else {
            return contentHeight
        }
        if measuredWidth != width {
            measuredWidth = width
            descriptionLines = TextTypography.chunks(
                Self.summary, width: max(1, width), size: 11, mono: false
            ).map(\.text)
            contentY = 44 + Double(max(1, descriptionLines.count)) * 16 + 16
            metricRevision += 1
        }
        checkout.prepare(width: width, viewportWidth: viewportWidth, coarse: coarse)
        return contentHeight
    }
    public func contentBounds(in body: Rect) -> Rect {
        Rect(body.x, body.y + contentY, body.width, checkout.contentHeight)
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    private mutating func collect(at now: Double) {
        for effect in checkout.takeEffects() {
            switch effect {
            case .validatePromo(let id, let code):
                pending.append(Pending(deadline: now + 0.3, work: .promo(id, code)))
            case .pay(let id, _, let card):
                pending.append(
                    Pending(
                        deadline: now + 1.1, work: .payment(id, card.number == Self.declinedCard)))
            case .focusReveal(let field): effects.append(.focusReveal(Self.prefix + "." + field))
            case .completed: effects.append(effect)
            }
        }
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now), mounted else { return }
        self.visible = visible
        self.reducedMotion = reducedMotion
        // Adopt the current visibility before delivering work at its original
        // causal deadline. A long time gap never re-times a completion to now.
        checkout.advance(at: checkout.lastTime, visible: visible, reducedMotion: reducedMotion)
        while let index = pending.indices.min(by: { pending[$0].deadline < pending[$1].deadline }),
            pending[index].deadline <= now
        {
            let event = pending.remove(at: index)
            switch event.work {
            case .promo(let id, let code):
                checkout.resolvePromo(
                    id: id, outcome: code == Self.demoPromo ? .valid(0.1) : .invalid,
                    at: event.deadline)
            case .payment(let id, let declined):
                checkout.resolvePayment(
                    id: id,
                    outcome: declined
                        ? .failure("Your card was declined. Try another card.") : .success,
                    at: event.deadline)
            }
            collect(at: event.deadline)
        }
        checkout.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        lastTime = now
    }
    public mutating func prepare(
        in bounds: Rect, viewport: Rect, at now: Double, available: Bool, reducedMotion: Bool,
        coarse: Bool = false
    ) {
        guard accepts(now), mounted,
            [
                bounds.x, bounds.y, bounds.width, bounds.height, viewport.x, viewport.y,
                viewport.width, viewport.height,
            ].allSatisfy(\.isFinite), bounds.width >= 0, bounds.height >= 0, viewport.width >= 0,
            viewport.height >= 0
        else { return }
        measure(width: bounds.width, viewportWidth: viewport.width, coarse: coarse)
        let shown = contentBounds(in: bounds).clipped(to: viewport),
            visible = available && shown.width > 0 && shown.height > 0
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        self.bounds = bounds
        self.viewport = viewport
        checkout.prepare(width: bounds.width, viewportWidth: viewport.width, coarse: coarse)
    }
    public mutating func activate(_ value: String, at now: Double) {
        guard accepts(now), mounted else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let action =
            value.hasPrefix(Self.prefix + ".")
            ? String(value.dropFirst(Self.prefix.count + 1)) : value
        checkout.activate(action, at: now)
        collect(at: now)
    }
    public mutating func key(_ key: String, focused: String? = nil, at now: Double) -> Bool {
        guard accepts(now), mounted else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let focused = focused.map {
            $0.hasPrefix(Self.prefix + ".") ? String($0.dropFirst(Self.prefix.count + 1)) : $0
        }
        let handled = checkout.key(key, focused: focused, at: now)
        collect(at: now)
        return handled
    }
    public mutating func input(
        field: String, text: String, selection: NSRange, isComposing: Bool = false, at now: Double
    ) -> UIFormattedEdit {
        guard accepts(now), mounted else {
            return UIFormattedEdit(text, selection: selection, accepted: false)
        }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let field =
            field.hasPrefix(Self.prefix + ".")
            ? String(field.dropFirst(Self.prefix.count + 1)) : field
        let result = checkout.input(
            field: field, text: text, selection: selection, isComposing: isComposing, at: now)
        collect(at: now)
        return result
    }
    public mutating func scrollCountry(pixels: Double, at now: Double) {
        guard accepts(now), mounted, pixels.isFinite else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        checkout.scrollCountry(pixels: pixels, at: now)
        collect(at: now)
    }
    public mutating func setValidationDate(year: Int, month: Int, at now: Double) {
        guard accepts(now), mounted else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        checkout.setValidationDate(year: year, month: month, at: now)
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: false, reducedMotion: reducedMotion)
        checkout.unmount(at: now)
        mounted = false
        pending = []
        effects = []
        lastTime = now
    }
    public mutating func takeEffects() -> [UICheckout.Effect] {
        let result = effects
        effects = []
        return result
    }
    public func draw<L: ControlDrawing>(
        in bounds: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout L
    ) {
        guard bounds.width == measuredWidth else { return }
        list.commands.append(
            .styledText(
                Rect(bounds.x, bounds.y + 18, bounds.width, 23),
                [StyledTextRun("Checkout", .text, style: TextStyle(bold: true))], 14, false))
        for (index, line) in descriptionLines.enumerated() {
            list.text(
                line, bounds.x, bounds.y + 44 + Double(index) * 16, bounds.width, size: 11,
                ink: .muted)
        }
        checkout.draw(
            id: Self.prefix, in: contentBounds(in: bounds), viewport: viewport,
            nativeInputs: nativeInputs, focused: focused, hovered: hovered, into: &list)
    }
    public func drawOverlay<L: ControlDrawing>(into list: inout L) {
        checkout.drawOverlay(
            id: Self.prefix, in: contentBounds(in: bounds), viewport: viewport, into: &list)
    }
    public func drawConfetti<L: ControlDrawing>(into list: inout L) {
        checkout.drawConfetti(in: contentBounds(in: bounds), viewport: viewport, into: &list)
    }
}
