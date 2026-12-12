import StingRender
import OneShotUI

public extension UILibrary {
    static func pagePortBodies(width: Double, scroll: Double = 0) -> [Int: Rect] {
        Dictionary(
            uniqueKeysWithValues: (135...138).map { index in
                let card = card(index, width: width, scroll: scroll)
                return (index, Rect(card.x + 20, card.y, max(0, card.width - 40), card.height))
            })
    }
}

/// Value-scoped PagesSection owners. The COW box avoids copying every prepared
/// text/layout cache for each frame while preserving independent gallery copies.
public struct UILibraryPagePortsState: GalleryOwner {
    public enum Effect: Sendable, Equatable {
        case pricingChoice(UIPricingChoice)
        case checkoutComplete(UICheckoutOrder)
        case profileFollow(Bool)
        case profileMessage
        case checklistChange([String])
        case checklistComplete
        case toast(title: String, description: String, tone: UIControls.Tone)
        case focus(String)
        case focusReveal(String)
    }
    private final class Storage: @unchecked Sendable {
        var pricing = UILibraryPricingTableState(), checkout: UILibraryCheckoutState,
            profile = UILibraryProfileState(), checklist = UILibraryChecklistState()
        var lastTime = 0.0, preparedBodies: [Int: Rect] = [:]
        init(year: Int, month: Int) {
            checkout = UILibraryCheckoutState(currentYear: year, currentMonth: month)
        }
        init(copying other: Storage) {
            pricing = other.pricing
            checkout = other.checkout
            profile = other.profile
            checklist = other.checklist
            lastTime = other.lastTime
            preparedBodies = other.preparedBodies
        }
    }
    private var storage: Storage
    public init(currentYear: Int = 2026, currentMonth: Int = 11) {
        storage = Storage(year: currentYear, month: currentMonth)
    }
    private mutating func makeUnique() {
        if !isKnownUniquelyReferenced(&storage) { storage = Storage(copying: storage) }
    }
    public var pricing: UILibraryPricingTableState {
        get { storage.pricing }
        _modify {
            makeUnique()
            yield &storage.pricing
        }
    }
    public var checkout: UILibraryCheckoutState {
        get { storage.checkout }
        _modify {
            makeUnique()
            yield &storage.checkout
        }
    }
    public var profile: UILibraryProfileState {
        get { storage.profile }
        _modify {
            makeUnique()
            yield &storage.profile
        }
    }
    public var checklist: UILibraryChecklistState {
        get { storage.checklist }
        _modify {
            makeUnique()
            yield &storage.checklist
        }
    }
    public var lastTime: Double {
        max(
            storage.lastTime,
            max(pricing.lastTime, max(checkout.lastTime, max(profile.lastTime, checklist.lastTime)))
        )
    }
    public var heights: [Int: Double] {
        [
            135: pricing.contentHeight, 136: checkout.contentHeight, 137: profile.contentHeight,
            138: checklist.contentHeight,
        ]
    }
    public var isAnimating: Bool {
        pricing.isAnimating || checkout.isAnimating || profile.isAnimating || checklist.isAnimating
    }
    /// Provider work remains scheduled even when no visual owner is available.
    public var providerDeadline: Double? { checkout.providerDeadline }
    public var nextDeadline: Double? {
        [
            pricing.nextDeadline, checkout.nextDeadline, checkout.providerDeadline,
            profile.nextDeadline, checklist.nextDeadline,
        ].compactMap { $0 }.min()
    }
    public var editors: [UICheckout.Editor] { checkout.editors }
    public var overlayPanels: [Rect] {
        guard checkout.visible else { return [] }
        return checkout.checkout.countryPopup(
            in: checkout.contentBounds(in: checkout.bounds), viewport: checkout.viewport
        ).map { [$0] } ?? []
    }
    public mutating func measure(_ context: GalleryMeasureContext) {
        let columnWidth = context.columnWidth, fullWidth = context.fullWidth,
            viewport = context.viewport, coarse = context.coarse
        guard columnWidth.isFinite, fullWidth.isFinite, viewport.width.isFinite, columnWidth >= 0,
            fullWidth >= 0
        else { return }
        _ = pricing.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = checkout.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = profile.measure(width: fullWidth, viewportWidth: viewport.width, coarse: coarse)
        _ = checklist.measure(width: columnWidth, viewportWidth: viewport.width, coarse: coarse)
    }
    public mutating func prepare(_ context: GalleryPlacementContext) {
        let bodies = context.bodies, viewport = context.viewport, now = context.time,
            available = context.available, reducedMotion = context.reducedMotion,
            coarse = context.coarse
        guard now.isFinite, now >= lastTime,
            [viewport.x, viewport.y, viewport.width, viewport.height].allSatisfy(\.isFinite),
            viewport.width >= 0, viewport.height >= 0,
            bodies.values.allSatisfy({
                [$0.x, $0.y, $0.width, $0.height].allSatisfy(\.isFinite) && $0.width >= 0
                    && $0.height >= 0
            })
        else { return }
        makeUnique()
        storage.lastTime = now
        if let body = bodies[135] ?? storage.preparedBodies[135] {
            pricing.prepare(
                in: body, viewport: viewport, at: now, available: available && bodies[135] != nil,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[136] {
            checkout.prepare(
                in: body, viewport: viewport, at: now, available: available,
                reducedMotion: reducedMotion, coarse: coarse)
        } else {
            checkout.advance(at: now, visible: false, reducedMotion: reducedMotion)
        }
        if let body = bodies[137] ?? storage.preparedBodies[137] {
            profile.prepare(
                in: body, viewport: viewport, at: now, available: available && bodies[137] != nil,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        if let body = bodies[138] ?? storage.preparedBodies[138] {
            checklist.prepare(
                in: body, viewport: viewport, at: now, available: available && bodies[138] != nil,
                reducedMotion: reducedMotion, coarse: coarse)
        }
        storage.preparedBodies.merge(bodies) { _, new in new }
    }
    public mutating func advanceProvider(at now: Double, reducedMotion: Bool = false) {
        guard now.isFinite, now >= lastTime else { return }
        makeUnique()
        storage.lastTime = now
        checkout.advance(at: now, visible: false, reducedMotion: reducedMotion)
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard now.isFinite, now >= lastTime else { return false }
        if value.hasPrefix("pages.pricing.") {
            let handled = pricing.activate(value, at: now)
            if handled { storage.lastTime = now }
            return handled
        }
        if value.hasPrefix("pages.checkout.") {
            checkout.activate(value, at: now)
            storage.lastTime = now
            return true
        }
        if value.hasPrefix("pages.profile.") {
            let handled = profile.activate(value, at: now)
            if handled { storage.lastTime = now }
            return handled
        }
        if value.hasPrefix("pages.checklist.") {
            let handled = checklist.activate(value, at: now)
            if handled { storage.lastTime = now }
            return handled
        }
        return false
    }
    @discardableResult public mutating func key(_ key: String, focused: String?, at now: Double)
        -> Bool
    {
        guard now.isFinite, now >= lastTime, let focused else { return false }
        let handled: Bool
        if focused.hasPrefix("pages.pricing.") {
            handled = pricing.key(key, focused: focused, at: now)
        } else if focused.hasPrefix("pages.checkout.") {
            handled = checkout.key(key, focused: focused, at: now)
        } else if focused.hasPrefix("pages.profile.") {
            handled = profile.key(key, focused: focused, at: now)
        } else if focused.hasPrefix("pages.checklist.") {
            handled = checklist.key(key, focused: focused, at: now)
        } else {
            return false
        }
        if handled { storage.lastTime = now }
        return handled
    }
    public mutating func hover(_ value: String?, at now: Double) {
        guard now.isFinite, now >= lastTime else { return }
        pricing.hover(value: value, at: now)
        storage.lastTime = now
    }
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        profile.navigationCandidates(hits: pricing.navigationCandidates(hits: hits))
    }
    public mutating func takeEffects() -> [Effect] {
        var result: [Effect] = []
        for effect in pricing.takeEffects() {
            switch effect {
            case .choice(let choice): result.append(.pricingChoice(choice))
            case .toast(let title, let description):
                result.append(.toast(title: title, description: description, tone: .success))
            case .focus(let value): result.append(.focus(value))
            }
        }
        for effect in checkout.takeEffects() {
            switch effect {
            case .completed(let order): result.append(.checkoutComplete(order))
            case .focusReveal(let value): result.append(.focusReveal(value))
            case .validatePromo, .pay: break
            }
        }
        for effect in profile.takeEffects() {
            switch effect {
            case .followChange(let value): result.append(.profileFollow(value))
            case .message: result.append(.profileMessage)
            case .toast(let title, let description):
                result.append(.toast(title: title, description: description, tone: .information))
            }
        }
        for effect in checklist.takeEffects() {
            switch effect {
            case .change(let values): result.append(.checklistChange(values))
            case .complete: result.append(.checklistComplete)
            case .toast(let title, let description):
                result.append(.toast(title: title, description: description, tone: .success))
            }
        }
        return result
    }
    public func draw(
        _ index: Int, in body: Rect, nativeInputs: Set<String> = [], focused: String? = nil,
        hovered: String? = nil, into list: inout DisplayList
    ) {
        switch index {
        case 135: pricing.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 136:
            checkout.draw(
                in: body, nativeInputs: nativeInputs, focused: focused, hovered: hovered,
                into: &list)
        case 137: profile.draw(in: body, focused: focused, hovered: hovered, into: &list)
        case 138: checklist.draw(in: body, focused: focused, hovered: hovered, into: &list)
        default: break
        }
    }
    public func drawOverlays(into list: inout DisplayList) {
        guard checkout.visible else { return }
        checkout.drawOverlay(into: &list)
    }
    public func drawConfetti(into list: inout DisplayList) {
        checkout.drawConfetti(into: &list)
        checklist.drawConfetti(into: &list)
    }
}
