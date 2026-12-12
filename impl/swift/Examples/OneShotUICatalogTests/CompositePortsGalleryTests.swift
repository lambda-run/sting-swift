import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Composed native gallery owners") struct CompositePortsGalleryTests {
    @discardableResult private func prepare(
        _ state: inout UILibraryState, width: Double = 1280, index: Int = 151, at time: Double = 0,
        available: Bool = true
    ) -> Double {
        let viewport = Rect(0, UILibrary.contentTop - 8, width, 2400 - UILibrary.contentTop + 8)
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(151, width: width).width - 40)
        var scroll = 0.0
        for _ in 0..<3 {
            let old = state.compositePorts.heights
            state.compositePorts.measure(
                .init(
                    fullWidth: full,
                    columnWidth: column,
                    viewport: viewport))
            scroll = UILibrary.withComponentHeights(state: state) {
                let s = UILibrary.navigationScrollTarget(index, width: width, height: 2400)
                state.compositePorts.prepare(
                    .init(
                        bodies: UILibrary.compositePortBodies(width: width, scroll: s),
                        viewport: viewport,
                        at: time,
                        available: available,
                        reducedMotion: true))
                return s
            }
            if old == state.compositePorts.heights { break }
        }
        return scroll
    }
    private func draw(
        _ state: UILibraryState, width: Double = 1280, scroll: Double, at time: Double = 0,
        nativeInputs: Set<String> = []
    ) -> DisplayList {
        var p = UILibraryPresentation()
        p.time = time
        p.hintTime = time
        p.reduceMotion = true
        return UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(
                state: state, width: width, height: 2400, scroll: scroll, nativeField: false,
                nativeCompositeInputs: nativeInputs, presentation: p)
        }
    }
    @Test func sourceSectionsAndPhysicalCardsShareTheSameOrderAndDynamicHeight() throws {
        #expect(
            Array(UILibrary.componentTitles[151...153]) == [
                "Address autocomplete", "Mega menu", "AI canvas",
            ])
        let inputs = try #require(UILibrary.navigationGroups.first { $0.id == "inputs" }),
            forms = try #require(UILibrary.navigationGroups.first { $0.id == "forms" }),
            navigation = try #require(UILibrary.navigationGroups.first { $0.id == "navigation" }),
            ai = try #require(UILibrary.navigationGroups.first { $0.id == "ai" })
        #expect(forms.items.map(\.target) == [7, 168, 108, 169, 151, 120, 162, 118, 119, 163])
        #expect(!inputs.items.contains { $0.target == 120 })
        #expect(
            navigation.items.map(\.target) == [
                91, 14, 115, 116, 117, 18, 49, 47, 48, 165, 166, 152, 46,
            ])
        let canvas = try #require(ai.items.firstIndex { $0.target == 153 }),
            transit = try #require(ai.items.firstIndex { $0.target == 88 })
        #expect(canvas + 1 == transit)
        for width in [390.0, 1280] {
            var state = UILibraryState()
            _ = prepare(&state, width: width)
            UILibrary.withComponentHeights(state: state) {
                for index in 151...153 {
                    let card = UILibrary.card(index, width: width),
                        body = UILibrary.compositePortBodies(width: width)[index]
                    #expect(card.height == state.compositePorts.heights[index] && card.height > 0)
                    #expect(body == Rect(card.x + 20, card.y, max(0, card.width - 40), card.height))
                }
                let address = UILibrary.card(151, width: width),
                    emoji = UILibrary.card(120, width: width)
                #expect(address.width == emoji.width)
                if UILibrary.columns(width: width) == 2 {
                    #expect(address.y == emoji.y && address.x < emoji.x)
                }
                for index in [152, 153] {
                    #expect(
                        UILibrary.card(index, width: width).width == UILibrary.contentWidth(width)
                            - UILibrary.inset * 2)
                }
            }
        }
    }
    @Test func addressSelectionEffectsSurviveCopiedRootAndDrainOnlyOnce() throws {
        var state = UILibraryState()
        _ = prepare(&state)
        _ = state.compositePorts.takeEffects()
        var untouched = state.compositePorts
        let field = try #require(
            state.compositePorts.address.fields.first { $0.id == "forms.address.street" })
        let typed = state.compositePorts.address.updateField(
            id: field.id, text: "Bahn", at: 0.1, generation: field.generation)
        #expect(typed)
        _ = state.compositePorts.takeEffects()
        let picked = state.compositePorts.activate("forms.address.option.0", at: 0.11)
        #expect(picked)
        let effects = state.compositePorts.takeEffects()
        let records = effects.compactMap { effect -> UIAddressAutocomplete.Record? in
            if case .address(.selected(let record)) = effect { return record }
            return nil
        }
        #expect(records.count == 1 && records.first?.street == "Bahnhofstrasse 21")
        #expect(state.compositePorts.address.model.values.street == "Bahnhofstrasse 21")
        let untouchedEffects = untouched.takeEffects(), drained = state.compositePorts.takeEffects()
        #expect(untouched.address.model.values.street.isEmpty && untouchedEffects.isEmpty)
        #expect(drained.isEmpty)
    }
    @Test func unavailabilityClearsAlreadyCollectedFocusIntentAndRejectsStaleInput() throws {
        var state = UILibraryState()
        _ = prepare(&state)
        let focused = state.compositePorts.activate("forms.address.street", at: 0.1)
        #expect(focused)
        _ = prepare(&state, at: 0.2, available: false)
        let effects = state.compositePorts.takeEffects()
        #expect(
            !effects.contains { effect in
                if case .address(.focus) = effect { return true }
                return false
            })
        #expect(state.compositePorts.address.fields.isEmpty)
        let activated = state.compositePorts.activate("forms.address.street", at: 0.3)
        #expect(!activated)
        let before = state.compositePorts.lastTime
        state.compositePorts.prepare(
            .init(
                bodies: [:],
                viewport: Rect(0, 0, 1280, 2400),
                at: 0.1))
        #expect(state.compositePorts.lastTime == before)
    }
    @Test func rootNativeInputSuppressionUsesActualDescriptorWithoutRemovingItsHit() throws {
        var state = UILibraryState()
        var scroll = prepare(&state)
        let field = try #require(
            state.compositePorts.address.fields.first { $0.id == "forms.address.street" })
        let needle = "ActualNativeAddressDraft_917"
        let changed = state.compositePorts.address.updateField(
            id: field.id, text: needle, at: 0.1, generation: field.generation)
        #expect(changed)
        scroll = prepare(&state, at: 0.1)
        let gpu = draw(state, scroll: scroll, at: 0.1),
            native = draw(state, scroll: scroll, at: 0.1, nativeInputs: [field.id])
        #expect(
            String(decoding: try canonicalTestJSON(gpu.commands), as: UTF8.self).contains(needle))
        #expect(
            !String(decoding: try canonicalTestJSON(native.commands), as: UTF8.self).contains(
                needle))
        let actual = try #require(state.compositePorts.address.fields.first { $0.id == field.id }),
            hit = try #require(native.hits.first { $0.value == field.id })
        #expect(hit.rect == actual.frame && actual.frame.contains(actual.contentFrame))
    }
    @Test func unmountDiscardsQueuedCopyAndCancelsTheScriptedProviderDeadline() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 153)
        let copied = state.compositePorts.activate("ai.canvas.copy", at: 0.1)
        #expect(copied)
        let field = try #require(state.compositePorts.canvas.fields.first)
        state.compositePorts.canvas.updateField(
            field.id, text: "Make it dark", generation: field.generation, at: 0.11)
        let committed = state.compositePorts.canvas.commitField(field.id, at: 0.12)
        #expect(committed)
        #expect(state.compositePorts.nextDeadline != nil)
        state.compositePorts.unmount(at: 0.2)
        #expect(state.compositePorts.nextDeadline == nil && !state.compositePorts.isAnimating)
        let drained = state.compositePorts.takeEffects()
        #expect(drained.isEmpty)
        let old = state.compositePorts.canvas.model.versions
        state.compositePorts.prepare(
            .init(
                bodies: [:],
                viewport: Rect(0, 0, 1280, 2400),
                at: 10))
        #expect(state.compositePorts.canvas.model.versions == old)
    }
    @Test func navigationRetainsUnrelatedAndNativeFieldsWhileExcludingAddressOptions() throws {
        var state = UILibraryState()
        let scroll = prepare(&state)
        let field = try #require(
            state.compositePorts.address.fields.first { $0.id == "forms.address.street" })
        let typed = state.compositePorts.address.updateField(
            id: field.id, text: "Bahn", at: 0.1, generation: field.generation)
        #expect(typed)
        let list = draw(state, scroll: scroll, at: 0.1, nativeInputs: [field.id])
        #expect(list.hits.contains { $0.value.hasPrefix("forms.address.option.") })
        let before = HitRegion(Rect(0, 0, 10, 10), .choose, "before"),
            after = HitRegion(Rect(0, 0, 10, 10), .choose, "after")
        let navigation = state.compositePorts.navigationCandidates(
            hits: [before] + list.hits + [after])
        #expect(navigation.first?.value == "before" && navigation.last?.value == "after")
        #expect(navigation.contains { $0.value == field.id && $0.accessibility.hidden == true })
        #expect(!navigation.contains { $0.value.hasPrefix("forms.address.option.") })
    }
}
