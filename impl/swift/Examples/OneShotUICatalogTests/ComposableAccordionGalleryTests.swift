import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Composable accordion source gallery") struct ComposableAccordionGalleryTests {
    private let prefix = UILibraryComposableAccordionState.id
    private func prepare(
        _ s: inout UILibraryComposableAccordionState, width: Double = 390, at time: Double = 0,
        reduced: Bool = false, available: Bool = true
    ) {
        _ = s.measure(width: width - 40, viewportWidth: width, at: time)
        s.prepare(
            in: Rect(20, 0, width - 40, s.height), viewport: Rect(0, 0, width, 2000), at: time,
            available: available, reducedMotion: reduced)
    }
    @Test func exactAuthoredContentDefaultSelectionDisabledBadgeAndMountPolicy() {
        var s = UILibraryComposableAccordionState()
        prepare(&s)
        #expect(s.model.items.map(\.value) == ["shipping", "returns", "warranty"])
        #expect(s.model.items.map(\.title) == ["Shipping", "Returns", "Warranty"])
        #expect(s.model.open == ["shipping"])
        #expect(
            s.model.items.map(\.content.text) == [
                "Free over €50. Arrives in 2–4 working days across the EU.",
                "30 days, no questions asked.", "Two years on every product.",
            ])
        #expect(s.model.items[1].forceMount)
        #expect(s.model.items[1].content.hasSwitch)
        #expect(!s.model.items[1].content.emailReturnLabel)
        #expect(s.model.items[2].disabled)
        #expect(s.model.items[2].badge == "Soon")
        #expect(s.model.mounted == ["shipping", "returns"])
        let denied = s.activate(prefix + ".trigger.warranty", at: 0)
        #expect(!denied)
    }
    @Test func exactReturnLabelSwitchSurvivesSingleChoiceCloseAndReopen() {
        var s = UILibraryComposableAccordionState()
        prepare(&s, reduced: true)
        let opened = s.activate(prefix + ".trigger.returns", at: 0.1)
        #expect(opened)
        prepare(&s, at: 0.1, reduced: true)
        let checked = s.activate(prefix + ".panel.returns.email", at: 0.1)
        #expect(checked)
        #expect(s.model.items[1].content.emailReturnLabel)
        let closed = s.activate(prefix + ".trigger.returns", at: 0.2)
        #expect(closed)
        prepare(&s, at: 0.3, reduced: true)
        #expect(s.model.open.isEmpty)
        #expect(s.model.items[1].content.emailReturnLabel)
        #expect(s.model.items[1].content.mountCount == 1)
        #expect(s.model.items[1].content.unmountCount == 0)
        let reopened = s.activate(prefix + ".trigger.returns", at: 0.4)
        #expect(reopened)
        prepare(&s, at: 0.4, reduced: true)
        var list = DisplayList(width: 390, height: 2000)
        s.draw(in: Rect(20, 0, 350, s.height), into: &list)
        #expect(
            list.hits.first { $0.value == prefix + ".panel.returns.email" }?.accessibility.checked
                == true)
    }
    @Test func closingSwitchPanelImmediatelyRemovesHitAndInvalidatesNativeFocus() {
        var s = UILibraryComposableAccordionState()
        prepare(&s, reduced: true)
        let opened = s.activate(prefix + ".trigger.returns", at: 0)
        #expect(opened)
        prepare(&s, reduced: true)
        let id = prefix + ".panel.returns.email", request = s.prepareFocus(id: id, at: 0)
        #expect(request)
        #expect(s.model.focusedID == nil)
        s.focus(id, at: 0)
        let closed = s.activate(prefix + ".trigger.returns", at: 0.1)
        #expect(closed)
        let effects = s.takeEffects()
        #expect(effects.contains(.invalidateFocus(id: id)))
        #expect(!effects.contains(.focus(id: id)))
        var list = DisplayList(width: 390, height: 2000)
        s.draw(in: Rect(20, 0, 350, s.height), into: &list)
        #expect(!list.hits.contains { $0.value == id })
    }
    @Test func finiteNarrowPreparedDrawingAndNativeFocusRequestsRemainPure() throws {
        for width in [180.0, 390, 1280] {
            var s = UILibraryComposableAccordionState()
            prepare(&s, width: width, reduced: true)
            let request = s.prepareFocus(id: prefix + ".trigger.shipping", at: 0)
            #expect(request)
            #expect(s.model.focusedID == nil)
            #expect(s.takeEffects().contains(.focus(id: prefix + ".trigger.shipping")))
            var a = DisplayList(width: width, height: 2000), b = a
            let body = Rect(20, 0, width - 40, s.height)
            s.draw(in: body, into: &a)
            s.draw(in: body, into: &b)
            let first = try canonicalTestJSON(a), second = try canonicalTestJSON(b)
            #expect(first == second)
            #expect(UIDrawingLayer.inspect(a.commands) != nil)
            #expect(
                s.navigationCandidates(hits: a.hits).map(\.value) == [
                    prefix + ".trigger.shipping", prefix + ".trigger.returns",
                ])
            #expect(
                a.hits.first { $0.value == prefix + ".trigger.warranty" }?.accessibility.enabled
                    == false)
        }
    }
    @Test func sourceSwitchStateIsIndependentAcrossWrapperCopiesAndUnavailableStopsMotion() {
        var original = UILibraryComposableAccordionState()
        prepare(&original, reduced: true)
        var copy = original
        let open = copy.activate(prefix + ".trigger.returns", at: 0)
        #expect(open)
        prepare(&copy, reduced: true)
        let checked = copy.activate(prefix + ".panel.returns.email", at: 0)
        #expect(checked)
        #expect(!original.model.items[1].content.emailReturnLabel)
        prepare(&copy, at: 1, available: false)
        let request = copy.prepareFocus(id: prefix + ".trigger.returns", at: 1)
        #expect(!request)
        #expect(copy.nextDeadline == nil)
        copy.unmount(at: 2)
        #expect(copy.model.items[1].content.unmountCount == 1)
        #expect(original.model.items[1].content.unmountCount == 0)
    }
    @Test func normalMotionSchedulesFrameAndReducedMotionSettlesImmediately() {
        var s = UILibraryComposableAccordionState()
        prepare(&s)
        let open = s.activate(prefix + ".trigger.returns", at: 0.1)
        #expect(open)
        prepare(&s, at: 0.2)
        #expect(s.isAnimating)
        #expect(s.nextDeadline != nil)
        prepare(&s, at: 0.21, reduced: true)
        #expect(!s.isAnimating)
        #expect(s.nextDeadline == nil)
        #expect(s.model.layout?.rows.first { $0.value == "returns" }?.progress == 1)
    }
}
