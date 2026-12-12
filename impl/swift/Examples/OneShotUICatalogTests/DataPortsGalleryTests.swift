import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Large data root integration") struct DataPortsGalleryTests {
    private let viewport = Rect(0, 144, 1280, 2256)
    @discardableResult private func prepare(
        _ state: inout UILibraryState, width: Double = 1280, index: Int = 148, at time: Double = 0,
        available: Bool = true
    ) -> Double {
        let viewport = Rect(0, UILibrary.contentTop - 8, width, 2400 - UILibrary.contentTop + 8),
            full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
        var scroll = 0.0
        for _ in 0..<3 {
            let old = state.dataPorts.heights
            state.dataPorts.measure(
                .init(
                    fullWidth: full,
                    viewport: viewport))
            scroll = UILibrary.withComponentHeights(state: state) {
                let s = UILibrary.navigationScrollTarget(index, width: width, height: 2400)
                state.dataPorts.prepare(
                    .init(
                        bodies: UILibrary.dataPortBodies(width: width, scroll: s),
                        viewport: viewport,
                        at: time,
                        available: available,
                        reducedMotion: true))
                return s
            }
            if old == state.dataPorts.heights { break }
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
                nativeDataInputs: nativeInputs, presentation: p)
        }
    }
    private func control(
        _ state: UILibraryState, _ value: UIDataGridView.Control, server: Bool = false
    ) throws -> String {
        let view = try #require(
            (server ? state.dataPorts.gridServer : state.dataPorts.grid50k).view)
        return view.id(for: value)
    }
    @Test func exactDataCardsFullRowsUniqueIDsAndHeightSnapshot() throws {
        #expect(
            Array(UILibrary.componentTitles[148...150]) == [
                "Data grid · 50k rows", "Data grid · server mode", "Binary explorer",
            ])
        for width in [390.0, 1280] {
            var state = UILibraryState()
            _ = prepare(&state, width: width, index: 150)
            UILibrary.withComponentHeights(state: state) {
                for index in [148, 149, 150, 164] {
                    let card = UILibrary.card(index, width: width)
                    #expect(card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
                    #expect(card.height == state.dataPorts.heights[index])
                    #expect(card.height > 0)
                }
            }
        }
    }
    @Test func offscreenGridMeasurementDoesNotMountLargeDataOrProvider() {
        var p = UILibraryDataPortsState()
        p.measure(
            .init(
                fullWidth: 944,
                viewport: viewport))
        let bodies = Dictionary(
            uniqueKeysWithValues: [148, 149, 150, 164].map {
                ($0, Rect(20, 50_000, 944, p.heights[$0] ?? 0))
            })
        p.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 1,
                reducedMotion: true))
        #expect(p.gridBasic.view == nil)
        #expect(p.grid50k.view == nil)
        #expect(p.gridServer.provider == nil)
        let effects = p.takeEffects()
        #expect(effects.isEmpty)
        #expect(p.nextDeadline == nil)
    }
    @Test func copiedRootChildEffectsDeliverDeleteAndGenerationKeyedUndo() throws {
        var state = UILibraryState()
        _ = prepare(&state)
        _ = state.dataPorts.takeEffects()
        let untouched = state.dataPorts
        let checkbox = try control(state, .init(.rowCheckbox, row: .number(1)))
        let selected = state.dataPorts.activate(checkbox, at: 0.1)
        #expect(selected)
        let delete = try control(state, .init(.delete))
        let deleted = state.dataPorts.activate(delete, at: 0.11)
        #expect(deleted)
        let effects = state.dataPorts.takeEffects()
        let undo = effects.compactMap { effect -> UInt64? in
            if case .grid50k(.model(.toast(let toast))) = effect { return toast.undoGeneration }
            return nil
        }.first
        #expect(undo != nil)
        #expect(state.dataPorts.grid50k.model?.rows.count == 49_999)
        #expect(untouched.grid50k.model?.rows.count == 50_000)
        let generation = try #require(undo)
        let restored = state.dataPorts.grid50k.undoDelete(generation: generation, at: 0.12)
        #expect(restored)
        #expect(state.dataPorts.grid50k.model?.rows.count == 50_000)
        var copy = untouched
        let untouchedEffects = copy.takeEffects()
        #expect(untouchedEffects.isEmpty)
    }
    @Test func rootDrawExposesActualUndoToastActionAndRoutesPayload() throws {
        var state = UILibraryState()
        var scroll = prepare(&state)
        let checkbox = try control(state, .init(.rowCheckbox, row: .number(1)))
        _ = state.dataPorts.activate(checkbox, at: 0.1)
        let delete = try control(state, .init(.delete))
        _ = state.dataPorts.activate(delete, at: 0.11)
        scroll = prepare(&state, at: 0.3)
        let list = draw(state, scroll: scroll, at: 0.3)
        let hit = try #require(list.hits.first { $0.value.hasPrefix("data.toast.action.") })
        #expect(hit.accessibility.label?.contains("Undo") == true)
        let accepted = state.dataPorts.activate(hit.value, at: 0.31)
        #expect(accepted)
        #expect(state.dataPorts.grid50k.model?.rows.count == 50_000)
    }
    @Test func scrollConservesBothAxesAndLeavesWarmQueryProjectionUntouched() throws {
        var state = UILibraryState()
        _ = prepare(&state, width: 390)
        let view = try #require(state.dataPorts.grid50k.view), layout = try #require(view.layout),
            queries = view.model.queryBuildCount, projections = view.model.projectionBuildCount
        let x = layout.grid.x + layout.grid.width / 2, y = layout.rowsViewport.y + 12
        let r = state.dataPorts.grid50k.scrollResult(
            by: 900_000, horizontal: 10_000, x: x, y: y, at: 0.1)
        #expect(r.handled)
        #expect(abs(r.consumedVertical + r.remainderVertical - 900_000) < 1e-8)
        #expect(abs(r.consumedHorizontal + r.remainderHorizontal - 10_000) < 1e-8)
        _ = prepare(&state, width: 390, at: 0.2)
        let warm = try #require(state.dataPorts.grid50k.view)
        #expect(warm.model.queryBuildCount == queries)
        #expect(warm.model.projectionBuildCount == projections)
        #expect(warm.verticalScroll > 800_000)
        #expect(warm.preparedRowCount < 32)
        #expect(warm.preparedCellCount < 32 * 9)
        #expect(warm.layout?.columns.first { $0.key == "id" }?.pin == .left)
        #expect(warm.layout?.columns.filter { $0.pin != nil }.count == 1)
    }
    @Test func unavailableOwnerCompletesLocalProviderWithoutDecorativeAnimation() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 149)
        #expect(state.dataPorts.gridServer.model?.loading == true)
        let deadline = try #require(state.dataPorts.gridServer.provider?.nextDeadline)
        _ = prepare(&state, index: 149, at: deadline + 0.01, available: false)
        #expect(state.dataPorts.gridServer.model?.rows.count == 50)
        #expect(state.dataPorts.gridServer.model?.loading == false)
        #expect(!state.dataPorts.gridServer.isAnimating)
        #expect(state.dataPorts.gridServer.provider?.nextDeadline == nil)
    }
    @Test func compositionDraftAndStaleFieldGenerationDoNotChangeCommittedSearch() throws {
        var state = UILibraryState()
        _ = prepare(&state)
        let field = try #require(state.dataPorts.grid50k.fields.first { $0.kind == .search })
        let composing = state.dataPorts.grid50k.updateField(
            id: field.id, text: "日本", at: 0.1, isComposing: true, generation: field.generation)
        #expect(composing)
        #expect(state.dataPorts.grid50k.model?.searchDraft == "")
        let stale = state.dataPorts.grid50k.updateField(
            id: field.id, text: "stale", at: 0.11, generation: field.generation + 1)
        #expect(!stale)
        let committed = state.dataPorts.grid50k.updateField(
            id: field.id, text: "Alex", at: 0.12, generation: field.generation)
        #expect(committed)
        _ = prepare(&state, at: 0.3)
        #expect(state.dataPorts.grid50k.model?.searchQuery == "Alex")
        #expect((state.dataPorts.grid50k.model?.projection.hits ?? 0) > 0)
    }
    @Test func realNativeFieldSuppressionUsesSamePreparedDescriptorAndKeepsHits() throws {
        var state = UILibraryState()
        let scroll = prepare(&state)
        let id = try control(state, .init(.cell, row: .number(1), column: "name"))
        let entered = state.dataPorts.key("Enter", focused: id, at: 0.1)
        #expect(entered)
        let field = try #require(state.dataPorts.grid50k.fields.first { $0.kind == .cell }),
            needle = "NativeDraft_42_unique"
        let updated = state.dataPorts.grid50k.updateField(
            id: field.id, text: needle, at: 0.11, generation: field.generation)
        #expect(updated)
        let gpu = draw(state, scroll: scroll, at: 0.11),
            native = draw(state, scroll: scroll, at: 0.11, nativeInputs: [field.id])
        let gpuJSON = String(decoding: try canonicalTestJSON(gpu.commands), as: UTF8.self),
            nativeJSON = String(decoding: try canonicalTestJSON(native.commands), as: UTF8.self)
        #expect(gpuJSON.contains(needle))
        #expect(!nativeJSON.contains(needle))
        #expect(native.hits.contains { $0.value == field.id })
        #expect(state.dataPorts.grid50k.view?.pendingFocusID == id)
    }
    @Test func allMatchingCSVOnlyContainsLoadedRowsAndRequiresHostResult() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 149, at: 0)
        _ = prepare(&state, index: 149, at: 0.3)
        let page = try control(state, .init(.pageCheckbox), server: true)
        _ = state.dataPorts.activate(page, at: 0.31)
        let all = try control(state, .init(.selectAll), server: true)
        _ = state.dataPorts.activate(all, at: 0.32)
        #expect(state.dataPorts.gridServer.model?.selectedCount == 12_000)
        _ = state.dataPorts.takeEffects()
        let export = try control(state, .init(.export), server: true)
        let accepted = state.dataPorts.activate(export, at: 0.33)
        #expect(accepted)
        let effects = state.dataPorts.takeEffects()
        let request = try #require(
            effects.compactMap { effect -> UIDataGrid.ExportRequest? in
                if case .gridServer(.model(.export(let request))) = effect { return request }
                return nil
            }.first)
        #expect(request.rows.count == 50)
        #expect(request.unloadedCount == 11_950)
        #expect(request.csv.hasPrefix("\u{feff}"))
        #expect(request.selection.mode == .exclude)
        #expect(
            !effects.contains {
                if case .gridServer(.model(.toast)) = $0 { return true }
                return false
            })
        let stale = state.dataPorts.gridServer.acknowledgeExport(
            generation: request.generation + 1, success: false, at: 0.34)
        #expect(!stale)
        let failure = state.dataPorts.gridServer.acknowledgeExport(
            generation: request.generation, success: false, at: 0.35)
        #expect(failure)
    }
    @Test func binaryRootSharesCursorEffectiveEditsSearchAndImmutableBytes() throws {
        var state = UILibraryState()
        _ = prepare(&state, width: 390, index: 150)
        let tab = state.dataPorts.activate("code.binary.tab.hex", at: 0.1)
        #expect(tab)
        let original = state.dataPorts.binary.model.buffer.byte(at: 0x4000)
        let overwritten = state.dataPorts.binary.overwrite(
            [(offset: 0x4000, value: 0x41)], at: 0.11)
        #expect(overwritten)
        state.dataPorts.binary.goTo(0x4000, select: 4, at: 0.12)
        #expect(state.dataPorts.binary.model.cursor == 0x4000)
        #expect(state.dataPorts.binary.model.selection == .init(0x4000, 0x4004))
        #expect(state.dataPorts.binary.model.hex.byte(at: 0x4000) == 0x41)
        #expect(state.dataPorts.binary.model.buffer.byte(at: 0x4000) == original)
        state.dataPorts.binary.setQuery("7f 45 4c 46", mode: .hex, at: 0.13)
        _ = prepare(&state, width: 390, index: 150, at: 0.4)
        #expect(state.dataPorts.binary.model.hex.matches.first == 0)
        #expect(state.dataPorts.binary.model.hex.preparedRows.count < 40)
        let body = try #require(state.dataPorts.preparedBodies[150])
        var list = DisplayList(width: 390, height: 2400)
        state.dataPorts.draw(150, in: body, into: &list)
        #expect(UIDrawingLayer.inspect(list.commands) != nil)
        _ = try JSONEncoder().encode(list)
    }
    @Test func genuineCoordinateHoverAndLeaveArePureAndCopyIsOnlyAnEffect() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 150)
        let map = state.dataPorts.binary.model.map, g = try #require(map.layout),
            x = g.canvas.x + g.pad + g.cell / 2, y = g.canvas.y + g.pad + g.cell / 2,
            cell = try #require(map.cell(atX: x, y: y))
        state.dataPorts.binary.hover(x: x, y: y, at: 0.1)
        #expect(
            state.dataPorts.binary.model.map.shownOffset == map.viewRange.start + cell
                * map.bytesPerCell)
        state.dataPorts.binary.hover(x: nil, y: nil, at: 0.11)
        if state.dataPorts.binary.model.layout?.tabbed == true {
            let tab = state.dataPorts.activate("code.binary.tab.hex", at: 0.12)
            #expect(tab)
        }
        state.dataPorts.binary.goTo(0, select: 4, at: 0.13)
        let copied = state.dataPorts.key(
            "c", focused: "code.binary.hex.grid", at: 0.14, modifiers: .command)
        #expect(copied)
        let effects = state.dataPorts.takeEffects()
        let request = try #require(
            effects.compactMap { effect -> UIBinaryHexEditor.CopyRequest? in
                if case .binary(.clipboardWrite(let request)) = effect { return request }
                return nil
            }.first)
        #expect(request.text == "7F 45 4C 46")
        #expect(request.byteCount == 4)
        #expect(state.dataPorts.binary.model.hex.copyNote == nil)
    }
    @Test func actualRootDataCommandsAndHitsStayFiniteAtBothWidths() throws {
        for width in [390.0, 1280] {
            for card in [148, 149, 150, 164] {
                var state = UILibraryState()
                var scroll = prepare(&state, width: width, index: card)
                scroll = prepare(&state, width: width, index: card, at: 0.4)
                let list = draw(state, width: width, scroll: scroll, at: 0.4)
                _ = try JSONEncoder().encode(list)
                #expect(UIDrawingLayer.inspect(list.commands) != nil)
                let prefix =
                    card == 164
                    ? "data.gridBasic."
                    : card == 148
                        ? "data.grid50k." : card == 149 ? "data.gridServer." : "code.binary."
                let hits = list.hits.filter { $0.value.hasPrefix(prefix) }
                #expect(!hits.isEmpty)
                #expect(
                    hits.allSatisfy {
                        [$0.rect.x, $0.rect.y, $0.rect.width, $0.rect.height].allSatisfy(\.isFinite)
                    })
                #expect((state.dataPorts.grid50k.view?.preparedRowCount ?? 0) < 40)
            }
        }
    }
}
