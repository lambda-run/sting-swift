import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct UILibraryPricingTableTests {
    let viewport = Rect(0, 0, 1000, 1600)
    func prepare(
        _ value: inout UILibraryPricingTableState, width: Double = 800, at now: Double = 0,
        available: Bool = true, reduced: Bool = true, coarse: Bool = false
    ) {
        let height = value.measure(width: width, viewportWidth: 1000, coarse: coarse)
        value.prepare(
            in: Rect(20, 100, width, height), viewport: viewport, at: now, available: available,
            reducedMotion: reduced, coarse: coarse)
    }
    @Test func exactPageFixtureUsesSourcePayloadAndLocalToastOnly() {
        var value = UILibraryPricingTableState()
        prepare(&value)
        let plans = value.table.plans
        #expect(
            plans.map(\.name) == ["Starter", "Pro", "Enterprise"]
                && plans.map(\.monthly) == [0, 24, 79])
        #expect(
            plans[0].features == ["3 projects", "Basic analytics", "Community support"]
                && plans[0].missing == ["Custom domains", "SSO"])
        #expect(plans[1].featured && plans[1].missing == ["SSO"] && plans[2].cta == "Contact sales")
        let toggled = value.activate("pages.pricing.yearly", at: 1),
            selected = value.activate("pages.pricing.plan.2", at: 1)
        #expect(toggled && selected)
        let effects = value.takeEffects()
        #expect(
            effects == [
                .choice(.init(plan: plans[2], yearly: true)),
                .toast(title: "Enterprise selected", description: "Billed yearly"),
            ])
        let drained = value.takeEffects()
        #expect(drained.isEmpty)
    }
    @Test func measurementDoesNotAdvanceTimeOrAvailabilityAndCachesMetrics() {
        var value = UILibraryPricingTableState()
        let height = value.measure(width: 452, viewportWidth: 1000),
            revision = value.measurementRevision, layout = value.table.layoutRevision,
            format = value.table.formatRevision
        for _ in 0..<200 { _ = value.measure(width: 452, viewportWidth: 1000) }
        #expect(
            value.height == height && value.contentHeight == height && value.lastTime == 0
                && !value.available && !value.table.visible)
        #expect(
            value.measurementRevision == revision && value.table.layoutRevision == layout
                && value.table.formatRevision == format)
        let narrow = value.measure(width: 220, viewportWidth: 1000)
        #expect(narrow > height && value.table.layoutRevision == layout + 1)
    }
    @Test func sourceRadioKeysMoveSelectAndReturnFocusEffects() {
        var value = UILibraryPricingTableState()
        prepare(&value)
        let right = value.key("ArrowRight", focused: "pages.pricing.monthly", at: 1)
        #expect(right && value.table.yearly)
        var effects = value.takeEffects()
        #expect(effects == [.focus("pages.pricing.yearly")])
        let wrap = value.key("ArrowDown", focused: "pages.pricing.yearly", at: 2)
        #expect(wrap && !value.table.yearly)
        effects = value.takeEffects()
        #expect(effects == [.focus("pages.pricing.monthly")])
        let end = value.key("End", focused: "pages.pricing.monthly", at: 3)
        #expect(end && value.table.yearly)
        _ = value.takeEffects()
        let enter = value.key("Enter", focused: "pages.pricing.plan.1", at: 4)
        #expect(enter)
        effects = value.takeEffects()
        #expect(effects.contains(.toast(title: "Pro selected", description: "Billed yearly")))
    }
    @Test func unavailableAndInvalidClocksCannotChooseOrStartWork() {
        var value = UILibraryPricingTableState()
        prepare(&value, at: 1, available: false, reduced: false)
        let hidden = value.activate("pages.pricing.plan.1", at: 1),
            bad = value.activate("pages.pricing.yearly", at: .nan)
        value.hover(value: "pages.pricing.plan.1", at: .infinity)
        prepare(&value, at: 0, available: true, reduced: false)
        let effects = value.takeEffects()
        #expect(
            !hidden && !bad && effects.isEmpty && !value.available && value.lastTime == 1
                && !value.isAnimating && value.nextDeadline == nil)
    }
    @Test func visibleHoverAndBillingStopWhenCardLeavesViewport() {
        var value = UILibraryPricingTableState()
        prepare(&value, reduced: false)
        value.hover(value: "pages.pricing.card.1", at: 1)
        _ = value.activate("pages.pricing.yearly", at: 1)
        #expect(value.isAnimating)
        let height = value.height
        value.prepare(
            in: Rect(20, 2000, 800, height), viewport: viewport, at: 1.01, available: true,
            reducedMotion: false)
        #expect(!value.isAnimating && value.nextDeadline == nil && value.table.displayedYearly)
        prepare(&value, at: 2, reduced: false)
        #expect(!value.isAnimating)
    }
    @Test func preparedFixtureDrawUsesBodyHeadingAndFullSourceFeatureComparison() throws {
        var value = UILibraryPricingTableState()
        prepare(&value, width: 684, coarse: true)
        var list = DisplayList(width: 1000, height: 1600)
        value.draw(in: value.body, focused: "pages.pricing.plan.1", into: &list)
        let cta = try #require(list.hits.first { $0.value == "pages.pricing.plan.1" })
        #expect(cta.rect.height == 40 && value.body.contains(cta.rect))
        #expect(list.hits.contains { $0.value == "pages.pricing.monthly" && $0.rect.height == 40 })
        #expect(
            list.hits.contains {
                $0.accessibility.label?.contains("Most popular") == true
                    && $0.accessibility.label?.contains("Not included: SSO") == true
            })
        #expect(
            list.commands.contains {
                if case .text(_, let text, _, _, _) = $0 {
                    return text == "Toggle the period; prices roll"
                }
                return false
            })
    }
}
