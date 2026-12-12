import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct AsyncOptionsRendererTests {
    @Test func emptyReviewerQueryLoadsAllPeopleAndRetainsControlledChips() throws {
        var state = UILibraryAsyncOptionsState()
        prepare(&state, visible: true)
        state.focus(.reviewers, at: 0)
        state.advance(at: 0.2, comboVisible: true, multipleVisible: true, reducedMotion: false)
        let deadline = try #require(state.nextDeadline)
        state.advance(at: deadline, comboVisible: true, multipleVisible: true, reducedMotion: false)
        #expect(state.reviewers.status == .done && state.reviewers.list.count == 16)
        #expect(state.reviewers.list.map(\.value) == UILibraryAsyncOptionsState.people.map(\.value))
        #expect(state.reviewers.selection == ["grace-hopper", "dieter-rams"])
        #expect(state.nextDeadline == nil)
    }
    func prepare(
        _ state: inout UILibraryAsyncOptionsState, width: Double = 294, viewport: Double = 334,
        at now: Double = 0, visible: Bool = false
    ) {
        state.prepare(
            width: width, viewportWidth: viewport, viewportHeight: 600, at: now,
            comboVisible: visible, multipleVisible: visible, reducedMotion: false)
    }
    @Test func exactAuthoredDatasetsDefaultSelectionAndLargeProductFixtureArePresent() {
        let data = UILibraryAsyncOptionsState.self
        #expect(
            data.cities.count == 55 && data.cities.first?.title == "Amsterdam"
                && data.cities.last?.title == "Zürich")
        #expect(data.cities.last?.value == "z-rich" && data.products.count == 10_000)
        #expect(
            data.products.first?.title == "Desk lamp · SKU 10001"
                && data.products.last?.value == "sku-20000")
        var state = UILibraryAsyncOptionsState()
        prepare(&state)
        #expect(
            state.reviewers.selection == ["grace-hopper", "dieter-rams"]
                && state.reviewers.label(of: "grace-hopper") == "Grace Hopper")
        #expect(
            state.reviewers.defaultOptions.count == 6
                && state.valueJSON == "[\"grace-hopper\",\"dieter-rams\"]")
    }
    @Test func sourceFakeProviderDebouncesCancelsCountsAndUsesCurrentFailSettingAtResolution() {
        var state = UILibraryAsyncOptionsState()
        prepare(&state, visible: true)
        state.input("Lo", owner: .city, at: 0)
        #expect(state.sent == 0 && state.aborted == 0 && state.city.busy)
        state.advance(at: 0.2, comboVisible: true, multipleVisible: true, reducedMotion: false)
        #expect(state.sent == 1 && state.nextDeadline! >= 0.65 && state.nextDeadline! <= 1.05)
        state.input("Lon", owner: .city, at: 0.21)
        #expect(state.aborted == 1 && state.sent == 1)
        state.advance(at: 0.42, comboVisible: true, multipleVisible: true, reducedMotion: false)
        state.toggleFail(.city, at: 0.43)
        let deadline = state.nextDeadline!
        state.advance(at: deadline, comboVisible: true, multipleVisible: true, reducedMotion: false)
        #expect(
            state.sent == 2 && state.city.status == .error && state.city.error == "Network error")
        state.toggleFail(.city, at: deadline)
        state.retry(.city, at: deadline)
        state.advance(
            at: deadline + 0.21, comboVisible: true, multipleVisible: true, reducedMotion: false)
        let resultAt = state.nextDeadline!
        state.advance(at: resultAt, comboVisible: true, multipleVisible: true, reducedMotion: false)
        #expect(state.city.status == .done && state.city.list.contains { $0.title == "London" })
    }
    @Test func controlledMultiPicksKeepQueryAndLabelsWithNewValuesAndChips() {
        var state = UILibraryAsyncOptionsState()
        prepare(&state)
        state.focus(.reviewers, at: 0)
        let index = state.reviewers.list.firstIndex { $0.value == "ada-lovelace" }!,
            picked = state.pick(index, owner: .reviewers, at: 0)
        #expect(
            picked && state.reviewers.open && state.reviewers.selection.contains("ada-lovelace"))
        state.input("New reviewer", owner: .reviewers, at: 0.1)
        let create = state.reviewers.list.firstIndex { $0.value == UIAsyncOptions.createValue }!
        _ = state.pick(create, owner: .reviewers, at: 0.1)
        prepare(&state, at: 0.1)
        #expect(
            state.reviewers.selection.last == "New reviewer" && state.reviewers.query.isEmpty
                && state.reviewers.label(of: "grace-hopper") == "Grace Hopper")
        #expect(state.reviewerLayout.chips.count == 4 && state.valueJSON.contains("New reviewer"))
    }
    @Test func popupOwnershipClosesOldRequestAndRetainsItsFiniteVisualExit() {
        var state = UILibraryAsyncOptionsState()
        prepare(&state, visible: true)
        state.focus(.reviewers, at: 0)
        state.advance(at: 0.3, comboVisible: true, multipleVisible: true, reducedMotion: false)
        state.focus(.product, at: 0.31)
        #expect(
            state.popupOwner == .product && !state.reviewers.open && state.reviewers.mounted
                && state.product.open)
        state.advance(at: 0.6, comboVisible: true, multipleVisible: true, reducedMotion: false)
        #expect(!state.reviewers.mounted && !state.reviewers.busy)
    }
    @Test func popupStaysBelowFieldAndVirtualProductDrawWorkIsBounded() {
        var state = UILibraryAsyncOptionsState()
        prepare(&state)
        state.focus(.product, at: 0)
        prepare(&state)
        let combo = Rect(10, 20, 294, state.comboHeight),
            multiple = Rect(10, 500, 294, state.multipleHeight), viewport = Rect(0, 0, 334, 400)
        let g = state.popupGeometry(combo: combo, multiple: multiple, viewport: viewport)!,
            field = state.comboGeometry(in: combo)!.productField
        #expect(g.panel.y >= field.y + field.height && g.requiredPageReveal > 0)
        var list = DisplayList(width: 334, height: 600)
        state.drawPopup(combo: combo, multiple: multiple, viewport: viewport, into: &list)
        #expect(
            list.commands.count < 500
                && list.hits.filter { $0.accessibility.role == .option }.count < 35)
        #expect(
            list.hits.allSatisfy {
                $0.accessibility.setSize == nil || $0.accessibility.setSize == 10_000
            })
    }
    @Test func responsiveCardsKeepSourceControlsWithinBoundsAndCachedMetricsAcrossHiddenFrames() {
        for (width, viewport) in [(294.0, 334.0), (444.0, 484.0), (744.0, 1080.0)] {
            var state = UILibraryAsyncOptionsState()
            prepare(&state, width: width, viewport: viewport)
            let combo = Rect(0, 0, width + 40, state.comboHeight),
                multi = Rect(0, 0, width + 40, state.multipleHeight),
                revision = state.metricRevision, fieldRevision = state.reviewerLayout.revision,
                productRevision = state.product.metricRevision
            for i in 1...50 { prepare(&state, width: width, viewport: viewport, at: Double(i)) }
            #expect(
                state.metricRevision == revision && state.reviewerLayout.revision == fieldRevision
                    && state.product.metricRevision == productRevision && !state.isAnimating)
            var first = DisplayList(width: width + 40, height: state.comboHeight)
            state.drawCombo(in: combo, into: &first)
            var second = DisplayList(width: width + 40, height: state.multipleHeight)
            state.drawMultiple(in: multi, into: &second)
            #expect(
                first.hits.allSatisfy { combo.contains($0.rect) }
                    && second.hits.allSatisfy { multi.contains($0.rect) })
            #expect(
                first.hits.filter { $0.accessibility.role == .combobox }.count == 2
                    && second.hits.filter { $0.accessibility.role == .combobox }.count == 1)
            var depth = 0
            for command in first.commands + second.commands {
                if case .clip = command { depth += 1 }
                if case .clipRounded = command { depth += 1 }
                if case .unclip = command { depth -= 1 }
                #expect(depth >= 0)
            }
            #expect(depth == 0)
        }
    }
    @Test
    func
        genericDrawingRetainsCompleteGroupedOptionMetadataAndNoPointerHitsForDisabledOrOffscreenRows()
    {
        var model = UIAsyncOptions(
            options: [
                UIChoice(title: "Disabled", enabled: false, value: "d", group: "Team"),
                UIChoice(title: "Ada", value: "a", group: "Team"),
            ], hasLoader: false)
        model.focus(at: 0)
        model.prepare(viewportHeight: 20)
        let g = UIAsyncOptionsDrawing.popupGeometry(
            model, anchor: Rect(10, 10, 200, 36), viewport: Rect(0, 0, 240, 200))
        var list = DisplayList(width: 240, height: 200)
        UIAsyncOptionsDrawing.drawPopup(
            model, id: "test", label: "People", geometry: g, viewport: Rect(0, 0, 240, 200),
            into: &list)
        let options = list.hits.filter { $0.accessibility.role == .option },
            groups = Set(
                list.hits.filter {
                    $0.accessibility.role == .group || $0.accessibility.role == .listbox
                }.map(\.value))
        #expect(
            options.count == 2 && options[0].accessibility.enabled == false
                && !options[0].acceptsInput)
        #expect(
            options.allSatisfy {
                $0.accessibility.parentID.map { groups.contains($0) } == true
                    && $0.accessibility.setSize == 2 && $0.accessibility.hidden != true
            })
        #expect(options.map(\.accessibility.positionInSet) == [1, 2])
    }
    @Test func nativeInputPresentationMatchesDisplayedPickSpringAndExcludesLoadingSpinner() {
        var state = UILibraryAsyncOptionsState()
        prepare(&state, visible: true)
        state.focus(.product, at: 0)
        _ = state.pick(0, owner: .product, at: 1)
        prepare(&state, at: 1, visible: true)
        let combo = Rect(10, 20, 294, state.comboHeight),
            multiple = Rect(10, 500, 294, state.multipleHeight),
            field = state.comboGeometry(in: combo)!.productField
        let presentation = state.inputPresentation(.product, combo: combo, multiple: multiple)!
        var list = DisplayList(width: 400, height: 700)
        UIAsyncOptionsDrawing.drawField(
            state.product, layout: state.productLayout, id: "p", in: field, label: "Product",
            placeholder: "Search", into: &list)
        let caption = list.commands.compactMap { command -> (Rect, Double)? in
            if case .text(let r, let text, let size, _, _) = command, text == state.product.text {
                return (r, size)
            }
            return nil
        }.last!
        #expect(
            abs(caption.0.x - presentation.editor.x) < 0.00001
                && abs(caption.0.y - presentation.editor.y) < 0.00001
                && abs(caption.0.width - presentation.editor.width) < 0.00001)
        #expect(abs(caption.1 - presentation.fontSize) < 0.00001 && presentation.fontSize < 13)
        let chrome = list.hit(x: field.x + 4, y: field.y + field.height / 2)
        #expect(
            chrome?.value == "p.focus" && chrome?.accessibility.hidden == true,
            "Search icon and padding forward pointer focus to the genuine editor")
        state.input("A long city query while loading", owner: .city, at: 2)
        prepare(&state, at: 2, visible: true)
        let cityField = state.comboGeometry(in: combo)!.cityField,
            loading = state.inputPresentation(.city, combo: combo, multiple: multiple)!
        #expect(
            state.city.busy
                && loading.editor.x + loading.editor.width <= cityField.x + cityField.width - 32)
        #expect(state.inputRect(.city, combo: combo, multiple: multiple) == loading.editor)
    }
    @Test func failedRetryIsInSourceTabOrderAndCanReopenAfterTheInputTabClosesPopup() {
        var state = UILibraryAsyncOptionsState()
        prepare(&state)
        state.toggleFail(.city, at: 0)
        state.input("Lo", owner: .city, at: 0)
        state.advance(at: 0.2, comboVisible: false, multipleVisible: false, reducedMotion: false)
        let deadline = state.nextDeadline!
        state.advance(
            at: deadline, comboVisible: false, multipleVisible: false, reducedMotion: false)
        let order = state.focusOrder, city = order.firstIndex(of: "forms.async.city.input")!,
            retry = order.firstIndex(of: "forms.async.city.retry")!,
            fail = order.firstIndex(of: "forms.async.city.fail")!
        #expect(retry == city + 1 && fail == retry + 1)
        _ = state.key(.tab, owner: .city, at: deadline)
        #expect(!state.city.open)
        state.retry(.city, at: deadline)
        #expect(state.city.open && state.city.busy)
    }
    @Test func asyncHintsStayInlineInsideSourceRowsAndTheirMeasurementsAreCached() {
        var model = UIAsyncOptions(
            options: [
                UIChoice(title: "Alpha", detail: "Engineering", value: "a"),
                UIChoice(title: "Beta", detail: "Design", value: "b"),
            ], hasLoader: false)
        model.focus(at: 0)
        model.prepare(viewportHeight: 212, width: 300)
        let revision = model.inlineMetricRevision
        for i in 1...50 {
            model.advance(at: Double(i), visible: false, reducedMotion: false)
            model.prepare(viewportHeight: 212, width: 300)
        }
        #expect(model.inlineMetricRevision == revision)
        let viewport = Rect(0, 0, 340, 500),
            g = UIAsyncOptionsDrawing.popupGeometry(
                model, anchor: Rect(10, 10, 300, 36), viewport: viewport)
        var list = DisplayList(width: 340, height: 500)
        UIAsyncOptionsDrawing.drawPopup(
            model, id: "h", label: "Hints", geometry: g, viewport: viewport, into: &list)
        for (index, hint) in ["Engineering", "Design"].enumerated() {
            let rect = list.commands.compactMap { command -> Rect? in
                if case .text(let r, let text, _, _, _) = command, text == hint { return r }
                return nil
            }.first!
            let top = g.content.y + model.listGeometry.rows[index]
            #expect(rect.y >= top && rect.y + rect.height <= top + model.listGeometry.rowHeight)
        }
    }
    @Test func nativeInputSuppressionAndFailSwitchFlightUseSharedPrimitivesWithoutIdleLoops() {
        var state = UILibraryAsyncOptionsState()
        prepare(&state, visible: true)
        state.toggleFail(.city, at: 1)
        #expect(state.isAnimating && state.cityFailPosition == 0)
        state.advance(at: 2, comboVisible: true, multipleVisible: true, reducedMotion: false)
        #expect(!state.isAnimating && state.cityFailPosition == 1)
        let card = Rect(0, 0, 334, state.comboHeight)
        var list = DisplayList(width: 334, height: state.comboHeight)
        state.drawCombo(in: card, nativeInputs: [.city, .product], into: &list)
        let placeholders = list.commands.filter {
            if case .text(_, let text, _, _, _) = $0 {
                return text == "Search cities" || text == "Search 10,000 products"
            }
            return false
        }
        #expect(placeholders.isEmpty && state.nextDeadline == nil)
        #expect(
            list.hits.filter { $0.accessibility.role == .combobox }.allSatisfy {
                $0.accessibility.hidden == true
            })
    }
}
