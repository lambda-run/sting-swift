import Foundation
import CoreGraphics
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum DataPose: String, CaseIterable {
        case grid = "grid-default"
        case middle = "grid-middle"
        case end = "grid-end"
        case horizontal = "grid-horizontal-pins"
        case columns = "grid-columns"
        case groups = "grid-grouped"
        case collapsed = "grid-groups-collapsed"
        case nested = "grid-text-nested"
        case invalid = "grid-text-invalid"
        case blocks = "grid-filter-blocks"
        case search = "grid-rg-search"
        case searchError = "grid-rg-error"
        case editError = "grid-edit-error"
        case edited = "grid-edit-success"
        case undo = "grid-selection-delete-undo"
        case loading = "server-loading"
        case loaded = "server-loaded"
        case next = "server-next-loading"
        case failure = "server-failure"
        case retry = "server-retry"
        case infinite = "server-infinite"
        case serverSearch = "server-search"
        case all = "server-all-matching"
        case binary = "binary-map"
        case classes = "binary-class-zoom"
        case strings = "binary-strings"
        case sections = "binary-sections"
        case entropy = "binary-entropy-selection"
        case hex = "binary-hex-edits-inspector"
        case hexSearch = "binary-hex-search"
        case goTo = "binary-go-to"
        case copy = "binary-copy-intent"
        var card: Int {
            switch self {
            case .loading, .loaded, .next, .failure, .retry, .infinite, .serverSearch, .all:
                return 149
            case .binary, .classes, .strings, .sections, .entropy, .hex, .hexSearch, .goTo, .copy:
                return 150
            default: return 148
            }
        }
        var prefix: String {
            card == 148 ? "data.grid50k." : card == 149 ? "data.gridServer." : "code.binary."
        }
        var reduced: Bool { self != .edited }
    }
    private struct DataFailure: Error, CustomStringConvertible { let description: String }
    private struct DataAction: Codable { let time: Double, kind, target: String, accepted: Bool }
    private struct DataWheel: Codable {
        let vertical, horizontal, consumedVertical, consumedHorizontal, remainderVertical,
            remainderHorizontal: Double
    }
    private struct DataHit: Codable { let id, label: String, rect: Rect, onlyAX, hidden: Bool }
    private struct DataEvidence: Codable {
        let file, pose, theme: String, cardIndex, width, height, rootCommands, targetCommands,
            nestedCommands, preparedRows, preparedCells, clipDepth: Int
        let time, scroll: Double, card, body, viewport: Rect, sharedHeights: [Int: Double],
            states: [String: String], numbers: [String: Double], flags: [String: Bool],
            actions: [DataAction], effects: [String], wheels: [DataWheel], hits: [DataHit]
        let finiteNestedCommands, balancedNestedClips, sharedHeightSnapshot,
            targetFullyVisible: Bool
    }
    private struct DataLargeProof: Codable {
        let bytes, sections, entropyWindows, mapCells, preparedRows, lastPreparedOffset: Int,
            logicalTop, physicalExtent: Double, firstHeader, thirdCopyZeroBlob, tailVisible,
            immutableSource: Bool, scope: String
    }
    private struct DataProof: Codable {
        let sourceCommit, rendering, inputScope, clock, regexScope: String, catalogComponentCount,
            poseCount, expectedPNGCount, actualPNGCount: Int, themes: [String], widths: [Int],
            coverageCards: [Int], large: DataLargeProof, outputs: [DataEvidence]
    }
    private struct DataHistory {
        var time = 0.0, actions: [DataAction] = [], effects: [String] = [],
            wheels: [DataWheel] = [], undo: UInt64?, deleteCount = 0, copyRequests = 0,
            exportRequests = 0, initialQueryBuilds: UInt64?, captureIntent = false,
            editorRejected = false, clipboardText: String?
    }

    @MainActor static func renderDataPorts(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let proofURL = output.appendingPathComponent("proof.json")
        if FileManager.default.fileExists(atPath: proofURL.path) {
            try FileManager.default.removeItem(at: proofURL)
        }
        guard UILibrary.componentCount > 150, DataPose.allCases.count == 32 else {
            throw DataFailure(
                description: "Expected catalog cards through data index150 and32 data poses")
        }
        let large = try dataLargeFixtureProof(), themes: [ColorTheme] = [.sting, .light, .glass],
            widths = [390.0, 1280.0]
        var evidence: [DataEvidence] = [], failures: [String] = []
        for theme in themes {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in widths {
                for pose in DataPose.allCases {
                    if theme == .glass && pose != .columns { continue }
                    do {
                        var state = UILibraryState(), history = DataHistory(), height = 1500.0
                        state.themeLabel = theme.title
                        state.dataPorts.binary.setPalette(
                            UIBinaryPalette(resolveInk: {
                                palette.resolve($0, reduceTransparency: false)
                            }), at: 0)
                        prepareDataBackground(&state, width: width, height: height)
                        var scroll = placeData(
                            &state, width: width, height: &height, pose: pose, at: 0)
                        try drainData(&state, history: &history)
                        try configureDataPose(
                            pose, state: &state, history: &history, width: width, height: &height,
                            scroll: &scroll)
                        scroll = placeData(
                            &state, width: width, height: &height, pose: pose, at: history.time)
                        try drainData(&state, history: &history)
                        try withDataHeights(state: state, at: history.time) {
                            let viewport = dataViewport(width: width, height: height),
                                card = UILibrary.card(pose.card, width: width, scroll: scroll)
                            guard
                                let body = UILibrary.dataPortBodies(width: width, scroll: scroll)[
                                    pose.card], viewport.contains(card, tolerance: 0.01)
                            else {
                                throw DataFailure(
                                    description: pose.rawValue + ": target card not fully visible")
                            }
                            for index in 148...150 {
                                guard let expected = state.dataPorts.heights[index], expected > 0,
                                    abs(
                                        UILibrary.card(index, width: width, scroll: scroll).height
                                            - expected) < 1e-6
                                else {
                                    throw DataFailure(
                                        description: "Shared data height mismatch at\(index)")
                                }
                            }
                            try assertDataPose(pose, state: state, history: history)
                            var presentation = UILibraryPresentation()
                            presentation.time = history.time
                            presentation.hintTime = history.time
                            presentation.reduceMotion = pose.reduced
                            let list = UILibrary.draw(
                                state: state, width: width, height: height, scroll: scroll,
                                nativeField: false, presentation: presentation)
                            var target = DisplayList(width: width, height: height)
                            state.dataPorts.draw(pose.card, in: body, into: &target)
                            state.dataPorts.drawOverlays(viewport: viewport, into: &target)
                            let inspection = try inspectDataCommands(list.commands)
                            _ = try inspectDataCommands(target.commands)
                            if theme == .glass {
                                guard renderer.backdropBlurRadius > 0,
                                    target.commands.contains(where: {
                                        if case .backdrop = $0 { return true }
                                        return false
                                    })
                                else {
                                    throw DataFailure(
                                        description:
                                            "Glass grid popup has no active backdrop material")
                                }
                            }
                            let hits = list.hits.filter { $0.value.hasPrefix(pose.prefix) }
                            guard !hits.isEmpty,
                                hits.allSatisfy({
                                    [$0.rect.x, $0.rect.y, $0.rect.width, $0.rect.height]
                                        .allSatisfy(\.isFinite)
                                }),
                                hits.allSatisfy({
                                    $0.accessibilityOnly == true || $0.accessibilityHidden == true
                                        || viewport.contains($0.rect, tolerance: 0.01)
                                })
                            else {
                                throw DataFailure(
                                    description: pose.rawValue
                                        + ": missing/nonfinite/unclipped hit metadata")
                            }
                            if pose.card != 150 {
                                guard
                                    let view =
                                        (pose.card == 148
                                        ? state.dataPorts.grid50k : state.dataPorts.gridServer)
                                        .view, let layout = view.layout
                                else { throw DataFailure(description: "Grid not prepared") }
                                let virtualLimit = Int(ceil(layout.rowsViewport.height / 38)) + 15,
                                    count = view.model.projection.displayRows.count,
                                    limit =
                                        view.model.infinite || count > 100 ? virtualLimit : count
                                guard view.preparedRowCount <= limit,
                                    view.preparedCellCount <= max(1, view.preparedRowCount)
                                        * view.model.visibleColumns.count,
                                    target.commands.count < 6000
                                else {
                                    throw DataFailure(
                                        description:
                                            "\(pose.rawValue): grid budget rows=\(view.preparedRowCount)/\(limit), cells=\(view.preparedCellCount), commands=\(target.commands.count)"
                                    )
                                }
                            }
                            let filename = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                            renderer.commands = list.commands
                            let
                                image = try renderer.image(
                                    size: CGSize(width: width, height: height), scale: 1),
                                url = output.appendingPathComponent(filename)
                            try writeDataPNG(image, to: url)
                            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                                let saved = CGImageSourceCreateImageAtIndex(source, 0, nil),
                                saved.width == Int(width), saved.height == Int(height)
                            else {
                                throw DataFailure(description: "Saved data PNG dimensions disagree")
                            }
                            evidence.append(
                                dataEvidence(
                                    pose, state: state, history: history, file: filename,
                                    theme: theme.rawValue, width: saved.width, height: saved.height,
                                    scroll: scroll, card: card, body: body, viewport: viewport,
                                    list: list, target: target, hits: hits, inspection: inspection))
                        }
                    } catch {
                        failures.append(
                            "\(pose.rawValue) / \(theme.rawValue) / \(Int(width)): \(error)")
                    }
                }
            }
        }
        if !failures.isEmpty {
            let report: [String: Any] = [
                "status": "failed", "desktopExecution": false, "failures": failures,
                "successfulOutputs": evidence.map(\.file),
            ]
            let data = try JSONSerialization.data(
                withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: output.appendingPathComponent("data-ports-failures.json"))
            throw DataFailure(description: failures.joined(separator: "; "))
        }
        let
            files = try FileManager.default.contentsOfDirectory(
                at: output, includingPropertiesForKeys: nil
            ).filter { $0.pathExtension.lowercased() == "png" },
            expected = (32 * 2 + 1) * widths.count
        guard files.count == expected, evidence.count == expected,
            Set(files.map(\.lastPathComponent)) == Set(evidence.map(\.file)),
            Set(evidence.map(\.cardIndex)) == Set(148...150)
        else {
            throw DataFailure(description: "Actual data PNG set differs from130 expected outputs")
        }
        let proof = DataProof(
            sourceCommit: "83a885a0c3893547752ca8f33aea8c3add2ede92",
            rendering:
                "Actual UILibrary.draw, shared154-card height snapshot and production private-texture MetalRenderer.image; adaptive height contains each actual target card. No image upload acknowledgments are invented; binary uses native commands.",
            inputScope:
                "Typed pure actions, fields, gestures and effects only. Native focus remains pending intent; clipboard and CSV requests are recorded without system clipboard/files/panels. No app/window/OS input/cursor/desktop verification.",
            clock:
                "Sparse injected monotonic seconds; source150ms search/250–650ms local provider/160ms binary search deadlines, no per-pose frame polling or new timers",
            regexScope:
                "Native ICU with source rg limits/smart-case/risk guard. Deterministic renderer has no elapsed budget clock; injected-budget behavior is CPU-tested separately. Single regex calls are not interruptible.",
            catalogComponentCount: UILibrary.componentCount, poseCount: 32,
            expectedPNGCount: expected, actualPNGCount: files.count, themes: themes.map(\.rawValue),
            widths: widths.map(Int.init), coverageCards: [148, 149, 150], large: large,
            outputs: evidence)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(proof).write(
            to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Exported \(files.count) actual data PNGs from32 poses; one100MiB pure recipe/tail proof. No desktop APIs used."
        )
    }
    private static func dataViewport(width: Double, height: Double) -> Rect {
        Rect(0, UILibrary.contentTop - 8, width, max(0, height - UILibrary.contentTop + 8))
    }
    private static func withDataHeights<T>(
        state: UILibraryState, at time: Double, perform: () throws -> T
    ) rethrows -> T {
        try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: time)) {
            try UILibrary.withUpgradeHeight(UILibrary.upgradePromptCardHeight(state: state)) {
                try UILibrary.withNavigationHeights(state: state) {
                    try UILibrary.withComponentHeights(state: state, perform: perform)
                }
            }
        }
    }
    private static func prepareDataBackground(
        _ state: inout UILibraryState, width: Double, height: Double
    ) {
        let viewport = dataViewport(width: width, height: height),
            full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(147, width: width).width - 40)
        state.tagsOverTime.prepare(width: full, at: 0, visible: false, reducedMotion: true)
        state.upgradePrompt.prepare(width: max(0, UILibrary.card(112, width: width).width - 40))
        state.upgradePrompt.advance(at: 0, visible: false, reducedMotion: true)
        state.advancedTabs.prepare(
            width: column, viewportWidth: width, at: 0, visible: false, reducedMotion: true)
        state.toolbar.prepare(width: column)
        state.toolbar.advance(at: 0, visible: false, reducedMotion: true)
        state.linksAsButtons.prepare(width: column)
        state.linksAsButtons.advance(at: 0, visible: false, reducedMotion: true)
        state.asyncOptions.prepare(
            width: full, viewportWidth: width, viewportHeight: viewport.height, at: 0,
            comboVisible: false, multipleVisible: false, reducedMotion: true)
        state.emojiPicker.advance(at: 0, visible: false, reducedMotion: true)
        state.emojiPicker.prepare(width: column, viewportHeight: viewport.height)
        state.datePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        state.diagramPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        state.collaborationPorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport))
        state.overlayPorts.measure(
            .init(
                fullWidth: column,
                viewport: viewport))
        state.pagePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport))
        state.mapRunPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport))
        state.layoutPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport))
        state.mediaPorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport))
    }
    @discardableResult private static func placeData(
        _ state: inout UILibraryState, width: Double, height: inout Double, pose: DataPose,
        at time: Double
    ) -> Double {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
        var scroll = 0.0
        for _ in 0..<4 {
            let before = state.dataPorts.heights
            state.dataPorts.measure(
                .init(
                    fullWidth: full,
                    viewport: dataViewport(width: width, height: height)))
            height = min(
                10_000,
                max(
                    height,
                    ceil((state.dataPorts.heights[pose.card] ?? 0) + UILibrary.contentTop + 32)))
            scroll = withDataHeights(state: state, at: time) {
                let target = UILibrary.navigationScrollTarget(
                    pose.card, width: width, height: height)
                state.dataPorts.prepare(
                    .init(
                        bodies: UILibrary.dataPortBodies(width: width, scroll: target),
                        viewport: dataViewport(width: width, height: height),
                        at: time,
                        reducedMotion: pose.reduced))
                return target
            }
            if before == state.dataPorts.heights { break }
        }
        return scroll
    }
    private static func dataRequire(_ value: Bool, _ description: String) throws {
        guard value else { throw DataFailure(description: description) }
    }
    private static func grid(_ state: UILibraryState, server: Bool = false)
        -> UILibraryDataGridState
    { server ? state.dataPorts.gridServer : state.dataPorts.grid50k }
    private static func dataAct(
        _ control: UIDataGridView.Control, server: Bool = false, state: inout UILibraryState,
        history: inout DataHistory, at time: Double
    ) throws {
        guard let view = grid(state, server: server).view else {
            throw DataFailure(description: "Missing grid for action")
        }
        let id = view.id(for: control), accepted = state.dataPorts.activate(id, at: time)
        history.time = time
        history.actions.append(.init(time: time, kind: "activate", target: id, accepted: accepted))
        try dataRequire(accepted, "Rejected grid action " + id)
        try drainData(&state, history: &history)
    }
    private static func dataText(
        _ kind: UIDataGridView.Field.Kind, text: String, server: Bool = false,
        state: inout UILibraryState, history: inout DataHistory, at time: Double
    ) throws {
        guard let field = grid(state, server: server).fields.first(where: { $0.kind == kind })
        else { throw DataFailure(description: "Missing native-intent field \(kind)") }
        let accepted: Bool
        if server {
            accepted = state.dataPorts.gridServer.updateField(
                id: field.id, text: text, at: time, generation: field.generation)
        } else {
            accepted = state.dataPorts.grid50k.updateField(
                id: field.id, text: text, at: time, generation: field.generation)
        }
        history.time = time
        history.actions.append(
            .init(
                time: time, kind: "typed-field", target: field.id + " = " + text, accepted: accepted
            ))
        try dataRequire(accepted, "Rejected field draft")
        try drainData(&state, history: &history)
    }
    private static func dataStep(
        _ time: Double, _ pose: DataPose, state: inout UILibraryState, history: inout DataHistory,
        width: Double, height: inout Double, scroll: inout Double
    ) throws {
        history.time = time
        scroll = placeData(&state, width: width, height: &height, pose: pose, at: time)
        try drainData(&state, history: &history)
    }
    private static func configureDataPose(
        _ pose: DataPose, state: inout UILibraryState, history: inout DataHistory, width: Double,
        height: inout Double, scroll: inout Double
    ) throws {
        if pose.card == 149 {
            try dataStep(
                pose == .loading ? 0.1 : 0.3, pose, state: &state, history: &history, width: width,
                height: &height, scroll: &scroll)
            if [.next, .failure, .retry].contains(pose) {
                if pose != .next {
                    let accepted = state.dataPorts.activate(
                        "data.gridServer.provider.fail", at: 0.31)
                    try dataRequire(accepted, "Fail toggle")
                    history.actions.append(
                        .init(
                            time: 0.31, kind: "activate",
                            target: "Fail requests (no immediate request)", accepted: accepted))
                }
                try dataAct(
                    .init(.nextPage), server: true, state: &state, history: &history, at: 0.32)
                if pose != .next {
                    try dataStep(
                        0.8, pose, state: &state, history: &history, width: width, height: &height,
                        scroll: &scroll)
                }
                if pose == .retry {
                    try dataAct(
                        .init(.retry), server: true, state: &state, history: &history, at: 0.81)
                }
            }
            if pose == .infinite {
                let accepted = state.dataPorts.activate(
                    "data.gridServer.provider.infinite", at: 0.31)
                try dataRequire(accepted, "Infinite mode")
                history.actions.append(
                    .init(time: 0.31, kind: "activate", target: "Infinite100", accepted: accepted))
                try dataStep(
                    0.6, pose, state: &state, history: &history, width: width, height: &height,
                    scroll: &scroll)
                try dataScroll(
                    server: true, vertical: 100_000, horizontal: 0, state: &state,
                    history: &history, at: 0.61)
                try dataStep(
                    1.1, pose, state: &state, history: &history, width: width, height: &height,
                    scroll: &scroll)
            }
            if pose == .serverSearch {
                try dataText(
                    .search, text: "Meridian", server: true, state: &state, history: &history,
                    at: 0.31)
                try dataStep(
                    0.47, pose, state: &state, history: &history, width: width, height: &height,
                    scroll: &scroll)
                try dataStep(
                    1.2, pose, state: &state, history: &history, width: width, height: &height,
                    scroll: &scroll)
            }
            if pose == .all {
                try dataAct(
                    .init(.pageCheckbox), server: true, state: &state, history: &history, at: 0.31)
                try dataAct(
                    .init(.selectAll), server: true, state: &state, history: &history, at: 0.32)
            }
            return
        }
        if pose.card == 150 {
            try configureBinaryPose(pose, state: &state, history: &history)
            try dataStep(
                max(0.4, history.time), pose, state: &state, history: &history, width: width,
                height: &height, scroll: &scroll)
            return
        }
        history.initialQueryBuilds = state.dataPorts.grid50k.model?.queryBuildCount
        switch pose {
        case .middle:
            try dataScroll(
                vertical: 900_000, horizontal: 0, state: &state, history: &history, at: 0.1)
        case .end:
            try dataGridKey(
                "End", control: .init(.cell, row: .number(1), column: "id"), modifiers: .control,
                state: &state, history: &history, at: 0.1)
        case .horizontal:
            try dataScroll(
                vertical: 0, horizontal: 100_000, state: &state, history: &history, at: 0.1)
        case .columns: try dataAct(.init(.columns), state: &state, history: &history, at: 0.1)
        case .groups, .collapsed:
            try dataAct(.init(.groupBy), state: &state, history: &history, at: 0.1)
            try dataAct(
                .init(.groupBy, value: "status", choice: true), state: &state, history: &history,
                at: 0.11)
            if pose == .collapsed {
                try dataAct(.init(.groupsToggle), state: &state, history: &history, at: 0.12)
            }
        case .nested, .invalid, .blocks:
            try dataAct(
                .init(.filterMode, value: "text"), state: &state, history: &history, at: 0.1)
            try dataText(
                .filterQuery, text: "status is Active AND (mrr > 500 OR seats > 10)", state: &state,
                history: &history, at: 0.11)
            if pose == .invalid {
                try dataText(
                    .filterQuery, text: "status is Active AND mrr > 500 OR country is GB",
                    state: &state, history: &history, at: 0.12)
            }
            if pose == .blocks {
                try dataAct(
                    .init(.filterMode, value: "blocks"), state: &state, history: &history, at: 0.12)
            }
        case .search, .searchError:
            try dataText(
                .search, text: pose == .search ? "rg -i -w Alex" : "(a+)+", state: &state,
                history: &history, at: 0.1)
        case .editError, .edited:
            try dataGridKey(
                "End", control: .init(.cell, row: .number(1), column: "id"), state: &state,
                history: &history, at: 0.1)
            try dataGridKey(
                "Enter", control: .init(.cell, row: .number(1), column: "mrr"), state: &state,
                history: &history, at: 0.12)
            try dataText(
                .cell, text: pose == .editError ? "not a number" : "9999.25", state: &state,
                history: &history, at: 0.13)
            guard let field = state.dataPorts.grid50k.fields.first(where: { $0.kind == .cell })
            else { throw DataFailure(description: "Missing genuine cell-editor descriptor") }
            let accepted = state.dataPorts.grid50k.commitField(
                id: field.id, at: 0.14, generation: field.generation)
            history.editorRejected = !accepted
            history.actions.append(
                .init(time: 0.14, kind: "commit-field", target: field.id, accepted: accepted))
            try dataRequire(accepted == (pose == .edited), "Edit parse acceptance mismatch")
        case .undo:
            try dataAct(
                .init(.rowCheckbox, row: .number(1)), state: &state, history: &history, at: 0.1)
            try dataAct(
                .init(.rowCheckbox, row: .number(2)), state: &state, history: &history, at: 0.11)
            try dataRequire(state.dataPorts.grid50k.model?.selectedCount == 2, "Two selected rows")
            try dataAct(.init(.delete), state: &state, history: &history, at: 0.12)
            history.deleteCount = 2
            try dataRequire(
                state.dataPorts.grid50k.model?.rows.count == 49_998,
                "Delete must be observed before Undo")
            try dataStep(
                0.3, pose, state: &state, history: &history, width: width, height: &height,
                scroll: &scroll)
            var presentation = UILibraryPresentation()
            presentation.time = 0.3
            presentation.hintTime = 0.3
            presentation.reduceMotion = true
            let toastHit = withDataHeights(state: state, at: 0.3) {
                UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll, nativeField: false,
                    presentation: presentation
                ).hits.first { $0.value.hasPrefix("data.toast.action.") }
            }
            guard let toastHit else {
                throw DataFailure(description: "Visible source Undo toast action missing")
            }
            let accepted = state.dataPorts.activate(toastHit.value, at: 0.31)
            history.actions.append(
                .init(
                    time: 0.31, kind: "actual-toast-action-hit", target: toastHit.value,
                    accepted: accepted))
            try dataRequire(accepted, "Root Undo action rejected")
        default: break
        }
        try dataStep(
            0.4, pose, state: &state, history: &history, width: width, height: &height,
            scroll: &scroll)
    }
    private static func dataGridKey(
        _ key: String, control: UIDataGridView.Control, modifiers: UICompositeModifiers = [],
        state: inout UILibraryState, history: inout DataHistory, at time: Double
    ) throws {
        guard let view = state.dataPorts.grid50k.view else {
            throw DataFailure(description: "Missing grid keyboard owner")
        }
        let id = view.id(for: control),
            accepted = state.dataPorts.key(key, focused: id, at: time, modifiers: modifiers)
        history.time = time
        history.actions.append(
            .init(time: time, kind: "typed-key", target: key + " -> " + id, accepted: accepted))
        try dataRequire(accepted, "Grid key rejected: " + key)
        try drainData(&state, history: &history)
    }
    private static func dataScroll(
        server: Bool = false, vertical: Double, horizontal: Double, state: inout UILibraryState,
        history: inout DataHistory, at time: Double
    ) throws {
        guard let layout = grid(state, server: server).view?.layout else {
            throw DataFailure(description: "No prepared grid scroll geometry")
        }
        let x = layout.grid.x + layout.grid.width / 2,
            y = layout.rowsViewport.y + layout.rowsViewport.height / 2,
            result: UIDataGridView.ScrollResult
        if server {
            result = state.dataPorts.gridServer.scrollResult(
                by: vertical, horizontal: horizontal, x: x, y: y, at: time)
        } else {
            result = state.dataPorts.grid50k.scrollResult(
                by: vertical, horizontal: horizontal, x: x, y: y, at: time)
        }
        try dataRequire(result.handled, "Expected real grid scroll consumption")
        try dataRequire(
            abs(vertical - result.consumedVertical - result.remainderVertical) < 1e-6
                && abs(horizontal - result.consumedHorizontal - result.remainderHorizontal) < 1e-6,
            "Scroll remainder conservation")
        history.time = time
        history.wheels.append(
            .init(
                vertical: vertical, horizontal: horizontal,
                consumedVertical: result.consumedVertical,
                consumedHorizontal: result.consumedHorizontal,
                remainderVertical: result.remainderVertical,
                remainderHorizontal: result.remainderHorizontal))
        try drainData(&state, history: &history)
    }
    private static func configureBinaryPose(
        _ pose: DataPose, state: inout UILibraryState, history: inout DataHistory
    ) throws {
        func record(_ target: String, _ accepted: Bool) throws {
            history.actions.append(
                .init(time: history.time, kind: "typed-binary", target: target, accepted: accepted))
            try dataRequire(accepted, "Binary action rejected: " + target)
        }
        history.time = 0.1
        switch pose {
        case .classes:
            let mode = state.dataPorts.activate("code.binary.map.mode.class", at: 0.1)
            try record("map byte classes", mode)
            let zoom = state.dataPorts.activate("code.binary.map.in", at: 0.11)
            history.time = 0.11
            try record("map zoom4x", zoom)
        case .strings:
            let accepted = state.dataPorts.activate("code.binary.map.mode.strings", at: 0.1)
            try record("map strings", accepted)
        case .sections:
            let accepted = state.dataPorts.activate("code.binary.map.mode.sections", at: 0.1)
            try record("map sections", accepted)
            let selected = state.dataPorts.activate("code.binary.section.4", at: 0.11)
            history.time = 0.11
            try record("shared .lzdata selection", selected)
        case .entropy:
            if state.dataPorts.binary.model.layout?.tabbed == true {
                let tab = state.dataPorts.activate("code.binary.tab.entropy", at: 0.1)
                try record("entropy tab", tab)
            }
            guard let plot = state.dataPorts.binary.model.strip.layout?.plot, plot.width > 0,
                plot.height > 0
            else { throw DataFailure(description: "Entropy plot geometry missing") }
            let x = plot.x + plot.width / 2, y = plot.y + plot.height * 0.64
            let down = state.dataPorts.binary.pointerDown(
                "code.binary.entropy.surface", x: x, y: y, at: 0.11)
            history.time = 0.11
            try record("entropy drag begin", down)
            let moved = state.dataPorts.binary.pointerMove(
                x: x, y: y + plot.height * 0.08, at: 0.12)
            try dataRequire(moved, "Entropy drag move")
            state.dataPorts.binary.pointerUp(x: x, y: y + plot.height * 0.08, at: 0.13)
            history.time = 0.13
            try drainData(&state, history: &history)
        case .hex, .hexSearch, .goTo, .copy:
            if state.dataPorts.binary.model.layout?.tabbed == true {
                let tab = state.dataPorts.activate("code.binary.tab.hex", at: 0.1)
                try record("hex tab", tab)
            }
            if pose == .hex {
                let accepted = state.dataPorts.binary.overwrite(
                    [(offset: 0x4000, value: 0x41), (offset: 0x4001, value: 0x42)], at: 0.11)
                history.time = 0.11
                try record("sparse overwrite AB", accepted)
                state.dataPorts.binary.goTo(0x4000, select: 8, at: 0.12)
                if state.dataPorts.binary.model.hex.layout?.inspectorShown != true {
                    let shown = state.dataPorts.activate("code.binary.hex.inspector", at: 0.13)
                    history.time = 0.13
                    try record("data inspector", shown)
                }
            }
            if pose == .hexSearch {
                state.dataPorts.binary.setQuery("7f 45 4c 46", mode: .hex, at: 0.11)
                history.actions.append(
                    .init(time: 0.11, kind: "typed-query", target: "ELF magic hex", accepted: true))
                let committed = state.dataPorts.binary.commitField(
                    "code.binary.hex.search", at: 0.12)
                history.time = 0.12
                try record("immediate source search commit", committed)
            }
            if pose == .goTo {
                guard
                    let field = state.dataPorts.binary.fields.first(where: {
                        $0.id == "code.binary.hex.goto"
                    })
                else { throw DataFailure(description: "Missing go-to field descriptor") }
                state.dataPorts.binary.updateField(
                    field.id, text: "#28672", generation: field.generation, at: 0.11)
                let accepted = state.dataPorts.binary.commitField("code.binary.hex.goto", at: 0.12)
                history.time = 0.12
                try record("decimal goto .lzdata", accepted)
                let offsets = state.dataPorts.activate("code.binary.hex.offsets", at: 0.13)
                history.time = 0.13
                try record("virtual address gutter", offsets)
            }
            if pose == .copy {
                state.dataPorts.binary.goTo(0, select: 4, at: 0.11)
                let accepted = state.dataPorts.key(
                    "c", focused: "code.binary.hex.grid", at: 0.12, modifiers: .command)
                history.time = 0.12
                try record("copy effect only; no clipboard write", accepted)
            }
        default: break
        }
        try drainData(&state, history: &history)
    }
    private static func drainData(_ state: inout UILibraryState, history: inout DataHistory) throws
    {
        for _ in 0..<12 {
            let effects = state.dataPorts.takeEffects()
            if effects.isEmpty { return }
            for effect in effects {
                switch effect {
                case .gridBasic(let effect), .grid50k(let effect), .gridServer(let effect):
                    switch effect {
                    case .focus(let request): history.effects.append("focus intent " + request.id)
                    case .capture(let value):
                        history.captureIntent = history.captureIntent || value
                        history.effects.append("capture \(value)")
                    case .announce(let text): history.effects.append("announce " + text)
                    case .reveal: history.effects.append("reveal intent")
                    case .model(let model):
                        switch model {
                        case .toast(let toast):
                            history.effects.append("toast " + toast.title)
                            if let generation = toast.undoGeneration { history.undo = generation }
                        case .rowsChanged(let rows):
                            history.effects.append("rowsChanged \(rows.count)")
                        case .selectionChanged(let selection):
                            history.effects.append(
                                "selection \(selection.mode.rawValue) \(selection.keys.count)")
                        case .export(let request):
                            history.exportRequests += 1
                            history.effects.append(
                                "CSV intent \(request.filename) \(request.rows.count) loaded; no save"
                            )
                        case .searchChanged(let query): history.effects.append("search " + query)
                        case .filterChanged: history.effects.append("filterChanged")
                        case .sortChanged: history.effects.append("sortChanged")
                        default: history.effects.append("grid model action")
                        }
                    }
                case .binary(let effect):
                    switch effect {
                    case .focus(let id, _): history.effects.append("focus intent " + id)
                    case .capturePointer(let value):
                        history.captureIntent = history.captureIntent || value
                        history.effects.append("binary capture \(value)")
                    case .clipboardWrite(let request):
                        history.copyRequests += 1
                        history.clipboardText = request.text
                        history.effects.append(
                            "clipboard intent \(request.byteCount) bytes; no system write or success acknowledgment"
                        )
                    case .change(let changes):
                        history.effects.append("effective sparse changes \(changes.count)")
                    case .prepareFixture:
                        throw DataFailure(
                            description: "Unplanned large fixture request inside PNG loop")
                    case .contextMenu(let menu):
                        history.effects.append("context menu intent \(menu.items.count) items")
                    case .announcement(let text): history.effects.append("binary announce " + text)
                    default: history.effects.append("binary cursor/selection/lifecycle action")
                    }
                }
            }
        }
        throw DataFailure(description: "Data effects did not converge")
    }
    private static func assertDataPose(
        _ pose: DataPose, state: UILibraryState, history: DataHistory
    ) throws {
        func require(_ condition: Bool, _ text: String) throws {
            try dataRequire(condition, pose.rawValue + ": " + text)
        }
        let wrapper = pose.card == 149 ? state.dataPorts.gridServer : state.dataPorts.grid50k,
            g = wrapper.model, v = wrapper.view, b = state.dataPorts.binary.model
        switch pose {
        case .grid:
            try require(
                g?.rows.count == 50_000 && g?.hiddenColumns.contains("seats") == true,
                "source50k fixture/Seats visibility missing")
        case .middle:
            try require(
                (v?.verticalScroll ?? 0) > 800_000
                    && g?.queryBuildCount == history.initialQueryBuilds,
                "middle scroll reran query or did not move")
        case .end:
            try require(
                v?.cursor?.row == .number(50_000)
                    && v?.layout?.visibleRows.contains(49_999) == true,
                "Ctrl+End did not prepare final keyed row")
        case .horizontal:
            try require(
                (v?.horizontalScroll ?? 0) > 0 && g?.queryBuildCount == history.initialQueryBuilds,
                "horizontal scroll/cache")
            if let layout = v?.layout {
                try require(layout.columns.first { $0.key == "id" }?.pin == .left, "first left pin")
                try require(
                    layout.narrow
                        ? layout.columns.allSatisfy { $0.key == "id" || $0.pin == nil }
                        : layout.columns.first { $0.key == "mrr" }?.pin == .right,
                    "responsive sticky pins")
            }
        case .columns: try require(!wrapper.overlayPanels.isEmpty, "Columns overlay missing")
        case .groups:
            try require(
                g?.groupBy == "status"
                    && g?.projection.displayRows.contains {
                        if case .group = $0 { return true }
                        return false
                    } == true, "formatted-value grouping missing")
        case .collapsed:
            try require(
                g?.closedGroups.count == 4 && g?.projection.navigationKeys.isEmpty == true,
                "closed group rows still in keyboard order")
        case .nested, .blocks:
            try require(
                g?.filter.children.count == 2 && g?.filter.children.last?.conditions.count == 2
                    && (g?.projection.total ?? 0) > 0 && (g?.projection.total ?? 50_000) < 50_000,
                "nested AND/OR tree")
            if pose == .blocks { try require(v?.filterMode == .blocks, "Blocks mode missing") }
        case .invalid:
            try require(
                wrapper.fields.first { $0.kind == .filterQuery }?.error != nil
                    && g?.filter.children.last?.conditions.count == 2,
                "invalid draft lost last valid tree")
        case .search:
            try require(
                g?.searchQuery == "rg -i -w Alex" && (g?.projection.hits ?? 0) > 0
                    && (g?.projection.total ?? 50_000) < 50_000, "rg flag/smart-case search missing"
            )
        case .searchError:
            try require(
                g?.projection.searchError.isEmpty == false && g?.projection.rows.count == 50_000,
                "risky pattern error must preserve base rows")
        case .editError:
            try require(
                history.editorRejected && v?.editor?.error == "MRR needs a number"
                    && g?.row(.number(1))?.values["mrr"] == .number(8271),
                "rejected edit changed source or closed editor")
        case .edited:
            try require(
                !history.editorRejected && v?.editor == nil
                    && g?.row(.number(1))?.values["mrr"] == .number(9999.25),
                "finite fractional edit failed")
        case .undo:
            try require(
                history.deleteCount == 2 && history.undo != nil && g?.rows.count == 50_000
                    && g?.row(.number(1)) != nil && g?.row(.number(2)) != nil,
                "observed Delete/source toast Undo failed")
        case .loading:
            try require(
                g?.loading == true && g?.rows.isEmpty == true, "initial source skeleton not loading"
            )
        case .loaded:
            try require(
                g?.loading == false && g?.rows.count == 50 && g?.rowCount == 12_000,
                "first server page")
        case .next:
            try require(
                g?.loading == true && g?.rows.count == 50 && g?.page == 1
                    && wrapper.provider?.trips == 2,
                "next page must retain old response while loading")
        case .failure:
            try require(
                g?.loading == false && g?.error?.contains("503") == true && g?.rows.count == 50,
                "failure must retain old response")
        case .retry:
            try require(
                g?.loading == true && g?.error == nil && wrapper.provider?.fail == false
                    && wrapper.provider?.trips == 3, "Retry must clear captured failure and reload")
        case .infinite:
            try require(
                g?.infinite == true && g?.rows.count == 200
                    && Set(g?.rows.map(\.key) ?? []).count == 200, "first100 plus appended100")
        case .serverSearch:
            try require(
                g?.searchQuery == "Meridian" && g?.loading == false && (g?.rowCount ?? 0) > 0
                    && (g?.rowCount ?? 12_000) < 12_000
                    && g?.rows.allSatisfy { $0.values["company"] == .text("Meridian") } == true,
                "plain local API substring response")
        case .all:
            try require(
                g?.selection.mode == .exclude && g?.selection.keys.isEmpty == true
                    && g?.selectedCount == 12_000 && g?.selectedLoaded.count == 50,
                "all-matching selection must include unloaded rows")
        case .binary:
            try require(
                b.buffer.count == 0xB000 && b.cursor == 0x4000 && b.map.mode == .entropy,
                "source binary map defaults")
        case .classes:
            try require(
                b.map.mode == .class && b.map.zoom != nil && b.map.viewRange.count == 16_384,
                "byte classes/source4x zoom clamp")
        case .strings:
            try require(b.map.mode == .strings && !b.map.metrics.isEmpty, "strings projection")
        case .sections:
            try require(
                b.map.mode == .sections && b.selection == UILibraryBinaryFixture.sections[4].range
                    && b.cursor == 0x7000, "shared section cursor/selection")
        case .entropy:
            try require(
                b.selection != nil && (b.selection?.count ?? 0) > 512 && history.captureIntent,
                "entropy range/capture effects")
        case .hex:
            try require(
                b.hex.patch[0x4000] == 0x41 && b.hex.patch[0x4001] == 0x42
                    && b.buffer.byte(at: 0x4000) != 0x41 && b.hex.layout?.inspectorShown == true,
                "sparse edits/immutable original/data inspector")
        case .hexSearch:
            try require(
                b.hex.query == "7f 45 4c 46" && b.hex.matches.first == 0 && b.cursor == 0
                    && !b.hex.badQuery, "effective-byte hex search")
        case .goTo:
            try require(
                b.cursor == 0x7000 && b.hex.offsets == .virtualAddress,
                "decimal go-to/address gutter")
        case .copy:
            try require(
                history.copyRequests == 1 && history.clipboardText == "7F 45 4C 46"
                    && b.hex.copyNote == nil, "copy must remain intent without fake native success")
        }
        if pose.card == 150, let layout = b.hex.layout {
            try require(
                b.hex.preparedRows.count <= Int(ceil(layout.rows.height / max(1, layout.rowHeight)))
                    + 14, "Hex viewport preparation is unbounded")
        }
    }
    private static func inspectDataCommands(_ commands: [DrawCommand]) throws -> (
        commands: Int, depth: Int
    ) {
        _ = try JSONEncoder().encode(commands)
        guard let inspected = UIDrawingLayer.inspect(commands) else {
            throw DataFailure(description: "Invalid nested command tree")
        }
        var stack = [commands], maximum = 0
        while let items = stack.popLast() {
            var depth = 0
            for command in items {
                switch command {
                case .clip, .clipRounded:
                    depth += 1
                    maximum = max(maximum, depth)
                case .unclip:
                    depth -= 1
                    try dataRequire(depth >= 0, "Negative nested clip depth")
                case .layer(let layer):
                    try dataRequire(
                        layer.rasterPlan(scaleX: 1, scaleY: 1) != nil, "Nonfinite retained layer")
                    stack.append(layer.commands)
                default: break
                }
            }
            try dataRequire(depth == 0, "Unbalanced nested clips")
        }
        return (inspected.commandCount, maximum)
    }
    private static func writeDataPNG(_ image: CGImage, to url: URL) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw DataFailure(description: "PNG destination") }
        CGImageDestinationAddImage(destination, image, nil)
        try dataRequire(CGImageDestinationFinalize(destination), "PNG write")
    }
    private static func dataEvidence(
        _ pose: DataPose, state: UILibraryState, history: DataHistory, file: String, theme: String,
        width: Int, height: Int, scroll: Double, card: Rect, body: Rect, viewport: Rect,
        list: DisplayList, target: DisplayList, hits: [HitRegion],
        inspection: (commands: Int, depth: Int)
    ) -> DataEvidence {
        let w = pose.card == 149 ? state.dataPorts.gridServer : state.dataPorts.grid50k,
            g = w.model, v = w.view, b = state.dataPorts.binary.model
        let states = [
            "search": g?.searchQuery ?? "", "searchError": g?.projection.searchError ?? "",
            "filter": g.map { UIDataGridFilter.serialize($0.filter, columns: $0.columns) } ?? "",
            "groupBy": g?.groupBy ?? "", "filterMode": v?.filterMode.rawValue ?? "",
            "selectionMode": g?.selection.mode.rawValue ?? "", "error": g?.error ?? "",
            "mapMode": b.map.mode.rawValue, "binaryTab": b.tab.rawValue, "binaryQuery": b.hex.query,
        ]
        let numbers: [String: Double] = [
            "loadedRows": Double(g?.rows.count ?? 0),
            "matchingRows": Double(g?.projection.total ?? 0),
            "selectedCount": Double(g?.selectedCount ?? 0),
            "queryBuilds": Double(g?.queryBuildCount ?? 0),
            "projectionBuilds": Double(g?.projectionBuildCount ?? 0),
            "scrollX": v?.horizontalScroll ?? 0, "scrollY": v?.verticalScroll ?? 0,
            "serverTrips": Double(w.provider?.trips ?? 0),
            "searchHits": Double(g?.projection.hits ?? 0), "binaryCursor": Double(b.cursor),
            "binaryBytes": Double(b.buffer.count), "binaryPatches": Double(b.hex.patch.count),
            "binaryMatches": Double(b.hex.matches.count),
            "binaryMapMetrics": Double(b.map.metricRevision),
            "binaryMapGeometry": Double(b.map.geometryRevision),
            "binarySelectionBytes": Double(b.selection?.count ?? 0),
        ]
        let flags = [
            "serverLoading": g?.loading ?? false, "infinite": g?.infinite ?? false,
            "captureIntentObserved": history.captureIntent, "nativeResponderAcknowledged": false,
            "clipboardWritten": false, "CSVWritten": false,
            "binaryInspector": b.hex.layout?.inspectorShown ?? false,
            "gridQueryCached": pose.card == 148 && history.initialQueryBuilds == g?.queryBuildCount,
        ]
        return .init(
            file: file, pose: pose.rawValue, theme: theme, cardIndex: pose.card, width: width,
            height: height, rootCommands: list.commands.count,
            targetCommands: target.commands.count, nestedCommands: inspection.commands,
            preparedRows: pose.card == 150 ? b.hex.preparedRows.count : v?.preparedRowCount ?? 0,
            preparedCells: pose.card == 150
                ? b.hex.preparedRows.reduce(0) { $0 + $1.cells.count } : v?.preparedCellCount ?? 0,
            clipDepth: inspection.depth, time: history.time, scroll: scroll, card: card, body: body,
            viewport: viewport, sharedHeights: UILibrary.componentCardHeights(state: state),
            states: states, numbers: numbers, flags: flags, actions: history.actions,
            effects: history.effects, wheels: history.wheels,
            hits: hits.map {
                .init(
                    id: $0.value, label: $0.accessibilityLabel ?? "", rect: $0.rect,
                    onlyAX: $0.accessibilityOnly == true, hidden: $0.accessibilityHidden == true)
            }, finiteNestedCommands: true, balancedNestedClips: true, sharedHeightSnapshot: true,
            targetFullyVisible: true)
    }
    private static func dataLargeFixtureProof() throws -> DataLargeProof {
        var wrapper = UILibraryBinaryState()
        let viewport = Rect(0, 0, 390, 2400)
        var height = wrapper.measure(width: 350, viewportWidth: 390)
        wrapper.prepare(
            in: Rect(20, 20, 350, height), viewport: viewport, at: 0, reducedMotion: true)
        try dataRequire(
            wrapper.activate("code.binary.large", at: 0.01), "Actual100MiB source fixture request")
        let requests = wrapper.takeEffects().compactMap { effect -> (UInt64, Double)? in
            if case .prepareFixture(let generation, let megabytes) = effect {
                return (generation, megabytes)
            }
            return nil
        }
        guard let request = requests.first, request.1 == 100,
            let prepared = UILibraryBinaryFixture.preparedLarge(megabytes: request.1)
        else { throw DataFailure(description: "Pure100MiB preparation failed") }
        let stale = wrapper.installFixture(generation: request.0 + 1, model: prepared, at: 0.02)
        try dataRequire(!stale, "Stale fixture generation accepted")
        try dataRequire(
            wrapper.installFixture(generation: request.0, model: prepared, at: 0.03),
            "Current prepared fixture generation rejected")
        try dataRequire(wrapper.activate("code.binary.tab.hex", at: 0.04), "Large fixture Hex tab")
        height = wrapper.measure(width: 350, viewportWidth: 390)
        wrapper.prepare(
            in: Rect(20, 20, 350, height), viewport: viewport, at: 0.05, reducedMotion: true)
        let count = wrapper.model.buffer.count, original = wrapper.model.buffer.byte(at: count - 1)
        wrapper.goTo(count - 1, at: 0.06)
        wrapper.prepare(
            in: Rect(20, 20, 350, height), viewport: viewport, at: 0.07, reducedMotion: true)
        let hex = wrapper.model.hex,
            last = hex.preparedRows.flatMap(\.cells).map(\.offset).max() ?? -1
        try dataRequire(
            count == 104_857_600 && hex.cursor == count - 1 && last == count - 1
                && hex.logicalTop > UIBinaryHexEditor.maximumPhysicalScroll
                && (hex.layout?.physicalExtent ?? 0) <= UIBinaryHexEditor.maximumPhysicalScroll
                && hex.preparedRows.count < 40,
            "100MiB exact logical tail/physical scrollbar bounds")
        let overwritten = wrapper.overwrite(
            [(offset: count - 1, value: (original ?? 0) ^ 255)], at: 0.08)
        try dataRequire(
            overwritten && wrapper.model.buffer.byte(at: count - 1) == original,
            "Sparse overwrite mutated100MiB original")
        let first = wrapper.model.buffer.bytes(in: .init(0, 4)) == Data([0x7f, 0x45, 0x4c, 0x46]),
            zeroStart = 2 * UILibraryBinaryFixture.size + 0x7000,
            zero = wrapper.model.buffer.bytes(in: .init(zeroStart, zeroStart + 0x2000)).allSatisfy {
                $0 == 0
            }
        try dataRequire(first && zero, "100MiB source repeat/zero-copy recipe")
        return .init(
            bytes: count, sections: wrapper.model.sections.count,
            entropyWindows: wrapper.model.entropy.count, mapCells: wrapper.model.map.metrics.count,
            preparedRows: hex.preparedRows.count, lastPreparedOffset: last,
            logicalTop: hex.logicalTop, physicalExtent: hex.layout?.physicalExtent ?? 0,
            firstHeader: first, thirdCopyZeroBlob: zero, tailVisible: true, immutableSource: true,
            scope:
                "One pure preparedLarge100MiB request/completion before PNG loops; source bytes/entropy/map metrics prepared outside draw, generation guards checked; no claim of a native worker/thread benchmark"
        )
    }
}
