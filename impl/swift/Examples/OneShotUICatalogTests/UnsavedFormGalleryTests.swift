import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Unsaved profile native boundary") struct UnsavedFormGalleryTests {
    private let viewport = Rect(0, 144, 390, 1200), body = Rect(20, 170, 310, 700)
    private func prepared() -> UILibraryUnsavedForm {
        var s = UILibraryUnsavedForm()
        s.prepare(in: body, viewport: viewport, at: 0, reducedMotion: true)
        return s
    }
    @Test func authoredDefaultsAndNarrowFormDescriptors() throws {
        let s = prepared()
        #expect(
            UILibraryUnsavedForm.cardIndex == 163 && s.fields.map(\.field) == [.name, .email, .bio])
        #expect(
            s.fields.last?.multiline == true
                && s.model.values.bio == "Design engineer. Calm interfaces, fast feedback.")
        let name = try #require(s.fields.first),
            email = try #require(s.fields.first { $0.field == .email })
        #expect(
            name.frame.y + name.frame.height < email.frame.y && name.contentFrame.width >= 0
                && s.overlayPanels.isEmpty)
        #expect(
            s.focusOrder
                == ["name", "email", "role", "tz", "bio", "notify"].map { "forms.profile." + $0 })
        var wide = UILibraryUnsavedForm()
        wide.prepare(
            in: Rect(20, 170, 650, 700), viewport: Rect(0, 144, 900, 1000), at: 0,
            reducedMotion: true)
        #expect(wide.fields[0].frame.y == wide.fields[1].frame.y && wide.height < s.height)
    }
    @Test func textFocusAcknowledgementCompositionAndResetStaleness() throws {
        var s = prepared()
        let f = try #require(s.fields.first)
        let activateResult1 = s.activate(f.id, at: 0.1)
        let takeEffectsResult2 = s.takeEffects()
        #expect(activateResult1 && s.model.focused == nil && takeEffectsResult2 == [.focus(.name)])
        let acknowledgeFocusResult3 = s.acknowledgeFocus(
            id: f.id, generation: f.generation + 1, at: 0.2)
        #expect(!acknowledgeFocusResult3)
        let acknowledgeFocusResult4 = s.acknowledgeFocus(
            id: f.id, generation: f.generation, at: 0.2)
        #expect(acknowledgeFocusResult4)
        let updateFieldResult5 = s.updateField(
            id: f.id, text: "未確定", at: 0.3, isComposing: true, generation: f.generation)
        #expect(updateFieldResult5)
        let keyResult6 = s.key("Enter", focused: f.id, at: 0.4, isComposing: true)
        #expect(!keyResult6 && s.model.values.name == "未確定")
        let activateResult7 = s.activate("forms.profile.bar.reset", at: 0.5)
        #expect(activateResult7 && !s.model.dirty)
        let updateFieldResult8 = s.updateField(
            id: f.id, text: "stale", at: 0.6, generation: f.generation)
        #expect(!updateFieldResult8)
    }
    @Test func localControllerSnapshotRaceAndExactToast() {
        var s = prepared()
        _ = s.updateField(id: "forms.profile.name", text: "Start", at: 0.1)
        let activateResult9 = s.activate("forms.profile.bar.save", at: 0.2)
        #expect(activateResult9 && s.model.saving)
        let activateResult10 = s.activate("forms.profile.bar.reset", at: 0.3)
        #expect(!activateResult10)
        let updateFieldResult11 = s.updateField(id: "forms.profile.name", text: "Later", at: 0.4)
        #expect(updateFieldResult11)
        s.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
        #expect(
            s.model.draft.saved.name == "Start" && s.model.values.name == "Later" && s.model.dirty)
        let takeEffectsResult12 = s.takeEffects()
        #expect(
            takeEffectsResult12 == [.toast(title: "Profile saved", description: "Changes are live")]
        )
    }
    @Test func invalidSaveAndPopupKeyboardPreserveFieldsAndTruncateBarMessage() throws {
        var s = prepared()
        _ = s.updateField(id: "forms.profile.email", text: "invalid", at: 0.1)
        _ = s.activate("forms.profile.bar.save", at: 0.2)
        #expect(s.model.bad && !s.model.saving && s.nextDeadline == nil)
        let activateResult13 = s.activate("forms.profile.role", at: 0.3)
        #expect(activateResult13 && s.overlayPanels.count == 1)
        let keyResult14 = s.key("ArrowDown", focused: "forms.profile.role", at: 0.4)
        #expect(keyResult14)
        let keyResult15 = s.key("Enter", focused: "forms.profile.role", at: 0.45, isComposing: true)
        #expect(!keyResult15)
        let keyResult16 = s.key("Enter", focused: "forms.profile.role", at: 0.5)
        #expect(keyResult16 && s.model.values.role == "Editor" && s.overlayPanels.isEmpty)
        var list = DisplayList(width: 390, height: 1600)
        s.draw(in: body, nativeInputs: Set(s.fields.map(\.id)), into: &list)
        #expect(
            list.hits.contains { $0.value == "forms.profile.bar.save" }
                && list.hits.contains { $0.value == "forms.profile.bar.reset" })
        #expect(
            !list.commands.contains {
                if case .text(_, "invalid", _, _, _) = $0 { return true }
                return false
            })
        let save = try #require(list.hits.first { $0.value == "forms.profile.bar.save" })
        #expect(save.rect.width == 104)
    }
    @Test func hiddenUnavailableAndPermanentUnmountNeverRecreateNativeFields() {
        var s = prepared()
        _ = s.updateField(id: "forms.profile.name", text: "Dirty", at: 0.1)
        s.prepare(in: body, viewport: Rect(0, 2000, 390, 100), at: 0.2, reducedMotion: false)
        let activateResult17 = s.activate("forms.profile.bar.save", at: 0.3)
        #expect(s.fields.isEmpty && !s.isAnimating && !activateResult17)
        s.prepare(in: body, viewport: viewport, at: 0.4, available: false, reducedMotion: true)
        #expect(s.fields.isEmpty && s.focusOrder.isEmpty)
        s.unmount(at: 0.5)
        s.prepare(in: body, viewport: viewport, at: 1)
        let updateFieldResult18 = s.updateField(id: "forms.profile.name", text: "Late", at: 1)
        #expect(s.fields.isEmpty && !updateFieldResult18 && s.nextDeadline == nil)
    }
    @Test func preparedTextMetricsRemainWarmAcrossDrawAndCoarseHasReadableEditors() {
        var s = prepared()
        let revision = s.metricRevision
        var list = DisplayList(width: 390, height: 1600)
        s.draw(in: body, into: &list)
        s.draw(in: body, into: &list)
        #expect(s.metricRevision == revision)
        s.prepare(in: body, viewport: viewport, at: 0.1, reducedMotion: true, coarse: true)
        #expect(Set(s.fields.map(\.field)) == [.name, .email, .bio])
        #expect(s.fields.allSatisfy { $0.fontSize == 16 && $0.frame.height >= 44 })
        #expect(s.metricRevision > revision)
    }
    @Test func emailShakeLeavesAuthoredLabelAndErrorStationary() throws {
        var s = UILibraryUnsavedForm()
        s.prepare(in: body, viewport: viewport, at: 0, reducedMotion: false)
        _ = s.updateField(id: "forms.profile.email", text: "bad", at: 0.1)
        _ = s.activate("forms.profile.bar.save", at: 0.2)
        s.prepare(in: body, viewport: viewport, at: 0.235, reducedMotion: false)
        let email = try #require(s.fields.first { $0.field == .email })
        var list = DisplayList(width: 390, height: 1600)
        s.draw(in: body, into: &list)
        let labelX = list.commands.compactMap { command -> Double? in
            if case .styledText(let rect, let runs, _, _) = command, runs.first?.text == "Email" {
                return rect.x
            }
            return nil
        }.first
        #expect(abs((labelX ?? -100) - (email.frame.x - s.model.mailShakeX)) < 0.00001)
        #expect(abs(s.model.mailShakeX + 3) < 0.00001)
    }
    @Test func matchingNativeCompositionCanFinishAfterScrollingButResetRevokesEpoch() throws {
        var s = prepared()
        let f = try #require(s.fields.first)
        s.prepare(
            in: body, viewport: Rect(0, 2000, 390, 100), at: 0.1, available: false,
            reducedMotion: true)
        let updateFieldResult19 = s.updateField(
            id: f.id, text: "Final IME", at: 0.2, generation: f.generation)
        #expect(updateFieldResult19 && s.model.values.name == "Final IME")
        let updateFieldResult20 = s.updateField(id: f.id, text: "Unowned", at: 0.3)
        #expect(!updateFieldResult20)
        s.prepare(in: body, viewport: viewport, at: 0.4, reducedMotion: true)
        _ = s.activate("forms.profile.bar.reset", at: 0.5)
        let updateFieldResult21 = s.updateField(
            id: f.id, text: "Stale", at: 0.6, generation: f.generation)
        #expect(!updateFieldResult21)
    }

    @Test(arguments: [false, true])
    func shortProfilePopupsScrollAndRevealKeyboardSelection(coarse: Bool) throws {
        for field: UIProfileDraft.Field in [.role, .tz] {
            var state = prepared()
            let anchor = try #require(state.frames[field])
            let shortViewport = Rect(0, 0, 390, 100)
            let shiftedBody = Rect(body.x, body.y + 30 - anchor.y, body.width, body.height)
            state.prepare(in: shiftedBody, viewport: shortViewport, at: 1, coarse: coarse)
            let id = "forms.profile." + field.rawValue
            let opened = state.activate(id, at: 1)
            #expect(opened)
            let panel = try #require(state.popup)
            #expect(panel.y >= 8 && panel.y + panel.height <= shortViewport.height - 8)
            let count = field == .role ? UIProfileDraft.roles.count : UIProfileDraft.timeZones.count
            func lastRow(_ state: UILibraryUnsavedForm) throws -> Rect {
                var list = DisplayList(width: shortViewport.width, height: shortViewport.height)
                state.drawOverlays(viewport: shortViewport, into: &list)
                #expect(list.hits.allSatisfy { $0.rect.width > 0 && $0.rect.height > 0 })
                return try #require(
                    list.hits.first {
                        $0.value == "forms.profile.option.\(count - 1)"
                    }
                ).rect
            }
            let movedToEnd = state.key("End", focused: id, at: 2)
            #expect(movedToEnd)
            #expect(abs(try lastRow(state).height - (coarse ? 44 : 36.8)) < 0.001)
            let movedHome = state.key("Home", focused: id, at: 3)
            #expect(movedHome)
            let result = state.scrollPopup(by: 10000, x: panel.x + 10, y: panel.y + 10, at: 4)
            #expect(result.handled && result.remainder > 0 && result.remainder < 10000)
            #expect(abs(try lastRow(state).height - (coarse ? 44 : 36.8)) < 0.001)
            let saturated = state.scrollPopup(by: 25, x: panel.x + 10, y: panel.y + 10, at: 5)
            #expect(saturated.remainder == 25)
            let outside = state.scrollPopup(by: 25, x: -1, y: -1, at: 6)
            #expect(!outside.handled && outside.remainder == 25)
            let selectedEnd = state.key("End", focused: id, at: 7)
            let committed = state.key("Enter", focused: id, at: 7)
            #expect(selectedEnd && committed)
            #expect(
                state.model.values[field]
                    == (field == .role
                        ? UIProfileDraft.roles[count - 1] : UIProfileDraft.timeZones[count - 1]))
        }
    }

}
