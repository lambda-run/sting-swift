import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Address catalog native boundary") struct AddressGalleryTests {
    private let viewport = Rect(0, 144, 390, 900), body = Rect(20, 170, 294, 400)
    private func prepared() -> UILibraryAddressState {
        var state = UILibraryAddressState()
        state.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        return state
    }
    @Test func actualFormSpecimenAndFourNativeFieldDescriptorsArePreparedWithoutResponderCreation()
    {
        let s = prepared()
        #expect(
            UILibraryAddressState.cardIndex == 151 && UILibraryAddressState.id == "forms.address")
        #expect(
            s.fields.count == 4 && s.fields.map(\.field) == [.street, .city, .postcode, .country])
        #expect(
            s.height > 206
                && s.height == s.fields.last!.frame.y + s.fields.last!.frame.height - body.y + 20)
        #expect(s.model.values == .init() && s.model.focused == nil && s.overlayPanels.isEmpty)
    }
    @Test func clickRequestsRealFocusAndNativeGenerationRejectsStaleText() throws {
        var s = prepared()
        let street = try #require(s.fields.first)
        let activated = s.activate(street.id, at: 0.1), effects = s.takeEffects()
        #expect(activated && s.model.focused == nil && effects == [.focus(.street)])
        let stale = s.updateField(
            id: street.id, text: "bad", at: 0.2, generation: street.generation + 1)
        #expect(!stale && s.model.values.street.isEmpty)
        let accepted = s.acknowledgeFocus(id: street.id, generation: street.generation, at: 0.2)
        #expect(accepted && s.model.focused == .street)
        let edited = s.updateField(
            id: street.id, text: "Ba", at: 0.3, generation: street.generation)
        #expect(edited && s.overlayPanels.count == 1)
        let composing = s.key("Enter", focused: street.id, at: 0.4, isComposing: true)
        #expect(!composing && s.model.values.city.isEmpty)
    }
    @Test func realOptionActivationDeliversSelectionThenSteppedFillAndNativeSuppression() throws {
        var s = prepared()
        let street = try #require(s.fields.first)
        _ = s.updateField(id: street.id, text: "Bahn", at: 0.1, generation: street.generation)
        #expect(s.preservesNativeFocus("forms.address.option.1"))
        let accepted = s.activate("forms.address.option.1", at: 0.2)
        #expect(accepted)
        let effects = s.takeEffects()
        #expect(effects.contains(.selected(UIAddressAutocompleteFixtures.addresses[1])))
        s.prepare(in: body, viewport: viewport, at: 0.39, reducedMotion: true)
        #expect(s.model.values == UIAddressAutocompleteFixtures.addresses[1])
        var list = DisplayList(width: 390, height: 1100)
        s.draw(in: body, nativeInputs: Set(s.fields.map(\.id)), into: &list)
        #expect(
            !list.commands.contains {
                if case .text(_, "Bahnhofplatz 1", _, _, _) = $0 { return true }
                return false
            })
        #expect(list.hits.filter { $0.value.hasPrefix("forms.address.") }.count == 4)
    }
    @Test func popupWheelRemainderAndUnavailableUnmountDoNotStealOuterScrollOrResurrect() throws {
        var s = prepared()
        _ = s.updateField(id: "forms.address.street", text: "Ba", at: 0.1)
        let panel = try #require(s.overlayPanels.first),
            outside = s.scrollResult(by: 73, horizontal: 11, x: 0, y: 0, at: 0.2)
        #expect(
            !outside.handled && outside.remainderVertical == 73 && outside.remainderHorizontal == 11
        )
        let inside = s.scrollResult(
            by: 73, horizontal: 11, x: panel.x + 10, y: panel.y + 10, at: 0.2)
        #expect(
            inside.handled && abs(inside.consumedVertical + inside.remainderVertical - 73) < 0.0001
                && inside.remainderHorizontal == 11)
        s.prepare(in: body, viewport: viewport, at: 0.3, available: false, reducedMotion: true)
        #expect(s.fields.isEmpty && s.overlayPanels.isEmpty && !s.isAnimating)
        s.unmount(at: 0.4)
        let stale = s.updateField(id: "forms.address.street", text: "resurrect", at: 1)
        #expect(!stale && s.fields.isEmpty && s.nextDeadline == nil)
    }
}
