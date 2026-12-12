import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// CPU-only model and display-list checks; no application/window/input APIs.
struct FormSubmissionGalleryTests {
    let p = "forms.submit."
    func prepared(width: Double = 1000, viewportWidth: Double = 1100, coarse: Bool = false)
        -> UILibraryFormSubmissionState
    {
        var s = UILibraryFormSubmissionState()
        let height = s.measure(width: width, viewportWidth: viewportWidth, at: 0, coarse: coarse)
        s.prepare(
            in: Rect(20, 0, width, height), viewport: Rect(0, 0, viewportWidth, 1600), at: 0,
            available: true, reducedMotion: true, coarse: coarse)
        _ = s.takeEffects()
        return s
    }
    func fillRequired(_ s: inout UILibraryFormSubmissionState, at now: Double = 0) {
        s.textInput("Alex Lee", id: p + "name", at: now)
        s.textInput("Design", id: p + "team.input", at: now)
        _ = s.key("Enter", id: p + "team.input", at: now)
        s.textInput("London", id: p + "office.input", at: now)
        _ = s.key("Enter", id: p + "office.input", at: now)
        _ = s.activate(p + "start", at: now)
        _ = s.activate(p + "start.calendar.day.2026-11-08", at: now)
        _ = s.activate(p + "terms", at: now)
    }
    @Test func sourceDefaultsAndTwelveFieldsAreExact() {
        let s = prepared()
        #expect(
            UILibraryFormSubmissionState.fieldNames == [
                "name", "team", "office", "start", "kickoff", "skills", "phone", "hours",
                "contract", "tags", "rating", "terms",
            ])
        #expect(
            s.form.entries == [
                .init("name", ""), .init("team", ""), .init("office", ""), .init("start", ""),
                .init("kickoff", ""), .init("kickoff_tz", "Europe/Zurich"),
                .init("skills", "react"), .init("phone", ""), .init("hours", "24"),
                .init("hours", "40"), .init("contract", "Full time"), .init("rating", ""),
            ])
        #expect(s.entries == nil && s.start.value == nil && s.kickoff.value == nil && !s.terms)
        #expect(
            UILibraryFormSubmissionState.teams.map(\.group) == [
                "Product", "Product", "Engineering", "Engineering", "Engineering", "Operations",
            ])
        #expect(
            UILibraryFormSubmissionState.offices.map(\.value) == [
                "zürich", "london", "berlin", "new-york", "melbourne", "remote",
            ])
    }
    @Test func failedSubmissionRequestsFirstInvalidButWaitsForActualFocusAcknowledgement() {
        var s = prepared()
        let result = s.submit(at: 0), effects = s.takeEffects()
        #expect(result == .invalid(p + "name") && s.entries == nil && s.focusedID == nil)
        #expect(s.form.nativeErrors.keys.sorted() == ["name", "office", "start", "team", "terms"])
        #expect(
            effects.contains {
                if case .focus(let id) = $0 { return id == p + "name" }
                return false
            })
        #expect(
            effects.contains {
                if case .reveal = $0 { return true }
                return false
            })
        s.focus(p + "name", at: 0)
        #expect(s.focusedID == p + "name" && s.form.focusedID == p + "name")
        s.textInput("Alex", id: p + "name", at: 1)
        #expect(s.form.nativeErrors["name"] != nil && s.form.recheckQueued)
        s.prepare(
            in: Rect(20, 0, 1000, s.height), viewport: Rect(0, 0, 1100, 1600), at: 1,
            reducedMotion: true)
        #expect(s.form.nativeErrors["name"] == nil)
    }
    @Test func successfulSubmissionSerializesActualCompositeValuesInSourceDOMOrder() {
        var s = prepared()
        fillRequired(&s)
        s.textInput("Figma", id: p + "skills.input", at: 0)
        _ = s.key("Enter", id: p + "skills.input", at: 0)
        let raw = "+41791234567"
        _ = s.phoneEdit(
            raw, selection: NSRange(location: raw.utf16.count, length: 0), original: "",
            originalSelection: NSRange(location: 0, length: 0), at: 0)
        s.setHours(lower: 28, upper: 44, at: 0)
        _ = s.activate(p + "contract.1", at: 0)
        s.textInput("Design, systems", id: p + "tags.input", at: 0)
        _ = s.key("Enter", id: p + "tags.input", at: 0)
        _ = s.activate(p + "rating.4", at: 0)
        let result = s.submit(at: 0)
        let expected: [UIForm.Entry] = [
            .init("name", "Alex Lee"), .init("team", "design"), .init("office", "london"),
            .init("start", "2026-11-08"), .init("kickoff", ""),
            .init("kickoff_tz", "Europe/Zurich"), .init("skills", "react"),
            .init("skills", "figma"), .init("phone", "+41791234567"), .init("hours", "28"),
            .init("hours", "44"), .init("contract", "Part time"), .init("tags", "Design, systems"),
            .init("rating", "4"), .init("terms", "accepted"),
        ]
        #expect(result == .values(expected) && s.entries == expected)
        #expect(
            s.takeEffects().contains {
                if case .submitted(let values) = $0 { return values == expected }
                return false
            })
    }
    @Test func tagsAreCaseSensitivePreserveCommasAndDoNotCommitIMEConfirmation() {
        var s = prepared()
        s.textInput("  Alpha  ", id: p + "tags.input", isComposing: true, at: 0)
        let ime = s.key("Enter", id: p + "tags.input", at: 0, isComposing: true)
        #expect(!ime && s.tags.isEmpty && s.tagDraft == "  Alpha  ")
        _ = s.key("Enter", id: p + "tags.input", at: 0)
        s.textInput("alpha", id: p + "tags.input", at: 0)
        _ = s.key(",", id: p + "tags.input", at: 0)
        s.textInput("Alpha", id: p + "tags.input", at: 0)
        _ = s.key("Enter", id: p + "tags.input", at: 0)
        #expect(s.tags == ["Alpha", "alpha"] && s.tagDraft.isEmpty)
        s.focus(p + "tags.input", at: 0)
        s.textInput("final draft", id: p + "tags.input", at: 0)
        s.focus(p + "name", at: 0)
        #expect(s.tags == ["Alpha", "alpha", "final draft"])
        s.textInput("", id: p + "tags.input", at: 0)
        _ = s.key("Backspace", id: p + "tags.input", at: 0)
        #expect(s.tags == ["Alpha", "alpha"])
    }
    @Test func resetRestoresEveryAuthoredDefaultAndRejectsOldNativeCallbacks() {
        var s = prepared()
        fillRequired(&s)
        _ = s.submit(at: 0)
        let old = s.generation
        s.textInput("tag", id: p + "tags.input", at: 0)
        _ = s.key("Enter", id: p + "tags.input", at: 0)
        _ = s.activate(p + "rating.3", at: 0)
        s.reset(at: 1)
        s.textInput("stale", id: p + "name", generation: old, at: 1)
        #expect(
            s.name.isEmpty && s.entries == nil && s.tags.isEmpty && s.tagDraft.isEmpty
                && s.rating == 0 && !s.terms)
        #expect(
            s.skills.selection == ["react"] && s.team.selection.isEmpty
                && s.office.selection.isEmpty && s.start.value == nil && s.kickoff.value == nil)
        #expect(
            s.hours.lower == 24 && s.hours.upper == 40 && s.contract == 0
                && s.phone.country.id == "CH" && s.form.nativeErrors.isEmpty)
        #expect(s.generation != old && !s.form.failedOnce)
    }
    @Test func genuineFinalNativeCommitSurvivesUnavailabilityAndDisposeCancelsWork() {
        var s = prepared()
        let generation = s.generation
        s.prepare(
            in: Rect(20, 0, 1000, s.height), viewport: Rect(0, 0, 1100, 1600), at: 1,
            available: false, reducedMotion: true)
        s.textInput("final IME text", id: p + "name", generation: generation, at: 1)
        #expect(s.name == "final IME text" && s.generation == generation && !s.available)
        let blocked = s.activate(p + "submit", at: 1)
        #expect(!blocked && s.entries == nil)
        s.dispose(at: 2)
        s.textInput("late", id: p + "name", generation: generation, at: 2)
        #expect(
            s.name == "final IME text" && s.nextDeadline == nil && !s.isAnimating
                && s.takeEffects().isEmpty)
    }
    @Test func responsiveGridUsesViewport640And768Breakpoints() throws {
        for viewportWidth in [390.0, 639, 640, 767, 768, 1100] {
            let width = max(250, viewportWidth - 40),
                s = prepared(width: width, viewportWidth: viewportWidth),
                body = Rect(20, 0, width, s.height), g = try #require(s.geometry(in: body)),
                name = try #require(g.fields["name"]), team = try #require(g.fields["team"])
            if viewportWidth < 640 {
                #expect(team.field.y > name.field.y && abs(team.field.x - name.field.x) < 0.001)
            } else {
                #expect(abs(team.field.y - name.field.y) < 0.001 && team.field.x > name.field.x)
            }
            if viewportWidth < 768 {
                #expect(g.output.y > g.submit.y)
            } else {
                #expect(g.output.x > name.field.x && abs(g.output.y - name.label.y) < 0.001)
            }
            let kickoff = try #require(g.fields["kickoff"]),
                dateAndZone = try #require(s.kickoff.layout(in: kickoff.field))
            #expect(
                dateAndZone.field.width > 0
                    && kickoff.field.contains(dateAndZone.field, tolerance: 0.001))
            #expect(kickoff.field.contains(dateAndZone.zone, tolerance: 0.001))
            if kickoff.field.width < 640 {
                #expect(dateAndZone.zone.y >= dateAndZone.field.y + dateAndZone.field.height)
            }
            #expect(
                abs(g.height - s.height) < 0.001
                    && g.output.y + g.output.height <= body.height + 0.001)
            for field in g.fields.values {
                #expect(
                    field.field.width >= 0 && field.help.width >= 0
                        && field.field.y + field.field.height <= body.height + 0.001)
            }
        }
    }
    @Test func preparedDrawingIsDeterministicAndContainsExistingControlKinds() throws {
        var s = prepared()
        _ = s.measure(width: 1000, viewportWidth: 1100, at: 0)
        let revision = s.metricRevision, body = Rect(20, 0, 1000, s.height)
        var a = DisplayList(width: 1100, height: 1600), b = DisplayList(width: 1100, height: 1600)
        s.draw(in: body, into: &a)
        s.draw(in: body, into: &b)
        #expect(try canonicalTestJSON(a) == canonicalTestJSON(b))
        #expect(
            s.metricRevision == revision && a.hits.contains { $0.accessibility.role == .combobox }
                && a.hits.contains { $0.accessibility.role == .spinbutton }
                && a.hits.contains { $0.accessibility.role == .checkbox })
        #expect(
            a.hits.filter { $0.keyboardID?.hasPrefix("slider:" + p + "hours.") == true }.count == 2)
        #expect(
            a.hits.filter { $0.value.hasPrefix(p + "rating.") && $0.accessibility.role == .radio }
                .count == 5)
        let fields = s.nativeFields(in: body)
        #expect(
            fields.contains { $0.id == p + "name" && $0.placeholder == "Alex Lee" }
                && fields.contains { $0.id == p + "phone.input" })
        #expect(!s.kickoffEditors(in: body).isEmpty)
    }
    @Test func directSubmitKeepsTagDraftUntilWholeControlBlurAndUsesExactUTF16Identity() {
        var s = prepared()
        fillRequired(&s)
        s.focus(p + "tags.input", at: 0)
        s.textInput("\u{FEFF}café\u{FEFF}", id: p + "tags.input", at: 0)
        _ = s.submit(at: 0)
        #expect(s.tags.isEmpty && s.entries?.contains { $0.name == "tags" } == false)
        s.focus(p + "tags.remove.unrelated", at: 0)
        #expect(s.tags.isEmpty)
        s.commitTagOnBlur(at: 0)
        #expect(s.tags.map { Array($0.utf16) } == [Array("café".utf16)])
        s.textInput("cafe\u{0301}", id: p + "tags.input", at: 0)
        _ = s.key("Enter", id: p + "tags.input", at: 0)
        #expect(s.tags.count == 2 && !s.tags[0].utf16.elementsEqual(s.tags[1].utf16))
    }
    @Test func ratingArrowsClampWhileContractArrowsWrapAndRatingStatusUsesAuthoredLabels() {
        var s = prepared()
        _ = s.activate(p + "rating.1", at: 0)
        _ = s.key("ArrowLeft", id: p + "rating.1", at: 0)
        #expect(s.rating == 1)
        _ = s.activate(p + "rating.5", at: 0)
        _ = s.key("ArrowRight", id: p + "rating.5", at: 0)
        #expect(s.rating == 5)
        _ = s.key("ArrowLeft", id: p + "contract.0", at: 0)
        #expect(s.contract == 2)
        var list = DisplayList(width: 1100, height: 1600)
        s.draw(in: Rect(20, 0, 1000, s.height), hovered: p + "rating.2", into: &list)
        #expect(
            list.hits.contains { $0.value == p + "rating.status" && $0.accessibility.label == "Bad" }
        )
    }
    @Test func fullyOffscreenOwnersDoNotDrawExposeScrollOrAutomaticallyRevealPopups() throws {
        let viewport = Rect(0, 0, 1100, 1600)
        for control in ["team.input", "start", "kickoff.trigger", "phone.country"] {
            for below in [false, true] {
                var s = prepared()
                let body = Rect(20, 0, 1000, s.height), generation = s.generation
                let activated = s.activate(p + control, at: 0)
                #expect(activated)
                s.prepare(in: body, viewport: viewport, at: 1, reducedMotion: true)
                let panel = try #require(s.overlayPanels(in: body, viewport: viewport).first)
                _ = s.takeEffects()
                let hidden = Rect(20, below ? viewport.height + 1 : -s.height - 1, 1000, s.height)
                s.prepare(in: hidden, viewport: viewport, at: 2, reducedMotion: true)
                var list = DisplayList(width: 1100, height: 1600)
                s.drawOverlays(in: hidden, viewport: viewport, into: &list)
                let wheel = s.scrollPopup(
                    by: 32, x: panel.x + 8, y: panel.y + 8, in: hidden, viewport: viewport, at: 2)
                let effects = s.takeEffects()
                #expect(
                    list.commands.isEmpty && list.hits.isEmpty
                        && s.overlayPanels(in: hidden, viewport: viewport).isEmpty)
                #expect(!wheel.handled && abs(wheel.remainder - 32) < 0.001)
                #expect(
                    !effects.contains {
                        if case .reveal = $0 { return true }
                        return false
                    })
                #expect(s.available && s.generation == generation)
                s.textInput("native final commit", id: p + "name", generation: generation, at: 2)
                #expect(s.name == "native final commit")
                // Explicit failed-submit focus still reveals its first error.
                let result = s.submit(at: 2), submitEffects = s.takeEffects()
                #expect(result == .invalid(p + "team"))
                #expect(
                    submitEffects.contains {
                        if case .focus(let id) = $0 { return id == p + "team.input" }
                        return false
                    })
                #expect(
                    submitEffects.contains {
                        if case .reveal = $0 { return true }
                        return false
                    })
            }
        }
    }
    @Test func scrollingSubmissionOffscreenPreservesSubmittedValuesAndNativeEpoch() {
        var s = prepared()
        fillRequired(&s)
        let result = s.submit(at: 0), submitted = s.entries, generation = s.generation
        #expect(result != nil && submitted != nil)
        s.prepare(
            in: Rect(20, 1700, 1000, s.height), viewport: Rect(0, 0, 1100, 1600), at: 1,
            reducedMotion: true)
        #expect(s.entries == submitted && s.generation == generation && s.available)
        s.prepare(
            in: Rect(20, 0, 1000, s.height), viewport: Rect(0, 0, 1100, 1600), at: 2,
            reducedMotion: true)
        #expect(s.entries == submitted && s.generation == generation)
    }
    @Test(arguments: [false, true])
    func countryPopupUsesShortViewportForWheelAndKeyboard(coarse: Bool) throws {
        var state = prepared(width: 350, viewportWidth: 390, coarse: coarse)
        let initialBody = Rect(20, 0, 350, state.height)
        let phone = try #require(state.geometry(in: initialBody)?.fields["phone"]?.field)
        let body = Rect(20, 40 - phone.y, 350, state.height)
        let viewport = Rect(0, 0, 390, 140)
        state.prepare(in: body, viewport: viewport, at: 1, coarse: coarse)
        let opened = state.activate(p + "phone.country", at: 1)
        #expect(opened)
        let panel = try #require(state.overlayPanels(in: body, viewport: viewport).last)
        #expect(panel.y >= 8 && panel.y + panel.height <= viewport.height - 8)
        let lastID = p + "phone.country.\(UIPhoneCountry.examples.count - 1)"
        func lastRow(_ state: UILibraryFormSubmissionState) throws -> Rect {
            var list = DisplayList(width: viewport.width, height: viewport.height)
            state.drawOverlays(in: body, viewport: viewport, into: &list)
            return try #require(list.hits.first { $0.value == lastID }).rect
        }
        let movedToEnd = state.key("End", id: p + "phone.country", at: 2)
        #expect(movedToEnd)
        #expect(abs(try lastRow(state).height - (coarse ? 40 : 36.8)) < 0.001)
        let movedHome = state.key("Home", id: p + "phone.country", at: 3)
        #expect(movedHome)
        let result = state.scrollPopup(
            by: 10000, x: panel.x + 10, y: panel.y + 10,
            in: body, viewport: viewport, at: 4)
        #expect(result.handled && result.remainder > 0 && result.remainder < 10000)
        #expect(abs(try lastRow(state).height - (coarse ? 40 : 36.8)) < 0.001)
        let saturated = state.scrollPopup(
            by: 25, x: panel.x + 10, y: panel.y + 10,
            in: body, viewport: viewport, at: 5)
        #expect(saturated.remainder == 25)
    }

}
