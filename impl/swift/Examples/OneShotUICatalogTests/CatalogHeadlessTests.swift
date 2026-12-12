import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Exercises the real catalog drawing code without NSApplication, a window,
/// GPU, cursor access, OS input injection or native focus changes.
struct CatalogHeadlessTests {
    @Test func invalidEditorSelectionsCannotIndexOutsideTheirBuffers() {
        var state = UILibraryState()
        let original = state.hexBytes
        for selection in [-1, original.count, Int.max] {
            state.hexSelection = selection
            let accepted = state.activate(HitRegion(Rect(0, 0, 1, 1), .apply, "hex.flip"))
            #expect(!accepted && state.hexBytes == original)
        }
        for selection in [-1, Int.max] {
            state.selectedTab = selection
            let width = 900.0, scroll = UILibrary.card(14, width: width).y - UILibrary.contentTop
            var presentation = UILibraryPresentation()
            presentation.reduceMotion = true
            let list = UILibrary.draw(
                state: state, width: width, height: 700, scroll: scroll,
                presentation: presentation)
            let expected = selection < 0 ? "Every view, in one place." : "Tune the workspace."
            #expect(
                list.commands.contains {
                    if case .text(_, let text, _, _, _) = $0 { return text == expected }
                    return false
                })
        }
    }

    @Test func catalogRegistryContainsEachComponentExactlyOnce() {
        #expect(UILibrary.componentCount == 178)
        #expect(UILibrary.componentTitles.count == UILibrary.componentCount)
        #expect(UILibrary.componentOrder.count == UILibrary.componentCount)
        #expect(Set(UILibrary.componentOrder) == Set(0..<UILibrary.componentCount))
    }
    @Test func accessibilityContainersAndDisabledControlsNeverInterceptInput() {
        var list = DisplayList(width: 100, height: 40)
        let action = HitRegion(Rect(0, 0, 100, 40), .choose, "action")
        var container = HitRegion(
            Rect(0, 0, 100, 40), .choose, "toolbar", accessibility: .init(role: .toolbar))
        container.accessibility.only = true
        var disabled = HitRegion(
            Rect(0, 0, 100, 40), .choose, "disabled", accessibility: .init(role: .toggleButton))
        disabled.accessibility.enabled = false
        list.hits = [action, container, disabled]
        #expect(list.hit(x: 20, y: 20)?.value == "action")
        #expect(UIDocumentControls.navigation(list.hits).map(\.value) == ["action"])
        #expect(
            list.hits.count == 3,
            "Metadata must remain available to the native accessibility adapter")
    }
    @Test func consentOwnerCueDecisionReopenAndClippedControlsWorkWithoutAWindow() throws {
        for width in [334.0, 984.0] {
            var state = UILibraryState()
            let card = Rect(0, 0, width, 376), mock = Rect(20, 76, width - 40, 280)
            state.cookieConsent.prepare(
                in: mock, at: 0, visibleFraction: 0.59, ownerAvailable: true, reducedMotion: true)
            #expect(!state.cookieConsent.entered && !state.cookieConsent.consent.open)
            state.cookieConsent.prepare(
                in: mock, at: 1, visibleFraction: 0.6, ownerAvailable: true, reducedMotion: true)
            #expect(state.cookieConsent.entered && state.cookieConsent.consent.open)
            _ = state.cookieConsent.activate("customise", at: 1)
            state.cookieConsent.prepare(
                in: mock, at: 2, visibleFraction: 1, ownerAvailable: true, reducedMotion: true)
            #expect(!state.cookieConsent.consent.focusOrder.contains("category.essential"))
            _ = state.cookieConsent.activate("category.analytics", at: 2)
            state.cookieConsent.consent.reveal("accept", in: mock)
            var list = DisplayList(width: width, height: 376)
            UILibrary.cookieConsentExample(
                in: card, state: state, presentation: .init(), into: &list)
            try validate(list, width: width, height: 376)
            let geometry = state.cookieConsent.consent.geometry(in: mock)!
            #expect(
                geometry.buttons.first { $0.id == "reject" }?.rect.width
                    == geometry.buttons.first { $0.id == "accept" }?.rect.width)
            let choice = state.cookieConsent.activate("customise", at: 3)
            #expect(
                choice?.kind == .custom && choice?.allowed["essential"] == true
                    && choice?.allowed["analytics"] == true)
            state.cookieConsent.prepare(
                in: mock, at: 4, visibleFraction: 1, ownerAvailable: true, reducedMotion: true)
            #expect(state.cookieConsent.decided && !state.cookieConsent.consent.mounted)
            _ = state.cookieConsent.activate("settings", at: 5)
            state.cookieConsent.prepare(
                in: mock, at: 6, visibleFraction: 1, ownerAvailable: true, reducedMotion: true)
            #expect(
                state.cookieConsent.consent.open
                    && state.cookieConsent.consent.allowed["analytics"] == true)
            state.cookieConsent.prepare(
                in: mock, at: 7, visibleFraction: 0, ownerAvailable: false, reducedMotion: false)
            #expect(!state.cookieConsent.isAnimating && state.cookieConsent.nextDeadline == nil)
        }
    }
    @Test func feedbackStatesProduceFiniteClippedCommandsAndNeverInventConnectivity() throws {
        for width in [334.0, 484.0] {
            var state = UILibraryState()
            state.upgradePrompt.prepare(width: width - 40)
            state.upgradePrompt.advance(at: 0, visible: true, reducedMotion: true)
            _ = state.upgradePrompt.activate(.newProject, at: 0)
            _ = state.upgradePrompt.activate(.newProject, at: 0)
            _ = state.upgradePrompt.activate(.newProject, at: 0)
            state.upgradePrompt.prepare(width: width - 40)
            state.upgradePrompt.advance(at: 1, visible: true, reducedMotion: true)
            #expect(
                state.upgradePrompt.used == 10 && !state.upgradePrompt.isPro
                    && state.upgradePrompt.displayedCard == .offer)
            let height = UILibrary.upgradePromptCardHeight(state: state),
                card = Rect(0, 0, width, height)
            var list = DisplayList(width: width, height: height)
            UILibrary.upgradePromptExample(
                in: card, state: state, presentation: .init(), into: &list)
            try validate(list, width: width, height: height)
            let origin = state.upgradePrompt.burstAnchor(in: Rect(20, 76, width - 40, height - 96))
            state.upgradePrompt.advance(at: 2, visible: true, reducedMotion: false)
            _ = state.upgradePrompt.activate(.upgrade, at: 2, confettiOrigin: origin)
            state.upgradePrompt.advance(at: 2.35, visible: true, reducedMotion: false)
            state.upgradePrompt.prepare(width: width - 40)
            #expect(state.upgradePrompt.isPro && state.upgradePrompt.burstOrigin == origin)
            state.upgradePrompt.advance(at: 3, visible: false, reducedMotion: false)
            #expect(!state.upgradePrompt.isAnimating && state.upgradePrompt.nextDeadline == nil)

            state.offlineIndicator.indicator.prepare(width: width - 40)
            _ = state.offlineIndicator.indicator.advance(at: 0, visible: true, reducedMotion: true)
            let intent = state.offlineIndicator.indicator.retry(at: 1)
            _ = state.offlineIndicator.indicator.advance(
                at: 2.5, visible: true, reducedMotion: true)
            #expect(
                intent == .manual && !state.offlineIndicator.indicator.online
                    && state.offlineIndicator.indicator.mode == .offline)
            var offline = DisplayList(width: width, height: 340)
            UILibrary.offlineIndicatorExample(
                in: Rect(0, 0, width, 340), indicator: state.offlineIndicator.indicator,
                into: &offline)
            try validate(offline, width: width, height: 340)
            _ = state.offlineIndicator.indicator.synchronize(
                online: true, at: 3, reducedMotion: true)
            _ = state.offlineIndicator.indicator.advance(
                at: 3.1, visible: true, reducedMotion: true)
            #expect(state.offlineIndicator.indicator.mode == .back)
            _ = state.offlineIndicator.indicator.advance(
                at: 4, visible: false, reducedMotion: false)
            #expect(
                !state.offlineIndicator.indicator.isAnimating
                    && state.offlineIndicator.indicator.nextDeadline == nil)
        }
    }
    private func validate(_ list: DisplayList, width: Double, height: Double) throws {
        // Codable rejects NaN/infinity throughout nested vertices, text metrics,
        // radii and colors, including commands currently outside a clip.
        _ = try JSONEncoder().encode(list.commands)
        var depth = 0
        for command in list.commands {
            switch command {
            case .clip, .clipRounded: depth += 1
            case .unclip:
                depth -= 1
                #expect(depth >= 0)
            default: break
            }
        }
        #expect(depth == 0)
        for hit in list.hits {
            let r = hit.rect
            #expect([r.x, r.y, r.width, r.height].allSatisfy { $0.isFinite })
            #expect(r.width >= 0 && r.height >= 0)
            #expect(
                r.x >= (-0.01) && r.y >= (-0.01) && r.x + r.width <= width + 0.01
                    && r.y + r.height <= height + 0.01)
        }
    }
    @Test func everyCatalogCardDrawsValidCommandsAtSupportedWidthsWithoutADesktop() throws {
        let height = 900.0
        for width in [390.0, 920.0, 1280.0] {
            var state = UILibraryState(), p = UILibraryPresentation()
            let bodyWidth = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
            state.tagsOverTime.prepare(width: bodyWidth, at: 2, visible: false, reducedMotion: true)
            p.time = 2
            p.hintTime = 2
            p.reduceMotion = true
            try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: 2)) {
                for index in 0..<UILibrary.componentCount {
                    let scroll = UILibrary.navigationScrollTarget(
                        index, width: width, height: height)
                    var specimens: [Int: Range<Int>] = [:]
                    let list = UILibrary.draw(
                        state: state, width: width, height: height, scroll: scroll,
                        nativeField: false, presentation: p,
                        specimenCommands: { specimens[$0] = $1 })
                    let content = try #require(
                        specimens[index], "Card \(index) was not drawn at width \(width)")
                    #expect(
                        !content.isEmpty,
                        "Card \(index) emitted no specimen content at width \(width)")
                    try validate(list, width: width, height: height)
                }
            }
        }
    }
    @Test func everyTagsViewRendersDeterministicallyWithNoWindowOrInput() throws {
        for width in [390.0, 1280.0] {
            for view in UITagsOverTime.View.allCases {
                var state = UILibraryState(), p = UILibraryPresentation()
                let bodyWidth = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
                state.tagsOverTime.setView(view, at: 0)
                state.tagsOverTime.setBusy(true, at: 0)
                state.tagsOverTime.prepare(
                    width: bodyWidth, at: 2, visible: true, reducedMotion: true)
                p.time = 2
                p.hintTime = 2
                p.reduceMotion = true
                try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: 2)) {
                    let height =
                        UILibrary.contentTop + UILibrary.card(109, width: width).height + 24
                    let scroll = UILibrary.navigationScrollTarget(109, width: width, height: height)
                    let first = UILibrary.draw(
                        state: state, width: width, height: height, scroll: scroll,
                        nativeField: false, presentation: p)
                    let second = UILibrary.draw(
                        state: state, width: width, height: height, scroll: scroll,
                        nativeField: false, presentation: p)
                    try validate(first, width: width, height: height)
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = .sortedKeys
                    let a = try encoder.encode(first.commands),
                        b = try encoder.encode(second.commands)
                    #expect(
                        a == b,
                        "Drawing the same prepared state must not regenerate random data or advance time"
                    )
                    #expect(
                        !state.tagsOverTime.isAnimating && state.tagsOverTime.nextDeadline == nil)
                }
            }
        }
    }
}
