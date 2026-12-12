import Foundation
import Testing
@testable import OneShotUI
@testable import StingRender
@testable import OneShotUICatalogSupport

struct DataGridGalleryTests {
    private func prepare(
        _ state: inout UILibraryDataGridState, at time: Double, width: Double = 1080,
        available: Bool = true
    ) {
        let h = state.measure(width: width, viewportWidth: width)
        state.prepare(
            in: Rect(0, 0, width, h), viewport: Rect(0, 0, width, 1800), at: time,
            available: available, reducedMotion: true)
    }
    @Test func geometryOnlyMeasurementAndOffscreenPreparationNeverMountLargeFixtures() {
        for kind in [UILibraryDataGridState.Kind.large, .server] {
            var state = UILibraryDataGridState(kind: kind)
            let h = state.measure(width: 390, viewportWidth: 390)
            #expect(h > 440 && state.model == nil && state.provider == nil && state.fields.isEmpty)
            state.prepare(in: Rect(0, 10000, 390, h), viewport: Rect(0, 0, 390, 900), at: 1)
            #expect(state.model == nil && state.provider == nil && state.nextDeadline == nil)
        }
    }
    @Test func deferredLargeGridUsesCurrentGeometryAndRejectsLateInstallation() throws {
        var state = UILibraryDataGridState(kind: .large, deferLargeGrid: true)
        prepare(&state, at: 1, width: 390, available: false)
        #expect(state.largeGridPreparation == nil)
        prepare(&state, at: 2, width: 390)
        let build = try #require(state.largeGridPreparation)
        #expect(state.view == nil)
        let view = build()
        prepare(&state, at: 3, width: 810)
        var closed = state
        closed.unmount(at: 4)
        let lateInstall = closed.installLargeGrid(view, at: 5)
        let installed = state.installLargeGrid(view, at: 4)
        #expect(!lateInstall && installed)
        #expect(state.view?.layout?.grid.width == 810 && state.model?.rows.count == 50_000)
        let duplicate = state.installLargeGrid(view, at: 5)
        #expect(!duplicate)
    }
    @Test func largeFixtureMountsExactSourceSettingsAndWarmScrollStaysBounded() throws {
        var state = UILibraryDataGridState()
        prepare(&state, at: 1, width: 390)
        let model = try #require(state.model), view = try #require(state.view),
            grid = try #require(view.layout).grid
        #expect(
            model.rows.count == 50000 && model.pin(for: "id") == .left
                && model.pin(for: "name") == .left && model.pin(for: "mrr") == .right)
        #expect(model.hiddenColumns.contains("seats") && !state.caption.contains("DOM"))
        let result = state.scrollResult(by: 950000, x: grid.x + 120, y: grid.y + 80, at: 2)
        #expect(
            result.handled && state.view!.preparedRowCount <= 27
                && state.view!.preparedCellCount <= 27 * 8)
        let builds = state.model!.queryBuildCount, metrics = state.view!.metricRevision
        prepare(&state, at: 3, width: 390)
        #expect(state.model!.queryBuildCount == builds && state.view!.metricRevision == metrics)
    }
    @Test func serverDeadlineUsesVisibleMountClockAndFailureRetryRetainPriorRows() throws {
        var state = UILibraryDataGridState(kind: .server)
        prepare(&state, at: 100)
        #expect(
            state.model?.loading == true && state.provider?.trips == 1
                && state.model?.rows.isEmpty == true)
        let first = try #require(state.provider?.nextDeadline)
        #expect(first > 100)
        prepare(&state, at: first)
        let original = try #require(state.model?.rows)
        #expect(original.count == 50 && state.model?.projection.total == 12000)
        let fail = state.activate(state.id + ".provider.fail", at: first + 1)
        #expect(fail && state.provider?.trips == 1)
        let next = state.activate(state.view!.id(for: .init(.nextPage)), at: first + 2)
        #expect(next && state.provider?.trips == 2)
        let failedDeadline = try #require(state.provider?.nextDeadline)
        prepare(&state, at: failedDeadline)
        #expect(state.model?.rows == original && state.model?.error?.hasPrefix("503") == true)
        let retry = state.activate(state.view!.id(for: .init(.retry)), at: failedDeadline + 1)
        #expect(retry && state.provider?.fail == false)
        prepare(&state, at: try #require(state.provider?.nextDeadline))
        #expect(
            state.model?.error == nil && state.model?.page == 1 && state.model?.rows.count == 50)
    }
    @Test func serverControlledEditsDoNotInventProviderPersistence() throws {
        var state = UILibraryDataGridState(kind: .server)
        prepare(&state, at: 0)
        prepare(&state, at: try #require(state.provider?.nextDeadline))
        let row = try #require(state.model?.rows.first),
            key = state.view!.id(for: .init(.cell, row: row.key, column: "name")),
            began = state.key("Enter", focused: key, at: 1)
        #expect(began)
        let field = try #require(state.fields.first { $0.kind == .cell }),
            update = state.updateField(
                id: field.id, text: "provider-must-not-save", at: 2, generation: field.generation),
            commit = state.commitField(id: field.id, at: 3, generation: field.generation)
        #expect(update && commit && state.model?.row(row.key)?.values["name"] == row.values["name"])
    }
    @Test func temporaryAvailabilityPreservesProviderWhileUnmountCancelsIt() throws {
        var state = UILibraryDataGridState(kind: .server)
        prepare(&state, at: 10)
        let deadline = try #require(state.provider?.nextDeadline)
        prepare(&state, at: deadline, available: false)
        #expect(
            state.model?.rows.count == 50 && state.fields.isEmpty
                && state.provider?.activeRequest == nil)
        prepare(&state, at: deadline + 1)
        let mode = state.activate(state.id + ".provider.infinite", at: deadline + 2)
        #expect(
            mode && state.model?.infinite == true
                && state.provider?.activeRequest?.query.limit == 100)
        state.unmount(at: deadline + 2.1)
        #expect(state.nextDeadline == nil && state.fields.isEmpty && !state.isCapturing)
        let refused = state.activate(state.id + ".provider.pages", at: deadline + 3)
        #expect(!refused)
    }
    @Test func exportHasNoSuccessUntilGenuineGenerationAcknowledgment() throws {
        var state = UILibraryDataGridState()
        prepare(&state, at: 0)
        var model = try #require(state.model)
        model.toggleRow(.number(1), on: true)
        state.synchronize(model: model, at: 1)
        _ = state.takeEffects()
        let requested = state.activate(state.view!.id(for: .init(.export)), at: 2),
            effects = state.takeEffects()
        #expect(
            requested
                && !effects.contains {
                    if case .model(.toast) = $0 { return true }
                    return false
                })
        let request = try #require(
            effects.compactMap { effect -> UIDataGrid.ExportRequest? in
                if case .model(.export(let request)) = effect { return request }
                return nil
            }.first)
        let
            stale = state.acknowledgeExport(
                generation: request.generation + 1, success: true, at: 3),
            ok = state.acknowledgeExport(generation: request.generation, success: true, at: 4)
        #expect(!stale && ok)
        let result = state.takeEffects()
        #expect(
            result.contains {
                if case .model(.toast(let toast)) = $0 { return toast.title == "Exported 1 row" }
                return false
            })
    }
    @Test func narrowCaptionAndAllPreparedFieldsFitMeasuredCard() throws {
        var state = UILibraryDataGridState()
        prepare(&state, at: 0, width: 390)
        let view = try #require(state.view)
        #expect(
            state.descriptionLines.count > 1
                && view.bounds.y >= 44 + Double(state.descriptionLines.count) * 16 + 16)
        #expect(view.bounds.y + view.height + 20 <= state.height + 0.01)
        #expect(
            state.fields.allSatisfy {
                $0.rect.width >= 0 && $0.rect.height >= 0 && $0.rect.x >= 0
                    && $0.rect.x + $0.rect.width <= 390.01
            })
        var list = DisplayList(width: 390, height: 1800)
        state.draw(in: Rect(0, 0, 390, state.height), into: &list)
        let data = try JSONEncoder().encode(list.commands)
        #expect(!data.isEmpty)
    }
}
