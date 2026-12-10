import Foundation
import Testing
import OneShotUI

@Suite("Local address autocomplete") struct AddressAutocompleteTests {
    @Test func authoredTenRecordsAndMinimumSubstringSearchRetainSourceOrder() {
        var m = UIAddressAutocompleteFixtures.make()
        #expect(m.addresses.count == 10 && m.values == .init())
        #expect(m.label == "Address" && m.placeholder == "Start typing, e.g. Bahn")
        for (query, expected) in [
            ("B", []), ("Ba", [0, 1, 2, 3, 4]), ("  Bahn  ", [0, 1]), ("lon", [2, 3]),
            ("zü", [0, 4]), ("zur", []), ("Switzerland", []), ("8001", []),
        ] {
            m.input(query, at: 0)
            #expect(m.matches == expected.map { m.addresses[$0] })
        }
        #expect(
            m.addresses[5]
                == .init(
                    street: "Bergmannstraße 5", city: "Berlin", postcode: "10961",
                    country: "Germany"))
        #expect(
            m.addresses[8]
                == .init(
                    street: "Victoria Street 12", city: "Douglas", postcode: "IM1 2LD",
                    country: "Isle of Man"))
        #expect(
            m.addresses[9]
                == .init(
                    street: "Rue de Rivoli 99", city: "Paris", postcode: "75001", country: "France")
        )
    }
    @Test func sourceTrimAndUTF16LiteralSearchDoNotFoldCanonicalOrAccentForms() {
        var m = UIAddressAutocomplete(addresses: [
            .init(street: "Café Street", city: "Town"),
            .init(street: "Cafe\u{301} Street", city: "Town"),
            .init(street: "😀 Road", city: "Town"),
        ])
        m.input("\u{FEFF}fé\u{00A0}", at: 0)
        #expect(m.matches.map(\.street) == ["Café Street"])
        m.input("fe\u{301}", at: 0)
        #expect(
            m.matches.map(\.street).map { Array($0.utf16) } == [Array("Cafe\u{301} Street".utf16)])
        m.input("😀", at: 0)
        #expect(m.shown && m.matches.map(\.street) == ["😀 Road"])
        m.input("\u{85}fé", at: 0)
        #expect(m.matches.isEmpty, "NEL is deliberately not ECMAScript trim whitespace")
    }
    @Test func actualFocusAcknowledgmentOpensWhileIntentAloneDoesNot() {
        var m = UIAddressAutocompleteFixtures.make()
        m.requestFocus(.street, at: 0)
        let intent = m.takeEffects()
        #expect(
            m.focused == nil && !m.open && m.pendingFocus == .street && intent == [.focus(.street)])
        let stale = m.acknowledgeFocus(.street, generation: m.generation + 1, at: 0)
        #expect(!stale && !m.open)
        let accepted = m.acknowledgeFocus(.street, generation: m.generation, at: 0)
        #expect(accepted && m.open && !m.shown)
        m.input("Ba", at: 0)
        #expect(m.shown)
        _ = m.acknowledgeFocus(.city, at: 0)
        #expect(!m.shown && m.focused == .city)
    }
    @Test func pickEmitsWholeRecordBeforeZeroNinetyAndOneEightyMillisecondFills() {
        var m = UIAddressAutocompleteFixtures.make()
        m.advance(at: 1, visible: true, reducedMotion: false)
        m.input("Bahn", at: 1)
        _ = m.takeEffects()
        let chosen = m.pick(1, at: 1)
        let effects = m.takeEffects(), record = m.addresses[1]
        #expect(
            chosen && m.values == .init(street: record.street) && !m.shown && m.nextDeadline == 1)
        #expect(
            effects == [
                .selected(record), .valuesChanged(.init(street: record.street), .selection),
            ])
        m.advance(at: 1, visible: true, reducedMotion: false)
        #expect(
            m.values.city == "Bern" && m.values.postcode.isEmpty && m.values.country.isEmpty
                && m.flashOpacity(.city) == 1)
        m.advance(at: 1.089, visible: true, reducedMotion: false)
        #expect(m.values.postcode.isEmpty)
        m.advance(at: 1.09, visible: true, reducedMotion: false)
        #expect(m.values.postcode == "3011" && m.values.country.isEmpty)
        m.advance(at: 1.18, visible: true, reducedMotion: false)
        #expect(m.values == record && m.nextDeadline == nil)
        m.advance(at: 2.08, visible: true, reducedMotion: false)
        #expect(
            m.flashOpacity(.city) == 0 && m.flashOpacity(.postcode) == 0
                && m.flashOpacity(.country) == 0 && !m.isAnimating)
    }
    @Test func subsequentPickCancelsPriorFillJobsButStreetTypingDoesNot() {
        var m = UIAddressAutocompleteFixtures.make()
        m.input("Bahn", at: 0)
        _ = m.pick(0, at: 0)
        m.advance(at: 0, visible: false, reducedMotion: false)
        m.input("Bahn", at: 0.02)
        _ = m.pick(1, at: 0.02)
        m.input("My custom street", at: 0.03)
        m.input("Manually entered city", field: .city, at: 0.04)
        m.advance(at: 0.18, visible: false, reducedMotion: false)
        #expect(
            m.values.street == "My custom street" && m.values.city == "Manually entered city"
                && m.values.postcode == "3011" && m.values.country.isEmpty)
        m.advance(at: 0.20, visible: false, reducedMotion: false)
        #expect(m.values.country == "Switzerland")
        let fills = m.takeEffects().compactMap { effect -> UIAddressAutocomplete.Field? in
            if case .valuesChanged(_, .autofill(let field)) = effect { return field }
            return nil
        }
        #expect(
            fills.filter { $0 == .postcode }.count == 1
                && fills.filter { $0 == .country }.count == 1)
    }
    @Test func pendingSourceFillCanOverwriteManualFieldEditAndStillRunsAfterBlur() {
        var m = UIAddressAutocompleteFixtures.make()
        m.input("Baker", at: 0)
        _ = m.pick(0, at: 0)
        m.input("manual postcode", field: .postcode, at: 0.05)
        m.blur(at: 0.06)
        m.advance(at: 0.18, visible: false, reducedMotion: false)
        #expect(m.values.postcode == "NW1 6XE" && m.values.country == "United Kingdom" && !m.open)
    }
    @Test func keyboardClampsProtectsCompositionLeavesCaretKeysAndConsumesOnlyOpenEscape() {
        var m = UIAddressAutocompleteFixtures.make()
        m.input("Ba", at: 0)
        for _ in 0..<8 { _ = m.key(.down, at: 0) }
        #expect(m.active == 4)
        for _ in 0..<8 { _ = m.key(.up, at: 0) }
        #expect(m.active == 0)
        let home = m.key(.home, at: 0), end = m.key(.end, at: 0),
            ime = m.key(.enter, isComposing: true, at: 0)
        #expect(!home && !end && !ime && m.shown && m.values.city.isEmpty)
        let escaped = m.key(.escape, at: 0), again = m.key(.escape, at: 0)
        #expect(escaped && !again && !m.shown)
        m.input("nothing matches", at: 0)
        let emptyEnter = m.key(.enter, at: 0)
        #expect(m.shown && m.matches.isEmpty && !emptyEnter)
        let tab = m.key(.tab, at: 0)
        #expect(!tab && !m.shown, "Closing Tab must preserve native traversal")
    }
    @Test func unmountCancelsPendingFillsRejectsStaleClockAndInvalidatesNativeEditors() {
        var m = UIAddressAutocompleteFixtures.make()
        m.input("Ba", at: 10)
        _ = m.pick(0, at: 10)
        let generation = m.generation
        m.unmount(at: 10.01)
        let captured = m.values
        m.advance(at: 100, visible: true, reducedMotion: false)
        m.input("resurrected", at: 101)
        let focus = m.acknowledgeFocus(.street, generation: generation, at: 101)
        #expect(
            !focus && m.values == captured && m.nextDeadline == nil && !m.isAnimating && m.disposed
                && m.generation != generation)
        var bad = UIAddressAutocompleteFixtures.make()
        bad.input("Ba", at: 5)
        bad.input("wrong", at: 4)
        bad.input("wrong", at: .nan)
        #expect(bad.values.street == "Ba")
    }
    @Test func formGeometryUsesOneColumnWithTwoToOneCityPostcodeAndTrueNativeContentFrames() throws
    {
        for coarse in [false, true] {
            var m = UIAddressAutocompleteFixtures.make(), layout = UIAddressAutocompleteLayout()
            layout.prepare(
                &m, in: Rect(20, 40, 300, 206), viewport: Rect(0, 0, 390, 800), coarse: coarse)
            let street = try #require(layout.fields.first { $0.field == .street }),
                city = try #require(layout.fields.first { $0.field == .city }),
                zip = try #require(layout.fields.first { $0.field == .postcode }),
                country = try #require(layout.fields.first { $0.field == .country })
            #expect(
                street.frame == Rect(20, 66, 300, 36) && country.frame == Rect(20, 210, 300, 36))
            #expect(
                abs(city.frame.width - 2 * zip.frame.width) < 0.0001
                    && abs(zip.frame.x - (city.frame.x + city.frame.width) - 10) < 0.0001)
            #expect(
                layout.fields.allSatisfy {
                    $0.frame.height == 36 && $0.fontSize == (coarse ? 16 : 13)
                        && $0.frame.contains($0.contentFrame)
                })
            #expect(
                street.contentFrame.x == 32 && street.contentFrame.width == 276
                    && street.contentFrame.y + street.contentFrame.height / 2 == 84)
        }
    }
    @Test func popupNeverFlipsAndRevealIsOnlyAnIntentOncePerOpenGeneration() throws {
        var m = UIAddressAutocompleteFixtures.make(), layout = UIAddressAutocompleteLayout()
        m.advance(at: 0, visible: true, reducedMotion: true)
        m.input("Ba", at: 0)
        _ = m.takeEffects()
        layout.prepare(&m, in: Rect(-20, 250, 300, 206), viewport: Rect(0, 0, 390, 400))
        let g = try #require(layout.popup), effects = m.takeEffects()
        #expect(
            g.panel.x == 8 && g.panel.y == 318 && g.panel.height <= 256 && g.requiredPageReveal > 0)
        #expect(
            effects.filter {
                if case .reveal = $0 { return true }
                return false
            }.count == 1)
        layout.prepare(&m, in: Rect(-20, 250, 300, 206), viewport: Rect(0, 0, 390, 400))
        #expect(m.takeEffects().isEmpty)
        m.dismiss(at: 0)
        m.input("Ba", at: 0)
        layout.prepare(&m, in: Rect(-20, 250, 300, 206), viewport: Rect(0, 0, 390, 400))
        #expect(
            m.takeEffects().contains {
                if case .reveal = $0 { return true }
                return false
            })
    }
    @Test func warmPreparingAndScrollingRetainsQueryAndMetricCachesAndConservesDelta() throws {
        var m = UIAddressAutocompleteFixtures.make(), layout = UIAddressAutocompleteLayout()
        m.advance(at: 0, visible: true, reducedMotion: true)
        m.input("Ba", at: 0)
        let body = Rect(0, 0, 300, 206), viewport = Rect(0, 0, 390, 120)
        layout.prepare(&m, in: body, viewport: viewport)
        let queries = m.queryBuildCount, metrics = layout.metricRevision,
            transfer = m.scroll(by: 999), scrolled = m.scrollOffset
        #expect(scrolled > 0 && abs(scrolled + transfer.remainder - 999) < 0.0001)
        for _ in 0..<20 { layout.prepare(&m, in: body, viewport: viewport) }
        #expect(
            m.scrollOffset == scrolled && m.queryBuildCount == queries
                && layout.metricRevision == metrics)
        let top = m.scroll(by: -999)
        #expect(m.scrollOffset == 0 && abs(-scrolled + top.remainder + 999) < 0.0001)
    }
    @Test func rowPresenceDoesNotRestartWhenFilterChangesLabelsAtSamePositions() {
        var m = UIAddressAutocompleteFixtures.make()
        m.advance(at: 0, visible: true, reducedMotion: false)
        m.input("Ba", at: 0)
        m.advance(at: 0.5, visible: true, reducedMotion: false)
        m.input("Bahn", at: 0.5)
        #expect(m.rowPresentation(0).opacity == 1 && m.rowPresentation(1).opacity == 1)
        m.input("Ba", at: 0.5)
        #expect(m.rowPresentation(1).opacity == 1 && m.rowPresentation(2).opacity == 0)
    }
    @Test func closingPresenceRetainsOldFiveOptionsAndDoesNotReopenOnPick() {
        var m = UIAddressAutocompleteFixtures.make()
        m.advance(at: 0, visible: true, reducedMotion: false)
        m.input("Ba", at: 0)
        m.advance(at: 0.4, visible: true, reducedMotion: false)
        _ = m.pick(0, at: 0.4)
        #expect(!m.shown && m.mounted && m.presentedMatches.count == 5 && m.matches.count == 1)
        m.advance(at: 0.52, visible: true, reducedMotion: false)
        #expect(!m.mounted && !m.shown)
    }
    @Test func drawingUsesGlassBackdropInlineHintsCorrectMapIconAndSuppressesOnlyNativeText() throws
    {
        var m = UIAddressAutocompleteFixtures.make(), layout = UIAddressAutocompleteLayout()
        m.advance(at: 0, visible: true, reducedMotion: true)
        m.input("Bahn", at: 0)
        layout.prepare(&m, in: Rect(20, 20, 300, 206), viewport: Rect(0, 0, 390, 500))
        var metal = DrawingList<ControlAction>(width: 390, height: 500), native = metal
        UIAddressAutocompleteDrawing.draw(m, layout: layout, into: &metal)
        UIAddressAutocompleteDrawing.draw(
            m, layout: layout, nativeInputs: ["forms.address.street"], into: &native)
        #expect(
            metal.commands.contains {
                if case .text(_, "Bahn", _, _, _) = $0 { return true }
                return false
            })
        #expect(
            !native.commands.contains {
                if case .text(_, "Bahn", _, _, _) = $0 { return true }
                return false
            })
        #expect(native.hits.contains { $0.value == "forms.address.street" })
        UIAddressAutocompleteDrawing.drawPopup(
            m, layout: layout, viewport: Rect(0, 0, 390, 500), into: &metal)
        #expect(
            metal.commands.contains {
                if case .backdrop = $0 { return true }
                return false
            })
        #expect(
            metal.commands.contains {
                if case .icon(_, .mapPin, _) = $0 { return true }
                return false
            })
        #expect(metal.hits.filter { $0.accessibilityRole == .option }.count == 2)
        let encoded = try JSONEncoder().encode(metal)
        #expect(!encoded.isEmpty && UIDrawingLayer.inspect(metal.commands) != nil)
        let runs = UIAddressAutocompleteDrawing.titleRuns("Bahnhofstrasse 21", query: "BAHN")
        #expect(runs.first { $0.style?.bold == true }?.text == "Bahn")
    }
}
