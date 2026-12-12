import Foundation
import Testing
import StingRender
import OneShotUICatalogSupport

struct LoadingIndicatorTests {
    @Test func loadingUsesDedicatedSpinnersAndRefreshRemainsAnAction() {
        var list = DisplayList(width: 400, height: 320)
        UIContentState.draw(
            "Loading", detail: "Reading the preview.", kind: .loading, in: Rect(0, 0, 400, 220),
            at: 0.2, into: &list)
        UIControls.button(
            "Refresh", in: Rect(20, 250, 120, 36), icon: .refresh, action: .apply, into: &list)
        #expect(
            list.commands.contains {
                if case .rotatedIcon(_, .spinner, _, _) = $0 { true } else { false }
            })
        #expect(
            !list.commands.contains {
                if case .rotatedIcon(_, .refresh, _, let angle) = $0 { angle != 0 } else { false }
            })
        #expect(list.hits.contains { $0.accessibility.label == "Refresh" })
    }
    @Test func loadingButtonsGetASpinnerEvenWithoutAnExplicitIcon() {
        var list = DisplayList(width: 300, height: 100)
        UIControls.button(
            "Saving…", in: Rect(20, 20, 140, 36), loading: true, action: .apply, into: &list)
        #expect(list.hits.isEmpty)
        #expect(
            list.commands.contains {
                if case .rotatedIcon(_, .spinner, _, _) = $0 { true } else { false }
            })
    }
    @Test func animationStopsForReducedMotionClippingAndCompletedStates() {
        var list = DisplayList(width: 200, height: 100)
        list.commands.append(.clip(Rect(0, 0, 100, 100)))
        UILoadingIndicator.draw(in: Rect(120, 20, 14, 14), into: &list)
        list.commands.append(.unclip)
        #expect(!LoadingIndicatorPainter.apply(to: &list, at: 0.3))
        UILoadingIndicator.draw(in: Rect(20, 20, 14, 14), into: &list)
        #expect(LoadingIndicatorPainter.apply(to: &list, at: 0.3))
        #expect(!LoadingIndicatorPainter.apply(to: &list, at: 0.4, reduceMotion: true))
        #expect(
            list.commands.allSatisfy {
                if case .rotatedIcon(_, .spinner, _, let angle) = $0 { angle == 0 } else { true }
            })
        var done = DisplayList(width: 400, height: 240)
        UIContentState.draw(
            "Ready", detail: "The work finished.", kind: .success, icon: .check,
            in: Rect(0, 0, 400, 240), into: &done)
        #expect(!LoadingIndicatorPainter.apply(to: &done, at: 1))
        #expect(
            done.commands.contains {
                if case .icon(_, .check, let ink) = $0 { ink.role == .success } else { false }
            })
    }
    @Test func clockIsBoundedAndInvalidTimesDoNotTick() {
        #expect(UILoadingIndicator.angle(at: 0) == 0 && UILoadingIndicator.angle(at: 0.9) == 0)
        #expect(UILoadingIndicator.angle(at: 0.225) == Double.pi / 2)
        #expect(
            UILoadingIndicator.angle(at: .infinity) == 0 && UILoadingIndicator.angle(at: .nan) == 0)
        #expect(UILoadingIndicator.angle(at: 0.225, reduceMotion: true) == 0)
    }
    @Test func completedProgressContainsChecksInsteadOfPerpetualSpinners() {
        var state = UILibraryState()
        state.complete = true
        state.runProgress = 1
        let
            list = UILibrary.draw(
                state: state, width: 920, height: UILibrary.contentHeight(width: 920)),
            card = UILibrary.card(5, width: 920)
        #expect(
            !list.commands.contains {
                if case .rotatedIcon(let rect, .spinner, _, _) = $0 {
                    card.contains(rect)
                } else {
                    false
                }
            })
        #expect(
            list.commands.filter {
                if case .icon(let rect, .check, _) = $0 { card.contains(rect) } else { false }
            }.count == 3)
    }
}
