import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct PagePortsGalleryTests {
    private func measure(_ state: inout UILibraryState, width: Double) {
        let count = UILibrary.columns(width: width),
            usable = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2)
        let column = max(0, (usable - Double(count - 1) * UILibrary.cardGap) / Double(count) - 40)
        state.pagePorts.measure(
            .init(
                fullWidth: max(0, usable - 40),
                columnWidth: column,
                viewport: Rect(0, UILibrary.contentTop - 8, width, 900 - UILibrary.contentTop + 8)))
    }
    private func prepare(
        _ state: inout UILibraryState, width: Double, card: Int = 136, at now: Double = 0,
        available: Bool = true, reducedMotion: Bool = true
    ) -> Double {
        measure(&state, width: width)
        return UILibrary.withComponentHeights(state: state) {
            let scroll = UILibrary.card(card, width: width).y - UILibrary.contentTop
            state.pagePorts.prepare(
                .init(
                    bodies: UILibrary.pagePortBodies(width: width, scroll: scroll),
                    viewport: Rect(
                        0, UILibrary.contentTop - 8, width, 900 - UILibrary.contentTop + 8),
                    at: now,
                    available: available,
                    reducedMotion: reducedMotion))
            return scroll
        }
    }
    @Test func appendedPagesRetainExistingCatalogOrderAndFullVersusColumnSpans() throws {
        let pages = try #require(UILibrary.navigationGroups.first { $0.id == "pages" })
        #expect(
            pages.items.map(\.target).filter { [22, 135, 136, 137, 138].contains($0) } == [
                22, 135, 136, 137, 138,
            ])
        #expect(
            UILibrary.componentCount >= 139
                && UILibrary.componentTitles.count == UILibrary.componentCount)
        #expect(
            Array(UILibrary.componentTitles[135...138]) == [
                "Pricing table", "Checkout", "Profile", "Onboarding checklist",
            ])
        #expect(
            Set(UILibrary.componentOrder) == Set(0..<UILibrary.componentCount)
                && UILibrary.componentOrder.count == UILibrary.componentCount)
        for width in [390.0, 920, 1280] {
            var state = UILibraryState()
            measure(&state, width: width)
            UILibrary.withComponentHeights(state: state) {
                let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2),
                    count = UILibrary.columns(width: width),
                    column = (full - Double(count - 1) * UILibrary.cardGap) / Double(count)
                for index in 135...137 {
                    let card = UILibrary.card(index, width: width)
                    #expect(card.width == full && card.height == state.pagePorts.heights[index])
                    #expect(
                        (0..<UILibrary.componentCount).filter {
                            UILibrary.card($0, width: width).y == card.y
                        } == [index])
                }
                let checklist = UILibrary.card(138, width: width)
                #expect(
                    checklist.width == column && checklist.height == state.pagePorts.heights[138])
                let bodies = UILibrary.pagePortBodies(width: width)
                for index in 135...138 {
                    let card = UILibrary.card(index, width: width)
                    #expect(
                        bodies[index] == Rect(card.x + 20, card.y, card.width - 40, card.height))
                }
            }
        }
    }
    @Test func completeSourceFixturesProduceTheirRealActionsInImmutableDraws() {
        for (index, prefix) in [
            (135, "pages.pricing.plan.1"), (136, "pages.checkout.next"),
            (137, "pages.profile.follow"), (138, "pages.checklist.task.2"),
        ] {
            var state = UILibraryState()
            let offset = prepare(&state, width: 1280, card: index)
            var presentation = UILibraryPresentation()
            presentation.reduceMotion = true
            let list = UILibrary.withComponentHeights(state: state) {
                UILibrary.draw(
                    state: state, width: 1280, height: 900, scroll: offset,
                    presentation: presentation)
            }
            #expect(list.hits.contains { $0.value == prefix })
            #expect(
                state.pagePorts.checkout.checkout.step == .cart
                    && !state.pagePorts.pricing.table.yearly)
        }
    }
    @Test func copiedAggregateOwnersDoNotShareMutationOrPendingProviderResults() {
        var state = UILibraryState()
        _ = prepare(&state, width: 1280, at: 1)
        var copy = state
        let yearly = copy.pagePorts.pricing.activate("pages.pricing.yearly", at: 1)
        let promo = copy.pagePorts.checkout.input(
            field: "promo", text: "SAVE10", selection: NSRange(location: 6, length: 0), at: 1)
        copy.pagePorts.checkout.activate("pages.checkout.apply", at: 1)
        #expect(
            yearly && promo.accepted && copy.pagePorts.pricing.table.yearly
                && !state.pagePorts.pricing.table.yearly)
        #expect(copy.pagePorts.providerDeadline == 1.3 && state.pagePorts.providerDeadline == nil)
        _ = prepare(&copy, width: 1280, at: 2)
        #expect(
            copy.pagePorts.checkout.checkout.promo?.code == "SAVE10"
                && state.pagePorts.checkout.checkout.promo == nil)
        #expect(
            state.pagePorts.checkout.checkout.code.isEmpty
                && copy.pagePorts.checkout.checkout.code == "SAVE10")
    }
    @Test func providersRemainInTheAggregateWakeScheduleWhenUnavailable() {
        var state = UILibraryState()
        _ = prepare(&state, width: 390, at: 1, reducedMotion: false)
        let edit = state.pagePorts.checkout.input(
            field: "promo", text: "SAVE10", selection: NSRange(location: 6, length: 0), at: 1)
        state.pagePorts.checkout.activate("pages.checkout.apply", at: 1)
        _ = prepare(&state, width: 390, at: 1.1, available: false, reducedMotion: false)
        #expect(
            edit.accepted && state.pagePorts.providerDeadline == 1.3
                && state.pagePorts.nextDeadline == 1.3 && !state.pagePorts.isAnimating)
        state.pagePorts.advanceProvider(at: 100, reducedMotion: false)
        #expect(
            state.pagePorts.checkout.checkout.promo?.code == "SAVE10"
                && state.pagePorts.providerDeadline == nil && !state.pagePorts.isAnimating)
        state.pagePorts.advanceProvider(at: .nan)
        state.pagePorts.advanceProvider(at: 2)
        #expect(state.pagePorts.lastTime == 100)
    }
    @Test func keyboardCandidatesKeepOnePricingRadioAndOneProfileTabAndTypedEffects() throws {
        var state = UILibraryState()
        let offset = prepare(&state, width: 1280, card: 135, at: 1)
        var presentation = UILibraryPresentation()
        presentation.hintTime = 1
        presentation.reduceMotion = true
        let list = UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(
                state: state, width: 1280, height: 900, scroll: offset, presentation: presentation)
        }
        let candidates = state.pagePorts.navigationCandidates(hits: list.hits)
        #expect(
            candidates.filter {
                $0.value == "pages.pricing.monthly" || $0.value == "pages.pricing.yearly"
            }.count == 1)
        let changed = state.pagePorts.key("End", focused: "pages.pricing.monthly", at: 1)
        let choice = state.pagePorts.activate("pages.pricing.plan.1", at: 1),
            effects = state.pagePorts.takeEffects()
        #expect(changed && choice && effects.contains(.focus("pages.pricing.yearly")))
        #expect(
            effects.contains(
                .toast(title: "Pro selected", description: "Billed yearly", tone: .success)))
        _ = prepare(&state, width: 1280, card: 137, at: 2)
        var profileList = DisplayList(width: 1280, height: 900)
        let bodies = UILibrary.withComponentHeights(state: state) {
            UILibrary.pagePortBodies(
                width: 1280, scroll: UILibrary.card(137, width: 1280).y - UILibrary.contentTop)
        }
        state.pagePorts.draw(137, in: try #require(bodies[137]), into: &profileList)
        let tabs = state.pagePorts.navigationCandidates(hits: profileList.hits).filter {
            $0.value.hasPrefix("pages.profile.tab.")
        }
        #expect(tabs.count == 1 && tabs.first?.value == "pages.profile.tab.posts")
        let message = state.pagePorts.activate("pages.profile.message", at: 2),
            messageEffects = state.pagePorts.takeEffects()
        #expect(
            message
                && messageEffects.contains(
                    .toast(
                        title: "Message Alex", description: "Opens a conversation in the inbox",
                        tone: .information))
        )
    }
    @Test func sampledHeightsKeepFollowingRowsAlignedWhenPromoFeedbackChangesNarrowCheckout() {
        var state = UILibraryState()
        _ = prepare(&state, width: 390, at: 0)
        let initial = UILibrary.withComponentHeights(state: state) {
            UILibrary.card(137, width: 390).y
        }
        let input = state.pagePorts.checkout.input(
            field: "promo", text: "bad", selection: NSRange(location: 3, length: 0), at: 0)
        state.pagePorts.checkout.activate("pages.checkout.apply", at: 0)
        _ = prepare(&state, width: 390, at: 1)
        let revised = UILibrary.withComponentHeights(state: state) {
            (UILibrary.card(136, width: 390), UILibrary.card(137, width: 390))
        }
        #expect(
            input.accepted && revised.0.height == state.pagePorts.checkout.contentHeight
                && revised.1.y > initial)
        #expect(revised.1.y >= revised.0.y + revised.0.height + UILibrary.cardGap)
    }
    @Test func absentBodiesStopAllVisualOwnersWithoutCancelingCheckoutProviderWork() {
        var pages = UILibraryPagePortsState()
        let viewport = Rect(0, 0, 1000, 2000)
        pages.measure(
            .init(
                fullWidth: 800,
                columnWidth: 340,
                viewport: viewport))
        let bodies = Dictionary(
            uniqueKeysWithValues: (135...138).map {
                ($0, Rect(20, 20, 800, pages.heights[$0] ?? 1000))
            })
        pages.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 1,
                reducedMotion: false))
        let yearly = pages.activate("pages.pricing.yearly", at: 1),
            follow = pages.activate("pages.profile.follow", at: 1),
            task = pages.activate("pages.checklist.task.2", at: 1)
        let promo = pages.checkout.input(
            field: "promo", text: "SAVE10", selection: NSRange(location: 6, length: 0), at: 1)
        pages.checkout.activate("pages.checkout.apply", at: 1)
        #expect(yearly && follow && task && promo.accepted && pages.isAnimating)
        pages.prepare(
            .init(
                bodies: [:],
                viewport: viewport,
                at: 1.01,
                reducedMotion: false))
        #expect(!pages.isAnimating && pages.providerDeadline == 1.3 && pages.nextDeadline == 1.3)
        pages.prepare(
            .init(
                bodies: [:],
                viewport: viewport,
                at: 2,
                reducedMotion: false))
        #expect(
            pages.checkout.checkout.promo?.code == "SAVE10" && !pages.isAnimating
                && pages.nextDeadline == nil)
    }

    @Test func directChildInputAdvancesTheAggregateStaleClockBeforeAnyOtherOwnerMutation() {
        var pages = UILibraryPagePortsState()
        let viewport = Rect(0, 0, 1000, 2000)
        pages.measure(
            .init(
                fullWidth: 800,
                columnWidth: 340,
                viewport: viewport))
        let bodies = Dictionary(
            uniqueKeysWithValues: (135...138).map {
                ($0, Rect(20, 20, 800, pages.heights[$0] ?? 1000))
            })
        pages.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 1,
                reducedMotion: true))
        let input = pages.checkout.input(
            field: "name", text: "Later input", selection: NSRange(location: 11, length: 0), at: 5)
        let activated = pages.activate("pages.pricing.yearly", at: 4),
            keyed = pages.key("End", focused: "pages.pricing.monthly", at: 4)
        pages.hover("pages.pricing.plan.1", at: 4)
        pages.prepare(
            .init(
                bodies: [:],
                viewport: viewport,
                at: 4,
                reducedMotion: true))
        #expect(
            input.accepted && pages.lastTime == 5 && !activated && !keyed
                && !pages.pricing.table.yearly && pages.pricing.lastTime == 1
                && pages.checkout.checkout.details.name == "Later input")
    }
    @Test func unavailableCountryPopupCannotOccludeNativeEditors() {
        var state = UILibraryState()
        _ = prepare(&state, width: 1280, at: 1)
        state.pagePorts.checkout.activate("pages.checkout.next", at: 1)
        state.pagePorts.checkout.activate("pages.checkout.country", at: 1)
        _ = prepare(&state, width: 1280, at: 1)
        #expect(!state.pagePorts.overlayPanels.isEmpty)
        _ = prepare(&state, width: 1280, at: 2, available: false)
        #expect(
            state.pagePorts.overlayPanels.isEmpty
                && state.pagePorts.checkout.checkout.countryMenu != nil)
    }

}
