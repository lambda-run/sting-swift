import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct UILibraryCheckoutTests {
    func prepare(
        _ state: inout UILibraryCheckoutState, at now: Double, available: Bool = true,
        reducedMotion: Bool = true, width: Double = 900
    ) {
        state.prepare(
            in: Rect(20, 80, width, 600), viewport: Rect(0, 0, 1100, 1000), at: now,
            available: available, reducedMotion: reducedMotion)
    }
    func edit(
        _ state: inout UILibraryCheckoutState, _ field: String, _ text: String, at now: Double
    ) -> UIFormattedEdit {
        state.input(
            field: "pages.checkout." + field, text: text,
            selection: NSRange(location: text.utf16.count, length: 0), at: now)
    }
    func card(
        _ state: inout UILibraryCheckoutState, _ number: String = "4242424242424242", at now: Double
    ) {
        state.activate("pages.checkout.next", at: now)
        state.activate("pages.checkout.next", at: now)
        _ = edit(&state, "card", number, at: now)
        _ = edit(&state, "expiry", "1227", at: now)
        _ = edit(&state, "cvc", "123", at: now)
    }
    @Test func fixtureMatchesPagesSectionAndSummary() {
        var state = UILibraryCheckoutState(currentYear: 2026, currentMonth: 11)
        prepare(&state, at: 0)
        #expect(state.checkout.items.map(\.name) == ["Pro plan", "Extra storage"])
        #expect(
            state.checkout.details
                == UICheckoutDetails(
                    name: "Alex Lee", email: "alex@northwind.example",
                    address: "Bahnhofstrasse 21, 8001 Zürich", country: "Switzerland"))
        #expect(
            state.checkout.countries == ["Switzerland", "United Kingdom", "Germany"]
                && state.checkout.totalText == "€1,297.20")
        var list = DrawingList<ControlAction>(width: 1100, height: 1000)
        state.draw(in: state.bounds, into: &list)
        #expect(
            list.hits.contains { $0.value == "pages.checkout.next" }
                && list.hits.contains { $0.value == "pages.checkout.apply" })
        let gradients = list.commands.filter {
            if case .linearGradient = $0 { return true }
            return false
        }
        #expect(gradients.count == 2)
    }
    @Test func demoPromoWaitsExactlyThreeHundredMillisecondsCapturesCodeAndInvalidatesNothingEarly()
    {
        var state = UILibraryCheckoutState()
        prepare(&state, at: 0)
        _ = edit(&state, "promo", " save10 ", at: 1)
        state.activate("pages.checkout.apply", at: 1)
        #expect(
            state.providerDeadline == 1.3 && state.checkout.checking && state.checkout.promo == nil)
        _ = edit(&state, "promo", "new input", at: 1.1)
        state.activate("pages.checkout.apply", at: 1.1)
        prepare(&state, at: 1.299)
        #expect(state.checkout.checking && state.checkout.promo == nil)
        prepare(&state, at: 1.3)
        #expect(
            !state.checkout.checking && state.checkout.promo?.code == "SAVE10"
                && state.providerDeadline == nil && abs(state.checkout.total - 1167.48) < 0.00001)
    }
    @Test func demoDeclineWaitsExactlyElevenHundredMillisecondsAndRetryCanSucceed() {
        var state = UILibraryCheckoutState()
        prepare(&state, at: 0)
        card(&state, UILibraryCheckoutState.declinedCard, at: 1)
        state.activate("pages.checkout.pay", at: 1)
        #expect(
            state.checkout.paying && state.providerDeadline == 2.1
                && state.checkout.step == .payment)
        prepare(&state, at: 2.099)
        #expect(state.checkout.paying)
        prepare(&state, at: 2.1)
        #expect(
            !state.checkout.paying
                && state.checkout.paymentFailure == "Your card was declined. Try another card.")
        _ = edit(&state, "card", "4242424242424242", at: 3)
        state.activate("pages.checkout.pay", at: 3)
        prepare(&state, at: 4.1)
        let effects = state.takeEffects()
        #expect(
            state.checkout.step == .done
                && effects.contains {
                    if case .completed = $0 { return true }
                    return false
                })
    }
    @Test func causalClockGapSettlesSuccessAndBurstRatherThanStartingAnimationsAtLateNow() {
        var state = UILibraryCheckoutState()
        prepare(&state, at: 0, reducedMotion: false)
        card(&state, at: 1)
        prepare(&state, at: 2, reducedMotion: false)
        state.activate("pages.checkout.pay", at: 2)
        prepare(&state, at: 100, reducedMotion: false)
        #expect(
            state.checkout.step == .done && state.checkout.displayedStep == .done
                && !state.checkout.isAnimating && state.checkout.confettiBegan == nil
                && state.providerDeadline == nil)
        let effects = state.takeEffects()
        #expect(
            effects.filter {
                if case .completed = $0 { return true }
                return false
            }.count == 1)
    }
    @Test func offscreenWorkCompletesWithoutVisualTickingOrReplay() {
        var state = UILibraryCheckoutState()
        prepare(&state, at: 0, reducedMotion: false)
        card(&state, at: 1)
        state.activate("pages.checkout.pay", at: 1)
        prepare(&state, at: 1.1, available: false, reducedMotion: false)
        #expect(!state.isAnimating && state.nextDeadline == nil && state.providerDeadline == 2.1)
        prepare(&state, at: 10, available: false, reducedMotion: false)
        #expect(state.checkout.step == .done && !state.isAnimating && !state.hasPendingWork)
        prepare(&state, at: 11, reducedMotion: false)
        #expect(!state.isAnimating && state.checkout.confettiBegan == nil)
    }
    @Test func firstInvalidEditorEffectsUseHostPrefixAndEditorsRemainPlainNativeText() {
        var state = UILibraryCheckoutState()
        prepare(&state, at: 0)
        state.activate("pages.checkout.next", at: 0)
        _ = edit(&state, "email", "invalid", at: 0)
        state.activate("pages.checkout.next", at: 0)
        let effects = state.takeEffects()
        #expect(effects.contains(.focusReveal("pages.checkout.email")))
        prepare(&state, at: 0)
        #expect(
            state.editors.contains {
                $0.id == "pages.checkout.email" && $0.text == "invalid" && $0.enabled
            })
        _ = edit(&state, "email", "a@b.c", at: 0)
        state.activate("pages.checkout.next", at: 0)
        _ = edit(&state, "cvc", "1234", at: 0)
        prepare(&state, at: 0)
        #expect(
            state.editors.contains {
                $0.id == "pages.checkout.cvc" && $0.text == "1234" && $0.mono && $0.enabled
            })
    }
    @Test func fixtureIgnoresNaNStaleAndUnmountedProviderWork() {
        var state = UILibraryCheckoutState()
        prepare(&state, at: 1)
        _ = edit(&state, "promo", "SAVE10", at: 1)
        state.activate("pages.checkout.apply", at: 1)
        prepare(&state, at: .nan)
        state.activate("pages.checkout.next", at: 0)
        let rejected = edit(&state, "name", "Wrong", at: .infinity)
        #expect(
            !rejected.accepted && state.lastTime == 1 && state.checkout.step == .cart
                && state.checkout.checking)
        state.unmount(at: 1.1)
        state.advance(at: 100, visible: true, reducedMotion: false)
        #expect(
            !state.mounted && !state.checkout.mounted && state.checkout.promo == nil
                && state.providerDeadline == nil && state.lastTime == 1.1)
    }
    @Test func sourceRestartCanBeReplayedWithoutPersistedDiscountOrCardData() {
        var state = UILibraryCheckoutState()
        prepare(&state, at: 0)
        _ = edit(&state, "promo", "SAVE10", at: 0)
        state.activate("pages.checkout.apply", at: 0)
        prepare(&state, at: 0.3)
        card(&state, at: 1)
        state.activate("pages.checkout.pay", at: 1)
        prepare(&state, at: 2.1)
        #expect(state.checkout.step == .done && state.checkout.promo?.code == "SAVE10")
        state.activate("pages.checkout.restart", at: 3)
        #expect(
            state.checkout.step == .cart && state.checkout.promo == nil
                && state.checkout.code.isEmpty && state.checkout.card.isEmpty
                && state.checkout.expiry.isEmpty && state.checkout.cvc.isEmpty
                && state.checkout.totalText == "€1,297.20")
    }
    @Test func countryScrollingIsForwardedWithoutChangingSelectionOrAcceptingStaleTime() {
        var state = UILibraryCheckoutState()
        prepare(&state, at: 1)
        state.activate("pages.checkout.next", at: 1)
        state.activate("pages.checkout.country", at: 1)
        state.scrollCountry(pixels: 1000, at: 2)
        state.scrollCountry(pixels: .nan, at: 3)
        state.scrollCountry(pixels: -1000, at: 1)
        #expect(
            state.lastTime == 2 && state.checkout.countryMenu?.firstVisibleRow == 0
                && state.checkout.details.country == "Switzerland")
        let end = state.key("End", at: 2), enter = state.key("Enter", at: 2)
        #expect(
            end && enter && state.checkout.details.country == "Germany"
                && state.checkout.countryMenu == nil)
    }

}
