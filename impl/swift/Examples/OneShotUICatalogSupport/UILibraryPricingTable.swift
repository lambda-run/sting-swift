import StingRender
import Foundation
@testable import OneShotUI

/// The exact PagesSection fixture. Choice and toast are local typed effects;
/// this state never starts a purchase or contacts a sales service.
public struct UILibraryPricingTableState: Sendable {
    public static let id = "pages.pricing"
    public static let fixturePlans: [UIPricingPlan] = [
        .init(
            name: "Starter", blurb: "For individuals getting started", monthly: 0,
            features: ["3 projects", "Basic analytics", "Community support"],
            missing: ["Custom domains", "SSO"]),
        .init(
            name: "Pro", blurb: "For growing teams that ship weekly", monthly: 24,
            features: [
                "Unlimited projects", "Advanced analytics", "Priority support", "Custom domains",
            ], missing: ["SSO"], featured: true),
        .init(
            name: "Enterprise", blurb: "Security, scale and support", monthly: 79,
            features: [
                "Everything in Pro", "SSO and SCIM", "Audit logs", "Dedicated manager",
                "SLA 99.99%",
            ], cta: "Contact sales"),
    ]
    public enum Effect: Sendable, Equatable {
        case choice(UIPricingChoice)
        case toast(title: String, description: String)
        case focus(String)
    }
    public private(set) var table = UIPricingTable(plans: fixturePlans)
    public private(set) var lastTime = 0.0, available = false, reducedMotion = false,
        contentHeight = 0.0, measurementRevision = 0
    public private(set) var body = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0)
    private var measuredWidth = -1.0, measuredCoarse = false, measuredViewportWidth = -1.0
    private var effects: [Effect] = []
    public init() {}
    public var height: Double { contentHeight }
    public var isAnimating: Bool { table.isAnimating }
    public var nextDeadline: Double? { table.nextDeadline }
    public var focusOrder: [String] {
        [Self.id + (table.yearly ? ".yearly" : ".monthly")]
            + table.plans.indices.map { Self.id + ".plan.\($0)" }
    }
    /// Keyboard-only filter; pointer and accessibility retain both source radios.
    public func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hits.filter { hit in
            guard hit.value.hasPrefix(Self.id + ".") else { return true }
            if hit.value == Self.id + ".monthly" || hit.value == Self.id + ".yearly" {
                return hit.accessibility.checked == true
            }
            return true
        }
    }
    /// BODY is card.x+20/card.y/card.width−40. Measurement is independent of
    /// time and availability and keeps the full source auto-fit row height.
    @discardableResult public mutating func measure(
        width: Double, viewportWidth: Double, coarse: Bool = false
    ) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0 else {
            return contentHeight
        }
        let revision = table.layoutRevision
        table.prepare(width: width, coarse: coarse)
        if measuredWidth != width || measuredCoarse != coarse
            || measuredViewportWidth != viewportWidth || table.layoutRevision != revision
        {
            measuredWidth = width
            measuredCoarse = coarse
            measuredViewportWidth = viewportWidth
            measurementRevision += 1
        }
        contentHeight = 76 + table.contentHeight + 20
        return contentHeight
    }
    private func accepts(_ now: Double) -> Bool {
        now.isFinite && now >= lastTime && now >= table.lastTime
    }
    public mutating func prepare(
        in body: Rect, viewport: Rect, at now: Double, available: Bool, reducedMotion: Bool,
        coarse: Bool = false
    ) {
        guard accepts(now),
            [
                body.x, body.y, body.width, body.height, viewport.x, viewport.y, viewport.width,
                viewport.height,
            ].allSatisfy(\.isFinite)
        else { return }
        self.body = body
        self.viewport = viewport
        self.available = available
        self.reducedMotion = reducedMotion
        lastTime = now
        let clipped = body.clipped(to: viewport),
            visible = available && clipped.width > 0 && clipped.height > 0
        table.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        measure(width: body.width, viewportWidth: viewport.width, coarse: coarse)
    }
    private func suffix(_ value: String) -> String {
        value.hasPrefix(Self.id + ".") ? String(value.dropFirst(Self.id.count + 1)) : value
    }
    @discardableResult public mutating func activate(_ value: String, at now: Double) -> Bool {
        guard accepts(now), available else { return false }
        let value = suffix(value)
        if value == "monthly" || value == "yearly" {
            lastTime = now
            let changed = table.setYearly(value == "yearly", at: now)
            contentHeight = 76 + table.contentHeight + 20
            return changed
        }
        guard value.hasPrefix("plan."), let index = Int(value.dropFirst(5)),
            let choice = table.activatePlan(at: index, at: now)
        else { return false }
        lastTime = now
        effects.append(.choice(choice))
        effects.append(
            .toast(
                title: choice.plan.name + " selected",
                description: choice.yearly ? "Billed yearly" : "Billed monthly"))
        return true
    }
    @discardableResult public mutating func key(_ key: String, focused: String?, at now: Double)
        -> Bool
    {
        guard accepts(now), available, let focused else { return false }
        let focusedID = suffix(focused)
        if focusedID.hasPrefix("plan.") {
            guard ["Return", "Enter", " ", "Space", "Spacebar"].contains(key) else { return false }
            return activate(focusedID, at: now)
        }
        guard ["monthly", "yearly", "period"].contains(focusedID) else { return false }
        let target: String
        switch key {
        case "ArrowLeft", "Left", "ArrowUp", "Up", "ArrowRight", "Right", "ArrowDown", "Down":
            target =
                (focusedID == "yearly" || (focusedID == "period" && table.yearly))
                ? "monthly" : "yearly"
        case "Home": target = "monthly"
        case "End": target = "yearly"
        case "Return", "Enter", " ", "Space", "Spacebar":
            target = focusedID == "period" ? (table.yearly ? "yearly" : "monthly") : focusedID
        default: return false
        }
        _ = activate(target, at: now)
        effects.append(.focus(Self.id + "." + target))
        return true
    }
    public mutating func hover(value: String?, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        let token = value.map(suffix),
            index = token.flatMap { value -> Int? in
                if value.hasPrefix("plan.") || value.hasPrefix("card.") {
                    return Int(value.dropFirst(5))
                }
                return nil
            }
        table.hover(plan: available ? index : nil, at: now)
    }
    public mutating func takeEffects() -> [Effect] {
        defer { effects = [] }
        return effects
    }
    public func draw(
        in body: Rect, focused: String? = nil, hovered: String? = nil, into list: inout DisplayList
    ) {
        guard body.width == measuredWidth, body.width > 0, body.height > 0 else { return }
        list.commands.append(
            .styledText(
                Rect(body.x, body.y + 18, body.width, 23),
                [StyledTextRun("Pricing table", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Toggle the period; prices roll", body.x, body.y + 44, body.width, size: 11, ink: .muted
        )
        table.draw(
            id: Self.id,
            in: Rect(
                body.x, body.y + 76, body.width, max(0, min(table.contentHeight, body.height - 96))),
            focused: focused, hovered: hovered, into: &list)
    }
}
