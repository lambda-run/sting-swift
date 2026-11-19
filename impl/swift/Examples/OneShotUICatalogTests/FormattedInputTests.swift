import Foundation
import Testing
import StingRender
import OneShotUICatalogSupport

struct FormattedInputTests {
    @Test func countryAndCurrencyBadgesSettleAndRespectReducedMotion() {
        for reduced in [false, true] {
            var motion = ControlMotion(), state = UILibraryState()
            motion.beginFrame(at: 0, reducedMotion: reduced)
            _ = UILibraryPresentation(state: state, at: 0, motion: &motion, reduceMotion: reduced)
            motion.endFrame()
            state.phone.choose(UIPhoneCountry.examples[1])
            state.currency.choose(UICurrency.examples[1])
            motion.beginFrame(at: 0.1, reducedMotion: reduced)
            let changed = UILibraryPresentation(
                state: state, at: 0.1, motion: &motion, reduceMotion: reduced)
            motion.endFrame()
            #expect(reduced ? changed.phonePop == 1 : changed.phonePop < 1)
            #expect(reduced ? changed.currencyPop == 1 : changed.currencyPop < 1)
            motion.beginFrame(at: 3, reducedMotion: reduced)
            let settled = UILibraryPresentation(
                state: state, at: 3, motion: &motion, reduceMotion: reduced)
            motion.endFrame()
            #expect(abs(settled.phonePop - 1) < 0.001 && abs(settled.currencyPop - 1) < 0.001)
        }
    }
    @Test func nativeFormattedControlsAreClippedAndDiscoverableAtEveryGalleryWidth() throws {
        for width in [390.0, 760, 1120] {
            for index in [39, 40] {
                let scroll = UILibrary.card(index, width: width).y - UILibrary.contentTop + 8
                let list = UILibrary.draw(
                    state: UILibraryState(), width: width, height: 560, scroll: scroll)
                #expect(
                    list.hits.contains {
                        $0.action == (index == 39 ? .choosePhoneCountry : .chooseCurrency)
                    })
                #expect(
                    list.hits.allSatisfy {
                        $0.rect.x >= 0 && $0.rect.x + $0.rect.width <= width
                            && $0.rect.y + $0.rect.height <= 560
                    })
                _ = try JSONEncoder().encode(list)
            }
        }
    }
}
