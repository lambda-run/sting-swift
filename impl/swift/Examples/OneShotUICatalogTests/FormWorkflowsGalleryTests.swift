import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Root catalog integration only. Native responders and applications are never
/// created; native IDs below exercise the shared draw-suppression boundary.
@Suite("Form workflows root integration") struct FormWorkflowsGalleryTests {
    @discardableResult private func prepare(
        _ state: inout UILibraryState, index: Int = 162, width: Double = 1280, at time: Double = 0,
        available: Bool = true
    ) -> Double {
        let viewport = Rect(0, UILibrary.contentTop - 8, width, 2400 - UILibrary.contentTop + 8),
            full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
        var scroll = 0.0
        for _ in 0..<3 {
            let old = state.formWorkflows.heights
            state.formWorkflows.measure(
                .init(
                    fullWidth: full,
                    viewport: viewport,
                    at: time))
            state.dataPorts.measure(
                .init(
                    fullWidth: full,
                    viewport: viewport))
            scroll = UILibrary.withComponentHeights(state: state) {
                let target = UILibrary.navigationScrollTarget(index, width: width, height: 2400)
                state.formWorkflows.prepare(
                    .init(
                        bodies: UILibrary.formWorkflowBodies(width: width, scroll: target),
                        viewport: viewport,
                        at: time,
                        available: available,
                        reducedMotion: true))
                return target
            }
            if old == state.formWorkflows.heights { break }
        }
        return scroll
    }
    private func draw(
        _ state: UILibraryState, width: Double = 1280, scroll: Double, at time: Double = 0,
        nativeInputs: Set<String> = []
    ) -> DisplayList {
        var presentation = UILibraryPresentation()
        presentation.time = time
        presentation.hintTime = time
        presentation.reduceMotion = true
        return UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(
                state: state, width: width, height: 2400, scroll: scroll,
                nativeFormWorkflowInputs: nativeInputs, presentation: presentation)
        }
    }
    private func encoded<T: Encodable>(_ value: T) throws -> Data {
        return try canonicalTestJSON(value)
    }
    private func fillRequired(_ state: inout UILibraryFormSubmissionState, at time: Double = 0) {
        let p = UILibraryFormSubmissionState.prefix
        state.textInput("Alex Lee", id: p + "name", at: time)
        state.textInput("Design", id: p + "team.input", at: time)
        _ = state.key("Enter", id: p + "team.input", at: time)
        state.textInput("London", id: p + "office.input", at: time)
        _ = state.key("Enter", id: p + "office.input", at: time)
        _ = state.activate(p + "start", at: time)
        _ = state.activate(p + "start.calendar.day.2026-11-08", at: time)
        _ = state.activate(p + "terms", at: time)
    }
    @Test func catalogHasExactSourceMenusAndThreeDistinctFullWidthCards() throws {
        #expect(
            Array(UILibrary.componentTitles[162...164]) == [
                "Form submission", "Form with unsaved changes", "Data grid",
            ])
        let forms = try #require(UILibrary.navigationGroups.first { $0.id == "forms" }),
            data = try #require(UILibrary.navigationGroups.first { $0.id == "data" })
        #expect(forms.items.map(\.target) == [7, 168, 108, 169, 151, 120, 162, 118, 119, 163])
        #expect(
            data.items.map(\.target) == [59, 12, 38, 161, 50, 60, 164, 148, 149, 155, 66, 171, 53])
        for width in [390.0, 639, 640, 767, 768, 1280] {
            var state = UILibraryState()
            _ = prepare(&state, width: width)
            UILibrary.withComponentHeights(state: state) {
                for index in 162...164 {
                    let card = UILibrary.card(index, width: width),
                        expected =
                            index == 164
                            ? state.dataPorts.heights[index] : state.formWorkflows.heights[index]
                    #expect(
                        abs(card.width - (UILibrary.contentWidth(width) - UILibrary.inset * 2))
                            < 1e-8)
                    #expect(abs(card.height - (expected ?? -1)) < 1e-8 && card.height > 0)
                    #expect(
                        (0..<178).filter { abs(UILibrary.card($0, width: width).y - card.y) < 1e-8 }
                            == [index])
                }
                let ordered = UILibrary.componentOrder.map { UILibrary.card($0, width: width) }
                for pair in zip(ordered, ordered.dropFirst()) where pair.0.y != pair.1.y {
                    #expect(pair.1.y >= pair.0.y + pair.0.height + UILibrary.cardGap - 0.00001)
                }
            }
        }
    }
    @Test func compositionStorageCopiesBothOwnersAndRetainsBoundedRootSize() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 163)
        let untouched = state,
            field = try #require(state.formWorkflows.profile.fields.first { $0.field == .name })
        state.formWorkflows.submission.textInput(
            "Submission independent", id: "forms.submit.name", at: 1)
        let changed = state.formWorkflows.profile.updateField(
            id: field.id, text: "Profile independent", at: 1, generation: field.generation)
        #expect(
            changed && state.formWorkflows.submission.name == "Submission independent"
                && state.formWorkflows.profile.model.values.name == "Profile independent")
        #expect(
            untouched.formWorkflows.submission.name.isEmpty
                && untouched.formWorkflows.profile.model.values.name == "Alex Lee")
        #expect(
            !untouched.formWorkflows.profile.model.dirty && state.formWorkflows.profile.model.dirty)
        #expect(state.dataPorts.gridBasic.view == nil && untouched.dataPorts.gridBasic.view == nil)
        #expect(MemoryLayout<UILibraryState>.size <= 28 * 1024)
        var copy = untouched
        let effects = copy.formWorkflows.takeEffects()
        #expect(effects.isEmpty)
    }
    @Test func rootSubmissionFailureRoutesTypedFocusBeforeActualAcknowledgment() throws {
        var state = UILibraryState()
        _ = prepare(&state)
        let accepted = state.formWorkflows.activate("forms.submit.submit", at: 1),
            effects = state.formWorkflows.takeEffects()
        #expect(
            accepted && state.formWorkflows.submission.entries == nil
                && state.formWorkflows.submission.focusedID == nil)
        #expect(
            state.formWorkflows.submission.form.nativeErrors.keys.sorted() == [
                "name", "office", "start", "team", "terms",
            ])
        #expect(
            effects.contains {
                if case .submission(.focus("forms.submit.name")) = $0 { return true }
                return false
            })
        #expect(
            effects.contains {
                if case .submission(.reveal) = $0 { return true }
                return false
            })
        state.formWorkflows.submission.focus("forms.submit.name", at: 1.1)
        #expect(state.formWorkflows.submission.focusedID == "forms.submit.name")
        #expect(!state.formWorkflows.profile.model.dirty)
        _ = prepare(&state, at: 1.1)
        let body = try #require(state.formWorkflows.bodies[162]),
            g = try #require(state.formWorkflows.submission.geometry(in: body))
        #expect(
            abs(body.height - state.formWorkflows.submission.height) < 0.00001
                && g.height <= body.height + 0.00001)
    }
    @Test func rootSubmissionUsesSourceDOMSerializationAndResetLeavesProfileDraftIntact() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 163)
        let changed = state.formWorkflows.profile.updateField(
            id: "forms.profile.name", text: "Keep profile draft", at: 1)
        #expect(changed)
        fillRequired(&state.formWorkflows.submission, at: 1)
        let accepted = state.formWorkflows.activate("forms.submit.submit", at: 1),
            effects = state.formWorkflows.takeEffects()
        let expected: [UIForm.Entry] = [
            .init("name", "Alex Lee"), .init("team", "design"), .init("office", "london"),
            .init("start", "2026-11-08"), .init("kickoff", ""),
            .init("kickoff_tz", "Europe/Zurich"), .init("skills", "react"), .init("phone", ""),
            .init("hours", "24"), .init("hours", "40"), .init("contract", "Full time"),
            .init("rating", ""), .init("terms", "accepted"),
        ]
        #expect(accepted && state.formWorkflows.submission.entries == expected)
        #expect(
            effects.contains {
                if case .submission(.submitted(let entries)) = $0 { return entries == expected }
                return false
            })
        let reset = state.formWorkflows.activate("forms.submit.reset", at: 2)
        #expect(
            reset && state.formWorkflows.submission.entries == nil
                && state.formWorkflows.submission.name.isEmpty)
        #expect(
            state.formWorkflows.profile.model.values.name == "Keep profile draft"
                && state.formWorkflows.profile.model.dirty)
    }
    @Test func actualRootDrawingSuppressesOnlyAcknowledgedNativeFieldIDs() throws {
        for index in [162, 163] {
            var state = UILibraryState()
            let scroll = prepare(&state, index: index, width: 390),
                needle = "RootNativeField_\(index)_unique",
                id = index == 162 ? "forms.submit.name" : "forms.profile.name"
            if index == 162 {
                state.formWorkflows.submission.textInput(needle, id: id, at: 1)
            } else {
                _ = state.formWorkflows.profile.updateField(id: id, text: needle, at: 1)
            }
            _ = prepare(&state, index: index, width: 390, at: 1)
            let gpu = draw(state, width: 390, scroll: scroll, at: 1),
                native = draw(state, width: 390, scroll: scroll, at: 1, nativeInputs: [id])
            let gpuJSON = String(decoding: try encoded(gpu.commands), as: UTF8.self),
                nativeJSON = String(decoding: try encoded(native.commands), as: UTF8.self)
            #expect(gpuJSON.contains(needle) && !nativeJSON.contains(needle))
            #expect(native.hits.contains { $0.value == id && $0.accessibilityHidden == true })
            #expect(gpu.hits.contains { $0.value == id && $0.accessibilityHidden != true })
            #expect(UIDrawingLayer.inspect(native.commands) != nil)
        }
    }
    @Test func rootDateSegmentNativeSuppressionUsesPreparedSubmissionDescriptors() throws {
        var state = UILibraryState()
        let scroll = prepare(&state)
        let edited = state.formWorkflows.submission.editKickoff(at: 1) {
            $0.paste("12/11/2027 14:35", at: 1)
        }
        #expect(edited)
        _ = prepare(&state, at: 1)
        let body = try #require(state.formWorkflows.bodies[162]),
            editors = state.formWorkflows.submission.kickoffEditors(in: body),
            ids = Set(editors.map(\.id))
        #expect(
            !ids.isEmpty && editors.allSatisfy { $0.id.hasPrefix("forms.submit.kickoff.field.") })
        let gpu = draw(state, scroll: scroll, at: 1),
            native = draw(state, scroll: scroll, at: 1, nativeInputs: ids)
        #expect(
            ids.allSatisfy { id in
                native.hits.contains { $0.value == id && $0.accessibilityHidden == true }
            })
        #expect(
            ids.allSatisfy { id in
                gpu.hits.contains { $0.value == id && $0.accessibilityHidden != true }
            })
    }
    @Test func rootPopupOverlayAndNavigationKeepSourceSemanticsWithoutChangingAXRows() throws {
        var state = UILibraryState()
        _ = prepare(&state)
        let opened = state.formWorkflows.activate("forms.submit.team.input", at: 1)
        #expect(opened)
        let scroll = prepare(&state, at: 1), list = draw(state, scroll: scroll, at: 1)
        let options = list.hits.filter {
            $0.value.hasPrefix("forms.submit.team.option.") && $0.accessibilityRole == .option
        }
        #expect(!options.isEmpty && !state.formWorkflows.overlayPanels.isEmpty)
        let navigation = state.formWorkflows.navigationCandidates(list.hits)
        #expect(!navigation.contains { $0.value.hasPrefix("forms.submit.team.option.") })
        #expect(
            list.hits.filter {
                $0.value.hasPrefix("forms.submit.contract.") && $0.accessibilityRole == .radio
            }.count == 3)
        #expect(navigation.filter { $0.value.hasPrefix("forms.submit.contract.") }.count == 1)
        #expect(
            navigation.first { $0.value == "forms.submit.contract.0" }?.accessibilityRole == .button
        )
        let picked = state.formWorkflows.key("Enter", focused: "forms.submit.team.input", at: 2)
        #expect(picked && state.formWorkflows.submission.team.selection == ["design"])
    }
    @Test func actualRootCommandsRemainDeterministicAndOwnersStopAtUnmount() throws {
        for width in [390.0, 1280] {
            for index in [162, 163] {
                var state = UILibraryState()
                let scroll = prepare(&state, index: index, width: width)
                let a = draw(state, width: width, scroll: scroll),
                    b = draw(state, width: width, scroll: scroll),
                    metrics = state.formWorkflows.submission.metricRevision
                let dataA = try encoded(a), dataB = try encoded(b)
                if dataA != dataB {
                    // Failure-only fixture diagnostics retain the complete
                    // command and accessibility payload for an exact diff.
                    let base = "/private/tmp/sting-form-workflows-\(Int(width))-\(index)"
                    try dataA.write(to: URL(fileURLWithPath: base + "-a.json"))
                    try dataB.write(to: URL(fileURLWithPath: base + "-b.json"))
                }
                #expect(dataA == dataB)
                #expect(
                    UIDrawingLayer.inspect(a.commands) != nil
                        && state.formWorkflows.submission.metricRevision == metrics)
                let prefix = index == 162 ? "forms.submit." : "forms.profile.",
                    hits = a.hits.filter { $0.value.hasPrefix(prefix) }
                #expect(
                    !hits.isEmpty
                        && hits.allSatisfy {
                            [$0.rect.x, $0.rect.y, $0.rect.width, $0.rect.height].allSatisfy(
                                \.isFinite) && $0.rect.width >= 0 && $0.rect.height >= 0
                        })
                #expect(
                    UILibrary.withComponentHeights(state: state) {
                        UILibrary.navigationSelection(
                            state, width: width, height: 2400, scroll: scroll)?.target
                    } == index)
            }
        }
        var state = UILibraryState()
        _ = prepare(&state, index: 163)
        _ = state.formWorkflows.profile.updateField(
            id: "forms.profile.name", text: "Pending", at: 1)
        _ = state.formWorkflows.activate("forms.profile.bar.save", at: 1)
        #expect(state.formWorkflows.nextDeadline != nil)
        state.formWorkflows.unmount(at: 1.1)
        let blocked = state.formWorkflows.activate("forms.profile.notify", at: 2),
            effects = state.formWorkflows.takeEffects()
        #expect(
            !blocked && effects.isEmpty && state.formWorkflows.nextDeadline == nil
                && !state.formWorkflows.isAnimating)
        #expect(
            state.formWorkflows.profile.fields.isEmpty && state.formWorkflows.submission.disposed)
    }
}
