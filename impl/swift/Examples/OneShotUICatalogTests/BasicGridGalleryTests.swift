import Foundation
import Testing
@testable import OneShotUI
@testable import StingRender
@testable import OneShotUICatalogSupport

@Suite("Source basic data grid gallery") struct BasicGridGalleryTests {
    @discardableResult private func prepare(
        _ state: inout UILibraryDataGridState, at time: Double = 0, width: Double = 1080,
        available: Bool = true
    ) -> Rect {
        let height = state.measure(width: width, viewportWidth: width),
            body = Rect(0, 0, width, height)
        state.prepare(
            in: body, viewport: Rect(0, 0, width, 1800), at: time, available: available,
            reducedMotion: true)
        return body
    }
    private func control(_ state: UILibraryDataGridState, _ value: UIDataGridView.Control) throws
        -> String
    { try #require(state.view).id(for: value) }
    private func json(_ commands: [DrawCommand]) throws -> String {
        return String(decoding: try canonicalTestJSON(commands), as: UTF8.self)
    }
    @Test func dedicatedOwnerMountsExactWholeSourceTableAndDefaults() throws {
        var state = UILibraryDataGridState(kind: .basic)
        _ = prepare(&state)
        let grid = try #require(state.model)
        #expect(state.id == "data.gridBasic" && state.title == "Data grid" && state.provider == nil)
        #expect(
            grid.columns == UIDataGridFixtures.columns && grid.rows == UIDataGridFixtures.basicRows)
        var hash: UInt64 = 14_695_981_039_346_656_037
        for row in grid.rows {
            let line =
                ["id", "name", "company", "plan", "status", "country", "mrr", "seats", "joined"].map
            { row.values[$0]?.rawText ?? "" }.joined(separator: "|") + "\n"
            for byte in line.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
        }
        #expect(grid.rows.count == 36 && hash == 681321131411210643)
        #expect(
            grid.filter == UIDataGridFixtures.basic().filter
                && grid.sort == .init(key: "mrr", dir: -1))
        #expect(
            grid.projection.rows.map(\.key)
                == [12, 31, 35, 10, 30, 26, 23].map { .number(Int64($0)) })
        #expect(
            grid.groupable == ["status", "plan", "country", "company"] && grid.hiddenColumns.isEmpty
        )
        #expect(grid.pin(for: "name") == .left && grid.maxHeight == 420)
    }
    @Test func sourceFormattingNumericParserAndNonEditableFieldsRemainShared() throws {
        var state = UILibraryDataGridState(kind: .basic)
        _ = prepare(&state)
        let row = try #require(state.model?.projection.rows.first),
            id = try control(state, .init(.cell, row: row.key, column: "mrr"))
        let result1 = state.key("Enter", focused: id, at: 1)
        #expect(result1)
        let field = try #require(state.fields.first { $0.kind == .cell })
        let result2 = state.updateField(
            id: field.id, text: "NaN", at: 2, generation: field.generation)
        #expect(result2)
        let result3 = !state.commitField(id: field.id, at: 3, generation: field.generation)
        #expect(result3)
        #expect(
            state.view?.editor?.error != nil
                && state.model?.row(row.key)?.values["mrr"] == row.values["mrr"])
        let result4 = state.updateField(
            id: field.id, text: "1234.56789", at: 4, generation: field.generation)
        #expect(result4)
        let result5 = state.commitField(id: field.id, at: 5, generation: field.generation)
        #expect(result5)
        let grid = try #require(state.model), edited = try #require(grid.row(row.key)),
            column = try #require(grid.column("mrr"))
        #expect(abs((edited.values["mrr"]?.finiteNumber ?? 0) - 1234.56789) < 1e-9)
        #expect(grid.cellText(edited, column) == "€1,234.568")
        #expect(grid.column("status")?.canEdit == false && grid.column("joined")?.canEdit == false)
        #expect(grid.cellText(grid.rows[0], try #require(grid.column("joined"))) == "15 Feb 2025")
    }
    @Test func textBricksBlocksKeepOneFilterAndInvalidDraftRetainsCommittedRows() throws {
        var state = UILibraryDataGridState(kind: .basic)
        _ = prepare(&state)
        let result6 = state.activate(try control(state, .init(.filterMode, value: "text")), at: 1)
        #expect(result6)
        let field = try #require(state.fields.first { $0.kind == .filterQuery })
        let result7 = state.updateField(
            id: field.id, text: "status is Active AND (mrr > 2000 OR country is SE)", at: 2,
            generation: field.generation)
        #expect(result7)
        let filter = try #require(state.model?.filter),
            keys = try #require(state.model?.projection.rows.map(\.key))
        #expect(keys == [12, 31, 35, 30, 23].map { .number(Int64($0)) })
        let result8 = state.updateField(
            id: field.id, text: "mrr >", at: 3, generation: field.generation)
        #expect(result8)
        #expect(state.model?.filter == filter && state.model?.projection.rows.map(\.key) == keys)
        #expect(state.fields.first { $0.kind == .filterQuery }?.error != nil)
        let result9 = state.activate(try control(state, .init(.filterMode, value: "blocks")), at: 4)
        #expect(result9)
        #expect(state.view?.filterMode == .blocks && state.model?.filter == filter)
        let result10 = state.activate(
            try control(state, .init(.filterMode, value: "bricks")), at: 5)
        #expect(result10)
        #expect(state.model?.filter == filter)
    }
    @Test func groupingMenuShowsEverySourceChoiceAndExactTotals() throws {
        var state = UILibraryDataGridState(kind: .basic)
        _ = prepare(&state)
        let result11 = state.activate(try control(state, .init(.groupBy)), at: 1)
        #expect(result11)
        var overlay = DisplayList(width: 1080, height: 1800)
        state.drawOverlays(viewport: Rect(0, 0, 1080, 1800), into: &overlay)
        let choices = overlay.hits.compactMap { state.view?.control(for: $0.value) }.filter {
            $0.kind == .groupBy && $0.choice
        }.map(\.value)
        #expect(choices == ["", "status", "plan", "country", "company"])
        let result12 = state.activate(
            try control(state, .init(.groupBy, value: "status", choice: true)), at: 2)
        #expect(result12)
        let summary = try #require(
            state.model?.projection.displayRows.compactMap { row -> UIDataGrid.GroupSummary? in
                if case .group(let group) = row { return group }
                return nil
            }.first)
        #expect(summary.value == "Active" && summary.rows.count == 7)
        #expect(summary.summary == "MRR €11,220 · Seats 334 · Avg €1,603")
        let result13 = state.activate(
            try control(state, .init(.groupToggle, value: "Active")), at: 3)
        #expect(result13)
        #expect(state.model?.projection.navigationKeys.isEmpty == true)
        let result14 = state.activate(
            try control(state, .init(.groupToggle, value: "Active")), at: 4)
        #expect(result14)
        #expect(state.model?.projection.navigationKeys.count == 7)
    }
    @Test func repeatedSearchCompositionAndWarmPreparationKeepProjectionCached() throws {
        var state = UILibraryDataGridState(kind: .basic)
        _ = prepare(&state)
        let field = try #require(state.fields.first { $0.kind == .search })
        let result15 = state.updateField(
            id: field.id, text: "日本", at: 1, isComposing: true, generation: field.generation)
        #expect(result15)
        #expect(state.model?.searchDraft == "")
        let result16 = !state.updateField(
            id: field.id, text: "stale", at: 1.1, generation: field.generation + 1)
        #expect(result16)
        let result17 = state.updateField(
            id: field.id, text: "rg -i -F lea", at: 2, generation: field.generation)
        #expect(result17)
        _ = prepare(&state, at: 2.2)
        #expect(
            state.model?.searchQuery == "rg -i -F lea"
                && state.model?.projection.rows.map(\.key) == [.number(12)])
        let queries = try #require(state.model?.queryBuildCount),
            projections = try #require(state.model?.projectionBuildCount),
            metrics = try #require(state.view?.metricRevision)
        let result18 = state.updateField(
            id: field.id, text: "rg -i -F lea", at: 3, generation: field.generation)
        #expect(result18)
        _ = prepare(&state, at: 3.2)
        #expect(
            state.model?.queryBuildCount == queries
                && state.model?.projectionBuildCount == projections
                && state.view?.metricRevision == metrics)
    }
    @Test func pointerSelectionKeyboardFocusAndGenerationAcknowledgmentAreReal() throws {
        var state = UILibraryDataGridState(kind: .basic)
        let body = prepare(&state)
        let first = try #require(state.model?.projection.rows.first),
            row = try #require(state.view?.layout?.rowRect(0)),
            checkbox = try control(state, .init(.rowCheckbox, row: first.key))
        let result19 = state.pointerDown(
            checkbox, x: row.x + 20, y: row.y + row.height / 2, in: body, at: 1)
        #expect(result19)
        let result20 = state.pointerUp(x: row.x + 20, y: row.y + row.height / 2, in: body, at: 2)
        #expect(result20)
        #expect(state.model?.selectedCount == 1 && !state.isCapturing)
        let cell = try control(state, .init(.cell, row: first.key, column: "name"))
        let result21 = state.key("ArrowDown", focused: cell, at: 3)
        #expect(result21)
        let target = try #require(state.view?.pendingFocusID)
        #expect(state.view?.focusedID != target)
        let result22 = state.acknowledgeFocus(id: target, at: 4)
        #expect(result22)
        #expect(state.view?.focusedID == target)
        let result23 = state.key("F2", focused: target, at: 5)
        #expect(result23)
        let field = try #require(state.fields.first { $0.kind == .cell })
        let result24 = state.cancelField(id: field.id, at: 6, generation: field.generation)
        #expect(result24)
        let result25 = state.key("Enter", focused: target, at: 7)
        #expect(result25)
        let result26 = !state.updateField(
            id: field.id, text: "obsolete", at: 8, generation: field.generation)
        #expect(result26)
    }
    @Test func mountedEditsPersistAcrossHiddenAndNarrowFramesAndNativeSuppression() throws {
        var state = UILibraryDataGridState(kind: .basic)
        _ = prepare(&state, width: 390)
        let row = try #require(state.model?.projection.rows.first),
            cell = try control(state, .init(.cell, row: row.key, column: "name"))
        let result27 = state.key("Enter", focused: cell, at: 1)
        #expect(result27)
        let field = try #require(state.fields.first { $0.kind == .cell }),
            needle = "BasicNativeDraft_unique"
        let result28 = state.updateField(
            id: field.id, text: needle, at: 2, generation: field.generation)
        #expect(result28)
        let body = prepare(&state, at: 3, width: 390)
        var gpu = DisplayList(width: 390, height: 1800), native = gpu
        state.draw(in: body, into: &gpu)
        state.draw(in: body, nativeInputs: [field.id], into: &native)
        #expect(try json(gpu.commands).contains(needle))
        #expect(try !json(native.commands).contains(needle))
        #expect(native.hits.contains { $0.value == field.id })
        let result29 = state.commitField(id: field.id, at: 4, generation: field.generation)
        #expect(result29)
        _ = prepare(&state, at: 5, width: 390, available: false)
        #expect(state.fields.isEmpty && !state.isCapturing && state.nextDeadline == nil)
        _ = prepare(&state, at: 6, width: 1080)
        #expect(state.model?.row(row.key)?.values["name"] == .text(needle))
        state.unmount(at: 7)
        let refused = state.activate(cell, at: 8)
        #expect(state.fields.isEmpty && !refused)
    }
    @Test func columnsPopupClippingScrollAndWarmSampledRenderingStayBounded() throws {
        for width in [240.0, 390, 1080] {
            var state = UILibraryDataGridState(kind: .basic)
            let body = prepare(&state, width: width)
            #expect(state.descriptionLines.count > 0 && state.height > 0)
            #expect(
                state.fields.allSatisfy {
                    $0.rect.width >= 0 && $0.rect.x >= 0
                        && $0.rect.x + $0.rect.width <= width + 0.01
                })
            let result30 = state.activate(try control(state, .init(.columns)), at: 1)
            #expect(result30)
            #expect(
                state.overlayPanels.allSatisfy {
                    Rect(0, 0, width, 1800).contains($0, tolerance: 0.01)
                })
            let result31 = state.activate(
                try control(state, .init(.columnShow, column: "seats")), at: 2)
            #expect(result31)
            #expect(state.model?.hiddenColumns.contains("seats") == true)
            state.dismissOverlays(at: 3)
            let layout = try #require(state.view?.layout),
                queries = try #require(state.model?.queryBuildCount)
            let result = state.scrollResult(
                by: 9000, horizontal: 9000, x: layout.rowsViewport.x + 10,
                y: layout.rowsViewport.y + 10, at: 4)
            #expect(abs(result.consumedHorizontal + result.remainderHorizontal - 9000) < 1e-8)
            #expect(abs(result.consumedVertical + result.remainderVertical - 9000) < 1e-8)
            _ = prepare(&state, at: 5, width: width)
            #expect(
                state.model?.queryBuildCount == queries
                    && (state.view?.preparedRowCount ?? 100) < 20)
            var list = DisplayList(width: width, height: 1800)
            state.draw(in: body, into: &list)
            #expect(UIDrawingLayer.inspect(list.commands) != nil)
            let cold = try json(list.commands), metrics = state.view?.metricRevision,
                cells = state.view?.cellMetricBuildCount
            let warmBody = prepare(&state, at: 6, width: width)
            var warm = DisplayList(width: width, height: 1800)
            state.draw(in: warmBody, into: &warm)
            #expect(try cold == json(warm.commands))
            #expect(
                state.view?.metricRevision == metrics && state.view?.cellMetricBuildCount == cells)
        }
    }
    @Test func rootRoutesBasicExportAndUndoWithoutMutatingOtherOwners() throws {
        var ports = UILibraryDataPortsState()
        let viewport = Rect(0, 0, 1080, 1800)
        ports.measure(
            .init(
                fullWidth: 1080,
                viewport: viewport))
        let body = Rect(0, 0, 1080, try #require(ports.heights[164]))
        ports.prepare(
            .init(
                bodies: [164: body],
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        #expect(
            ports.grid50k.view == nil && ports.gridServer.view == nil
                && UILibraryDataPortsState.owns("data.gridBasic.search"))
        let untouched = ports, first = try #require(ports.gridBasic.model?.projection.rows.first)
        let result32 = ports.activate(
            try control(ports.gridBasic, .init(.rowCheckbox, row: first.key)), at: 1)
        #expect(result32)
        _ = ports.takeEffects()
        let result33 = ports.activate(try control(ports.gridBasic, .init(.export)), at: 2)
        #expect(result33)
        let effects = ports.takeEffects(),
            request = try #require(
                effects.compactMap { effect -> UIDataGrid.ExportRequest? in
                    if case .gridBasic(.model(.export(let request))) = effect { return request }
                    return nil
                }.first)
        #expect(
            request.rows.map(\.key) == [first.key] && request.unloadedCount == 0
                && request.csv.hasPrefix("\u{feff}"))
        #expect(
            !effects.contains {
                if case .gridBasic(.model(.toast)) = $0 { return true }
                return false
            })
        let result34 = !ports.gridBasic.acknowledgeExport(
            generation: request.generation + 1, success: true, at: 3)
        #expect(result34)
        let result35 = ports.gridBasic.acknowledgeExport(
            generation: request.generation, success: true, at: 4)
        #expect(result35)
        let result36 = ports.activate(try control(ports.gridBasic, .init(.delete)), at: 5)
        #expect(result36)
        let deleted = ports.takeEffects(),
            generation = try #require(
                deleted.compactMap { effect -> UInt64? in
                    if case .gridBasic(.model(.toast(let toast))) = effect {
                        return toast.undoGeneration
                    }
                    return nil
                }.first)
        #expect(
            ports.gridBasic.model?.rows.count == 35 && untouched.gridBasic.model?.rows.count == 36)
        ports.prepare(
            .init(
                bodies: [164: body],
                viewport: viewport,
                at: 5.3,
                reducedMotion: true))
        var list = DisplayList(width: 1080, height: 1800)
        ports.drawOverlays(viewport: viewport, into: &list)
        let undo = try #require(
            list.hits.first {
                $0.value.hasPrefix("data.toast.action.")
                    && $0.accessibility.label?.contains("Undo") == true
            })
        let result37 = ports.activate(undo.value, at: 6)
        #expect(result37)
        #expect(ports.gridBasic.model?.rows.count == 36)
        let result38 = !ports.gridBasic.undoDelete(generation: generation, at: 7)
        #expect(result38)
        #expect(ports.grid50k.view == nil && ports.gridServer.view == nil)
    }
}
