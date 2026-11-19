import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum LayoutPose: String, CaseIterable {
        case board = "kanban-default"
        case checks = "kanban-checklist-open"
        case complete = "kanban-checklist-complete"
        case add = "kanban-add-editor"
        case commit = "kanban-add-commit"
        case cardKey = "kanban-card-key-reorder"
        case columnKey = "kanban-column-key-reorder"
        case drag = "kanban-rotated-drag"
        case landing = "kanban-landing"
        case wip = "kanban-wip-warning"
        case hscroll = "kanban-horizontal-scroll"
        case boardHold = "kanban-touch-hold-cancel"
        case day = "scheduler-day"
        case three = "scheduler-three-day"
        case week = "scheduler-week"
        case month = "scheduler-month"
        case year = "scheduler-year"
        case create = "scheduler-create-drag"
        case editor = "scheduler-new-title-editor"
        case saved = "scheduler-new-title-commit"
        case cancel = "scheduler-new-title-cancel"
        case move = "scheduler-move"
        case resize = "scheduler-resize"
        case chip = "scheduler-month-chip"
        case hold = "scheduler-touch-hold-cancel"
        case controlled = "scheduler-controlled-callback"
        case org = "orgchart-default"
        case expand = "orgchart-expand-all"
        case fold = "orgchart-fold-mid"
        case fit = "orgchart-fit-mid"
        case pan = "orgchart-pan"
        case reduced = "orgchart-reduced"
        var card: Int {
            switch self {
            case .board, .checks, .complete, .add, .commit, .cardKey, .columnKey, .drag, .landing,
                .wip, .hscroll, .boardHold:
                return 142
            case .org, .expand, .fold, .fit, .pan, .reduced: return 144
            default: return 143
            }
        }
        var prefix: String {
            card == 142 ? "layout.kanban." : card == 143 ? "layout.scheduler." : "layout.orgchart."
        }
        var frames: Int {
            switch self {
            case .drag, .create: return 33
            case .landing: return 38
            case .fold, .fit: return 42
            case .boardHold, .hold: return 60
            default: return 90
            }
        }
        var time: Double { Double(frames) / 60 }
        var reducedMotion: Bool { self == .reduced }
    }
    private struct LayoutFailure: Error, CustomStringConvertible { let description: String }
    private struct LayoutAction: Codable { let frame: Int, kind, value: String }
    private struct LayoutWheel: Codable {
        let vertical, horizontal, consumedVertical, consumedHorizontal, remainderVertical,
            remainderHorizontal: Double
        var containedHorizontal = 0.0
    }
    private struct LayoutHit: Codable {
        let value, label, role: String, rect: Rect, hidden, accessibilityOnly: Bool
    }
    private struct LayoutEvidence: Codable {
        let file, pose, theme: String
        let targetCard, frame, pixelWidth, pixelHeight, commandCount, nestedCommandCount,
            layerCount, clipDepth: Int
        let time, scroll: Double
        let card, body, viewport: Rect
        let sharedHeights: [Int: Double], bounds: [String: Rect], states: [String: String],
            numbers: [String: Double], flags: [String: Bool]
        let board: [UIKanban.Column], events: [UICalendarScheduler.Event], closed: [String],
            targetHits: [LayoutHit]
        let actions: [LayoutAction], effects: [String], wheels: [LayoutWheel]
        let finiteNestedCommands, balancedNestedClips, targetFullyVisible,
            sharedHeightsVerified: Bool
    }
    private struct LayoutProof: Codable {
        let sourceCommit, rendering, inputScope, clock: String
        let catalogComponentCount, poseCount, expectedPNGCount, actualPNGCount: Int
        let themes: [String], widths: [Int], coverageCards: [Int], outputs: [LayoutEvidence]
    }
    private struct LayoutHistory {
        var actions: [LayoutAction] = [], effects: [String] = [], wheels: [LayoutWheel] = []
        var point: UIChartVertex?, draftID: String?, editorRequested = false,
            captureRequested = false, controlledChanges = 0, clockRequests = 0, holdArmed = false
        var initialCount = 0
    }
    // Fixed source-local clock, supplied only in response to requestClock.
    private static var layoutClock: Date { Date(timeIntervalSince1970: 1_794_487_800) }  // 2026-11-12 12:50:00 UTC
    @MainActor static func renderLayoutPorts(to output: URL, device: MTLDevice) throws {
        guard UILibrary.componentCount >= 145 else {
            throw LayoutFailure(description: "Expected a catalog containing layout cards142–144")
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try checkLayoutDrawingLayers(
            device: device, proofURL: output.appendingPathComponent("drawing-layer-gpu-proof.json"))
        let themes: [ColorTheme] = [.sting, .light], widths = [390.0, 1280.0], height = 1800.0
        var evidence: [LayoutEvidence] = []
        for theme in themes {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in widths {
                for pose in LayoutPose.allCases {
                    let viewport = Rect(
                        0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    var state = UILibraryState(), history = LayoutHistory()
                    state.themeLabel = theme.title
                    if pose == .controlled {
                        state.layoutPorts.scheduler = UILibrarySchedulerState(
                            events: UILibrarySchedulerFixture.events(
                                today: UILibrarySchedulerFixture.today))
                    }
                    history.initialCount = state.layoutPorts.scheduler.model.events.count
                    prepareLayoutBackground(&state, width: width, viewport: viewport)
                    var scroll = placeLayoutFrame(
                        &state, width: width, height: height, pose: pose, frame: 0)
                    drainLayoutEffects(&state, history: &history, at: 0)
                    for frame in 1...pose.frames {
                        scroll = placeLayoutFrame(
                            &state, width: width, height: height, pose: pose, frame: frame)
                        try applyLayoutActions(pose, frame: frame, state: &state, history: &history)
                        drainLayoutEffects(&state, history: &history, at: Double(frame) / 60)
                        scroll = placeLayoutFrame(
                            &state, width: width, height: height, pose: pose, frame: frame)
                        drainLayoutEffects(&state, history: &history, at: Double(frame) / 60)
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = pose.time
                    presentation.hintTime = pose.time
                    presentation.reduceMotion = pose.reducedMotion
                    try withLayoutHeights(state: state, at: pose.time) {
                        let card = UILibrary.card(pose.card, width: width, scroll: scroll)
                        guard
                            let body = UILibrary.layoutPortBodies(width: width, scroll: scroll)[
                                pose.card],
                            body == Rect(card.x + 20, card.y, card.width - 40, card.height),
                            viewport.contains(card, tolerance: 0.001)
                        else {
                            throw LayoutFailure(
                                description: "Target layout card is not fully placed: "
                                    + pose.rawValue)
                        }
                        for index in 142...144 {
                            guard let expected = state.layoutPorts.heights[index], expected > 0,
                                abs(
                                    UILibrary.card(index, width: width, scroll: scroll).height
                                        - expected) < 0.000001
                            else {
                                throw LayoutFailure(
                                    description: "Shared layout height disagreement at card\(index)"
                                )
                            }
                        }
                        try assertLayoutPose(pose, state: state, history: history)
                        // Intentionally GPU-draw draft text: native editor intent is
                        // recorded, but no native editor or successful focus is faked.
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            nativeField: false, presentation: presentation)
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.sortedKeys]
                        _ = try encoder.encode(list)
                        let inspection = try inspectLayoutCommands(list.commands)
                        let hits = list.hits.filter { $0.value.hasPrefix(pose.prefix) }
                        guard !hits.isEmpty,
                            hits.allSatisfy({
                                [$0.rect.x, $0.rect.y, $0.rect.width, $0.rect.height].allSatisfy(
                                    \.isFinite)
                            }),
                            hits.allSatisfy({
                                $0.accessibilityOnly == true
                                    || viewport.contains($0.rect, tolerance: 0.001)
                            })
                        else {
                            throw LayoutFailure(
                                description: "Missing/nonfinite/unclipped layout hits for "
                                    + pose.rawValue)
                        }
                        let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard image.width == Int(width), image.height == Int(height),
                            let destination = CGImageDestinationCreateWithURL(
                                output.appendingPathComponent(name) as CFURL,
                                UTType.png.identifier as CFString, 1, nil)
                        else {
                            throw LayoutFailure(description: "Layout PNG dimensions/destination")
                        }
                        CGImageDestinationAddImage(destination, image, nil)
                        guard CGImageDestinationFinalize(destination) else {
                            throw LayoutFailure(description: "Layout PNG write")
                        }
                        evidence.append(
                            layoutEvidence(
                                pose, state: state, history: history, file: name,
                                theme: theme.rawValue, scroll: scroll, card: card, body: body,
                                viewport: viewport, list: list, hits: hits, inspection: inspection,
                                pixelWidth: image.width, pixelHeight: image.height))
                    }
                }
            }
        }
        let expected = LayoutPose.allCases.count * themes.count * widths.count,
            files = try FileManager.default.contentsOfDirectory(
                at: output, includingPropertiesForKeys: nil
            ).filter { $0.pathExtension.lowercased() == "png" }, names = Set(evidence.map(\.file))
        guard (112...144).contains(expected), files.count == expected, evidence.count == expected,
            names.count == expected, Set(files.map(\.lastPathComponent)) == names,
            Set(evidence.map(\.targetCard)) == Set(142...144)
        else {
            throw LayoutFailure(
                description: "Layout PNG output set/count disagrees with actual poses")
        }
        let proof = LayoutProof(
            sourceCommit: "83a885a0c3893547752ca8f33aea8c3add2ede92",
            rendering:
                "Actual root catalog and shared card-height snapshot; production MetalRenderer.image offscreen; no browser pixel-equivalence claim",
            inputScope:
                "Typed model actions and logical focus/capture/editor intents only; no native editor, OS input, desktop, application or window verification",
            clock:
                "Fixed 2026-11-12 UTC local civil day, injected only on requestClock; no autonomous Date() or provider",
            catalogComponentCount: UILibrary.componentCount, poseCount: LayoutPose.allCases.count,
            expectedPNGCount: expected, actualPNGCount: files.count, themes: themes.map(\.rawValue),
            widths: widths.map(Int.init),
            coverageCards: Array(Set(evidence.map(\.targetCard))).sorted(), outputs: evidence)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(proof).write(
            to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Exported \(files.count) offscreen layout PNGs from \(LayoutPose.allCases.count) poses and proof.json; no desktop APIs used."
        )
    }
    private static func prepareLayoutBackground(
        _ state: inout UILibraryState, width: Double, viewport: Rect
    ) {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(132, width: width).width - 40)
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
                viewport: viewport,
                coarse: false))
    }
    @discardableResult private static func placeLayoutFrame(
        _ state: inout UILibraryState, width: Double, height: Double, pose: LayoutPose, frame: Int
    ) -> Double {
        let now = Double(frame) / 60,
            viewport = Rect(0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8),
            full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
        state.layoutPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport,
                coarse: false))
        var scroll = 0.0
        for _ in 0..<3 {
            let previous = state.layoutPorts.heights
            scroll = withLayoutHeights(state: state, at: now) {
                let target = UILibrary.navigationScrollTarget(
                    pose.card, width: width, height: height)
                state.layoutPorts.prepare(
                    .init(
                        bodies: UILibrary.layoutPortBodies(width: width, scroll: target),
                        viewport: viewport,
                        at: now,
                        reducedMotion: pose.reducedMotion,
                        coarse: false))
                return target
            }
            state.layoutPorts.measure(
                .init(
                    fullWidth: full,
                    viewport: viewport,
                    coarse: false))
            if previous == state.layoutPorts.heights { break }
        }
        return scroll
    }
    private static func drainLayoutEffects(
        _ state: inout UILibraryState, history: inout LayoutHistory, at now: Double
    ) {
        for effect in state.layoutPorts.takeEffects() {
            history.effects.append(String(describing: effect))
            switch effect {
            case .scheduler(.requestClock):
                history.clockRequests += 1
                state.layoutPorts.scheduler.setNow(
                    layoutClock, timeZone: TimeZone(secondsFromGMT: 0)!, at: now)
            case .scheduler(.change(let events)):
                if state.layoutPorts.scheduler.model.controlled {
                    history.controlledChanges += 1
                    state.layoutPorts.scheduler.update(events, at: now)
                }
            case .scheduler(.editorBegan(let id, _)):
                history.editorRequested = true
                history.draftID = id
            case .scheduler(.capturePointer(let captured)), .kanban(.capturePointer(let captured)),
                .orgchart(.capturePointer(let captured)):
                history.captureRequested = history.captureRequested || captured
            case .kanban(.editor(let editor)): if editor != nil { history.editorRequested = true }
            case .kanban(.focus(let control)):
                state.focusedValue = state.layoutPorts.kanban.controlID(control)
                _ = state.layoutPorts.kanban.reveal(control, at: now)
            case .scheduler(.focus(let control)):
                state.focusedValue = state.layoutPorts.scheduler.id(for: control)
            default: break
            }
        }
    }
    private static func applyLayoutActions(
        _ pose: LayoutPose, frame: Int, state: inout UILibraryState, history: inout LayoutHistory
    ) throws {
        let now = Double(frame) / 60
        func require(_ accepted: Bool, _ name: String) throws {
            guard accepted else {
                throw LayoutFailure(description: pose.rawValue + ": rejected " + name)
            }
        }
        func record(_ kind: String, _ value: String) {
            history.actions.append(.init(frame: frame, kind: kind, value: value))
        }
        if pose.card == 142 {
            if frame == 20, pose == .checks || pose == .complete {
                try require(
                    state.layoutPorts.activate("layout.kanban.checklist.k1", at: now), "checklist")
                record("activate", "checklist.k1")
            }
            if frame == 30, pose == .complete {
                try require(
                    state.layoutPorts.activate("layout.kanban.item.2.k1", at: now), "check2")
                try require(
                    state.layoutPorts.activate("layout.kanban.item.3.k1", at: now), "check3")
                record("activate", "remaining two checklist items")
            }
            if frame == 20, pose == .add || pose == .commit {
                try require(
                    state.layoutPorts.activate("layout.kanban.add.backlog", at: now), "add editor")
                guard let edit = state.layoutPorts.kanban.editor else {
                    throw LayoutFailure(description: "Missing actual board editor")
                }
                state.layoutPorts.kanban.updateEditor(
                    text: "Document the release checklist", generation: edit.generation, at: now)
                record("native-editor-intent", "add.backlog")
            }
            if frame == 30, pose == .commit, let edit = state.layoutPorts.kanban.editor {
                try require(
                    state.layoutPorts.kanban.commitEditor(
                        id: "fixture-new-card", generation: edit.generation, at: now),
                    "commit editor")
                record("typed-title-commit", "fixture-new-card")
            }
            if frame == 30, pose == .cardKey || pose == .columnKey {
                try require(
                    state.layoutPorts.kanban.key(
                        .right, focused: "layout.kanban.card.k1", at: now, alt: true,
                        shift: pose == .columnKey), "key reorder")
                record("key", pose == .columnKey ? "Alt+Shift+Right k1" : "Alt+Right k1")
            }
            if frame == 30, pose == .wip {
                for id in ["k1", "k2"] {
                    try require(
                        state.layoutPorts.kanban.key(
                            .right, focused: "layout.kanban.card." + id, at: now, alt: true),
                        "WIP card move")
                }
                record("key", "two cards into In progress")
            }
            if frame == 30, pose == .hscroll {
                let input = 10_000.0,
                    result = state.layoutPorts.kanban.scroll(by: 73, horizontal: input, at: now)
                history.wheels.append(
                    .init(
                        vertical: 73, horizontal: input, consumedVertical: 0,
                        consumedHorizontal: result.consumedHorizontal,
                        remainderVertical: result.remainderVertical,
                        remainderHorizontal: result.remainderHorizontal))
                record("wheel", "oversized horizontal + vertical remainder")
            }
            if [.drag, .landing, .boardHold].contains(pose), frame == 30,
                let g = state.layoutPorts.kanban.model.layout,
                let card = g.columns.flatMap(\.cards).first(where: { $0.id == "k1" })
            {
                let p = UIChartVertex(card.rect.x + card.rect.width / 2, card.rect.y + 30)
                history.point = p
                try require(
                    state.layoutPorts.kanban.pointerDown(
                        "layout.kanban.card.k1", x: p.x, y: p.y,
                        pointer: pose == .boardHold ? .touch : .mouse, at: now), "pointer down")
                record("logical-pointer-down", pose == .boardHold ? "touch k1" : "mouse k1")
            }
            if [.drag, .landing].contains(pose), frame == 32, let p = history.point {
                try require(
                    state.layoutPorts.kanban.pointerMove(x: p.x + 40, y: p.y + 35, at: now),
                    "drag move")
                record("logical-pointer-move", "dx40 dy35")
            }
            if frame == 34, pose == .landing {
                state.layoutPorts.kanban.pointerUp(at: now)
                record("logical-pointer-up", "landing")
            }
            if frame == 56, pose == .boardHold {
                history.holdArmed = state.layoutPorts.kanban.model.isDragging
                state.layoutPorts.kanban.cancel(at: now)
                record("cancel", "armed touch hold")
            }
        }
        if pose.card == 143 {
            if frame == 1 {
                let view: UICalendarScheduler.View
                switch pose {
                case .three: view = .threeDay
                case .week: view = .week
                case .month, .chip: view = .month
                case .year: view = .year
                default: view = .day
                }
                try require(
                    state.layoutPorts.activate(
                        state.layoutPorts.scheduler.id(for: .view(view)), at: now), "view")
                record("activate-view", view.rawValue)
            }
            let creating = [LayoutPose.create, .editor, .saved, .cancel, .controlled, .hold]
                .contains(pose)
            if creating, frame == 30, let body = state.layoutPorts.preparedBodies[143],
                let g = state.layoutPorts.scheduler.model.layout, let column = g.columns.first,
                let date = g.days.first
            {
                let p = UIChartVertex(
                    column.x + column.width * 0.72,
                    max(
                        g.timeViewport.y + 12,
                        column.y + 2 * state.layoutPorts.scheduler.model.hourHeight))
                history.point = p
                try require(
                    state.layoutPorts.scheduler.pointerDown(
                        "layout.scheduler.grid." + date.id, x: p.x, y: p.y, in: body, at: now,
                        touch: pose == .hold), "create pointer down")
                record("logical-pointer-down", pose == .hold ? "touch empty time" : "empty time")
            }
            if creating, pose != .hold, frame == 32,
                let body = state.layoutPorts.preparedBodies[143], let p = history.point
            {
                try require(
                    state.layoutPorts.scheduler.pointerMove(x: p.x, y: p.y + 33, in: body, at: now),
                    "create move")
                record("logical-pointer-move", "duration +45min")
            }
            if creating, pose != .hold, frame == 34,
                let body = state.layoutPorts.preparedBodies[143], let p = history.point
            {
                state.layoutPorts.scheduler.pointerUp(x: p.x, y: p.y + 33, in: body, at: now)
                record("logical-pointer-up", "new draft editor")
            }
            if [.editor, .saved, .controlled].contains(pose), frame == 36 {
                try require(
                    state.layoutPorts.scheduler.editTitle("Release planning", at: now),
                    "title update")
                record("typed-title-update", "Release planning")
            }
            if [.saved, .controlled].contains(pose), frame == 40 {
                state.layoutPorts.scheduler.commit(at: now)
                record("typed-title-commit", "new draft")
            }
            if pose == .cancel, frame == 40 {
                state.layoutPorts.scheduler.cancel(at: now)
                record("typed-Escape", "delete new draft")
            }
            if pose == .hold, frame == 56 {
                history.holdArmed = state.layoutPorts.scheduler.model.isDragging
                state.layoutPorts.scheduler.cancelPointer(at: now)
                record("cancel", "armed empty-time hold")
            }
            if [.move, .resize].contains(pose), frame == 30,
                let body = state.layoutPorts.preparedBodies[143],
                let g = state.layoutPorts.scheduler.model.layout,
                let event = g.eventFrames.first(where: { $0.event.id == "e5" })
            {
                let rect = pose == .resize ? event.resize : event.rect,
                    p = UIChartVertex(rect.x + rect.width / 2, rect.y + rect.height / 2)
                history.point = p
                try require(
                    state.layoutPorts.scheduler.pointerDown(
                        pose == .resize
                            ? "layout.scheduler.resize.e5" : "layout.scheduler.event.e5", x: p.x,
                        y: p.y, in: body, at: now), "event pointer down")
                record("logical-pointer-down", pose == .resize ? "resize e5" : "move e5")
            }
            if [.move, .resize].contains(pose), frame == 32,
                let body = state.layoutPorts.preparedBodies[143], let p = history.point
            {
                try require(
                    state.layoutPorts.scheduler.pointerMove(x: p.x, y: p.y + 22, in: body, at: now),
                    "event pointer move")
                record("logical-pointer-move", "+30min")
            }
            if [.move, .resize].contains(pose), frame == 34,
                let body = state.layoutPorts.preparedBodies[143], let p = history.point
            {
                state.layoutPorts.scheduler.pointerUp(x: p.x, y: p.y + 22, in: body, at: now)
                record("logical-pointer-up", "publish event")
            }
            if pose == .chip, frame == 30 {
                if state.layoutPorts.scheduler.model.narrow {
                    try require(
                        state.layoutPorts.activate(
                            "layout.scheduler.day." + UILibrarySchedulerFixture.today.id, at: now),
                        "narrow month day zoom")
                    record("activate-day", "narrow month dots zoom to day")
                } else if let body = state.layoutPorts.preparedBodies[143],
                    let g = state.layoutPorts.scheduler.model.layout,
                    let event = g.eventFrames.first(where: { $0.event.id == "e5" }),
                    let next = event.event.date.addingDays(1),
                    let cell = g.cells.first(where: { $0.date == next })
                {
                    let
                        p = UIChartVertex(
                            event.rect.x + event.rect.width / 2,
                            event.rect.y + event.rect.height / 2),
                        q = UIChartVertex(
                            cell.rect.x + cell.rect.width / 2, cell.rect.y + cell.rect.height / 2)
                    try require(
                        state.layoutPorts.scheduler.pointerDown(
                            "layout.scheduler.event.e5", x: p.x, y: p.y, in: body, at: now),
                        "month chip down")
                    try require(
                        state.layoutPorts.scheduler.pointerMove(x: q.x, y: q.y, in: body, at: now),
                        "month chip move")
                    state.layoutPorts.scheduler.pointerUp(x: q.x, y: q.y, in: body, at: now)
                    record("logical-chip-drag", "e5 to next civil day")
                } else {
                    throw LayoutFailure(description: "Missing source month chip geometry")
                }
            }
            if pose == .week, frame == 60, let g = state.layoutPorts.scheduler.model.layout {
                let result = state.layoutPorts.scheduler.scrollResult(
                    by: 10_000, horizontal: 10_000, x: g.card.x + g.card.width / 2,
                    y: g.card.y + g.card.height / 2, at: now)
                history.wheels.append(
                    .init(
                        vertical: 10_000, horizontal: 10_000,
                        consumedVertical: result.consumedVertical,
                        consumedHorizontal: result.consumedHorizontal,
                        remainderVertical: result.remainderVertical,
                        remainderHorizontal: result.remainderHorizontal))
                state.layoutPorts.scheduler.finishHorizontalSwipe(at: now)
                record("wheel", "partial inner scroll and source day snap")
            }
        }
        if pose.card == 144 {
            if frame == 30, pose == .expand || pose == .pan || pose == .fit {
                try require(
                    state.layoutPorts.activate("layout.orgchart.expand", at: now), "expand all")
                record("activate", "expand all")
            }
            if frame == 30, pose == .fold {
                try require(
                    state.layoutPorts.activate("layout.orgchart.node.vpe", at: now), "fold team")
                record("activate", "fold VP Engineering")
            }
            if frame == 30, pose == .fit || pose == .pan {
                if state.layoutPorts.orgchart.model.showsFitControl {
                    try require(
                        state.layoutPorts.activate("layout.orgchart.fit", at: now), "actual size")
                    record("activate", "fit / actual size")
                }
            }
            if pose == .pan, frame == 65, let body = state.layoutPorts.preparedBodies[144],
                let g = state.layoutPorts.orgchart.layout(in: body)
            {
                let p = UIChartVertex(
                    g.viewport.x + g.viewport.width / 2, g.viewport.y + g.viewport.height - 12)
                try require(
                    state.layoutPorts.orgchart.beginPan(x: p.x, y: p.y, in: body, at: now),
                    "pan begin")
                try require(
                    state.layoutPorts.orgchart.pan(x: p.x - 90, y: p.y - 30, at: now), "pan move")
                state.layoutPorts.orgchart.endPan(at: now)
                record("logical-pan", "dx-90 dy-30")
                let result = state.layoutPorts.orgchart.scrollResult(
                    by: 10_000, horizontal: 10_000, atX: p.x, y: p.y, in: body, at: now)
                history.wheels.append(
                    .init(
                        vertical: 10_000, horizontal: 10_000,
                        consumedVertical: result.consumedVertical,
                        consumedHorizontal: result.consumedHorizontal,
                        remainderVertical: result.remainderVertical,
                        remainderHorizontal: result.remainderHorizontal,
                        containedHorizontal: result.containedHorizontal))
                record("wheel", "source contained horizontal overscroll")
            }
        }
    }
    private static func assertLayoutPose(
        _ pose: LayoutPose, state: UILibraryState, history: LayoutHistory
    ) throws {
        func require(_ value: Bool, _ message: String) throws {
            guard value else { throw LayoutFailure(description: pose.rawValue + ": " + message) }
        }
        let p = state.layoutPorts, b = p.kanban.model, s = p.scheduler.model, o = p.orgchart.model
        if pose.card == 143 {
            try require(
                history.clockRequests > 0 && s.today == UILibrarySchedulerFixture.today,
                "missing fixed source clock")
        }
        switch pose {
        case .checks: try require(b.openChecklists.contains("k1"), "checklist closed")
        case .complete:
            try require(
                b.columns.flatMap(\.cards).first { $0.id == "k1" }?.checklist?.allSatisfy(\.done)
                    == true && p.toastCount > 0, "complete checklist/toast missing")
        case .add:
            try require(
                p.kanban.editor != nil && history.editorRequested && p.kanban.editorBounds != nil,
                "new card editor intent missing")
        case .commit:
            try require(
                b.total == 9 && b.columns.flatMap(\.cards).contains { $0.id == "fixture-new-card" },
                "new card commit missing")
        case .cardKey:
            try require(
                b.columns.first { $0.id == "doing" }?.cards.contains { $0.id == "k1" } == true,
                "card key reorder missing")
        case .columnKey: try require(b.columns.first?.id == "doing", "column key reorder missing")
        case .drag, .landing:
            try require(
                b.ghost != nil && b.dragPreview != nil && history.captureRequested,
                "drag/landing presentation missing")
        case .wip:
            try require(
                b.columns.first { $0.id == "doing" }?.overLimit == true && p.toastCount > 0,
                "source WIP warning missing")
        case .hscroll:
            try require(
                b.horizontalScroll == (b.layout?.maximumScroll ?? 0)
                    && history.wheels.first?.remainderVertical == 73
                    && (history.wheels.first?.remainderHorizontal ?? 0) > 0,
                "source horizontal boundary/remainder missing")
        case .boardHold:
            try require(
                history.holdArmed && !b.isDragging && history.captureRequested,
                "touch hold/cancel missing")
        case .day: try require(s.view == .day, "day view")
        case .three: try require(s.view == .threeDay, "3day view")
        case .week: try require(s.view == .week && history.wheels.count == 1, "week overflow")
        case .month:
            try require(s.view == .month && s.layout?.cells.count == 42, "month civil grid")
        case .year:
            try require(s.view == .year && (s.layout?.cells.count ?? 0) >= 365, "year civil grid")
        case .create:
            try require(
                s.isDragging && history.captureRequested && s.editor == nil, "creation drag missing"
            )
        case .editor:
            try require(
                s.editor?.text == "Release planning" && history.editorRequested
                    && p.scheduler.editorFieldRect != nil, "new draft editor missing")
        case .saved:
            try require(
                s.events.count == history.initialCount + 1
                    && s.events.contains { $0.title == "Release planning" } && s.editor == nil,
                "draft commit missing")
        case .controlled:
            try require(
                s.controlled && history.controlledChanges >= 2
                    && s.events.count == history.initialCount + 1
                    && s.events.contains { $0.title == "Release planning" },
                "controlled host update missing")
        case .cancel:
            try require(
                s.events.count == history.initialCount && s.editor == nil
                    && history.editorRequested, "draft cancellation missing")
        case .move:
            try require(s.events.first { $0.id == "e5" }?.start == 11.5, "15min event move missing")
        case .resize:
            try require(s.events.first { $0.id == "e5" }?.duration == 1.75, "15min resize missing")
        case .chip:
            try require(
                s.narrow
                    ? s.view == .day
                    : s.events.first { $0.id == "e5" }?.date
                        == UILibrarySchedulerFixture.today.addingDays(1),
                "source month chip/day zoom missing")
        case .hold:
            try require(
                history.holdArmed && !s.isDragging && s.events.count == history.initialCount,
                "hold cancellation published draft")
        case .expand: try require(o.closed.isEmpty, "expand all missing")
        case .fold: try require(o.closed.contains("vpe") && o.isAnimating, "fold midpoint missing")
        case .fit: try require(!o.fit, "actual size transition missing")
        case .pan:
            try require(
                o.touched && !o.isPanning && history.captureRequested && history.wheels.count == 1,
                "pan state missing")
        case .reduced: try require(!o.isAnimating, "reduced motion did not settle")
        default: break
        }
    }
    /// Each cached surface owns an independent balanced local clip stack.
    private static func inspectLayoutCommands(_ commands: [DrawCommand]) throws -> (
        commands: Int, layers: Int, depth: Int
    ) {
        guard let inspection = UIDrawingLayer.inspect(commands) else {
            throw LayoutFailure(description: "Drawing layer command/depth limit exceeded")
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
                    guard depth >= 0 else {
                        throw LayoutFailure(description: "Negative nested clip depth")
                    }
                case .layer(let layer): stack.append(layer.commands)
                default: break
                }
            }
            guard depth == 0 else {
                throw LayoutFailure(description: "Unbalanced nested clip stack")
            }
        }
        return (inspection.commandCount, inspection.layerCount, maximum)
    }
    private static func layoutEvidence(
        _ pose: LayoutPose, state: UILibraryState, history: LayoutHistory, file: String,
        theme: String, scroll: Double, card: Rect, body: Rect, viewport: Rect, list: DisplayList,
        hits: [HitRegion], inspection: (commands: Int, layers: Int, depth: Int), pixelWidth: Int,
        pixelHeight: Int
    ) -> LayoutEvidence {
        let p = state.layoutPorts, b = p.kanban.model, s = p.scheduler.model, o = p.orgchart.model
        var bounds: [String: Rect] = [:]
        if let g = b.layout {
            bounds["board"] = g.board
            for column in g.columns {
                bounds["column." + column.id] = column.rect
                for card in column.cards { bounds["card." + card.id] = card.rect }
            }
        }
        if let g = s.layout {
            bounds["calendar"] = g.card
            bounds["timeViewport"] = g.timeViewport
            bounds["calendarToolbar"] = g.toolbar
            for event in g.eventFrames { bounds["event." + event.event.id] = event.rect }
        }
        if let r = p.scheduler.editorFieldRect { bounds["schedulerEditor"] = r }
        if let r = p.kanban.editorBounds { bounds["kanbanEditor"] = r }
        if let r = b.ghost?.rect { bounds["ghost"] = r }
        if let body = p.preparedBodies[144], let g = p.orgchart.layout(in: body) {
            bounds["orgViewport"] = g.viewport
            bounds["orgCanvas"] = g.canvas
            bounds["orgContent"] = g.content
        }
        let states = [
            "schedulerView": s.view.rawValue, "schedulerCurrent": s.current.id,
            "schedulerToday": s.today.id, "schedulerEditor": s.editor?.id ?? "",
            "kanbanEditor": b.editor?.columnID ?? "", "focusIntent": state.focusedValue ?? "",
        ]
        let numbers = [
            "boardTotal": Double(b.total), "boardDone": Double(b.done),
            "boardHorizontal": b.horizontalScroll, "schedulerEvents": Double(s.events.count),
            "schedulerVertical": s.vertical, "schedulerHorizontal": s.horizontal,
            "orgScale": o.scale, "orgTargetScale": o.targetScale, "orgHorizontal": o.scrollX,
            "orgVertical": o.scrollY, "controlledCallbacks": Double(history.controlledChanges),
            "clockRequests": Double(history.clockRequests), "toastCount": Double(p.toastCount),
            "ghostRotation": b.ghost?.rotationRadians ?? 0,
        ]
        let flags = [
            "editorIntent": history.editorRequested, "captureIntent": history.captureRequested,
            "holdArmedBeforeCancel": history.holdArmed, "controlled": s.controlled,
            "schedulerDragging": s.isDragging, "boardDragging": b.isDragging, "orgFit": o.fit,
            "orgAnimating": o.isAnimating, "reducedMotion": pose.reducedMotion,
        ]
        return .init(
            file: file, pose: pose.rawValue, theme: theme, targetCard: pose.card,
            frame: pose.frames, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            commandCount: list.commands.count, nestedCommandCount: inspection.commands,
            layerCount: inspection.layers, clipDepth: inspection.depth, time: pose.time,
            scroll: scroll, card: card, body: body, viewport: viewport,
            sharedHeights: UILibrary.componentCardHeights(state: state), bounds: bounds,
            states: states, numbers: numbers, flags: flags, board: b.columns, events: s.events,
            closed: o.closed.sorted(),
            targetHits: hits.map {
                .init(
                    value: $0.value, label: $0.accessibilityLabel ?? "",
                    role: $0.accessibilityRole?.rawValue ?? "", rect: $0.rect,
                    hidden: $0.accessibilityHidden == true,
                    accessibilityOnly: $0.accessibilityOnly == true)
            }, actions: history.actions, effects: history.effects, wheels: history.wheels,
            finiteNestedCommands: true, balancedNestedClips: true, targetFullyVisible: true,
            sharedHeightsVerified: true)
    }
    private static func withLayoutHeights<T>(
        state: UILibraryState, at now: Double, perform: () throws -> T
    ) rethrows -> T {
        try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: now)) {
            try UILibrary.withUpgradeHeight(UILibrary.upgradePromptCardHeight(state: state)) {
                try UILibrary.withNavigationHeights(state: state) {
                    try UILibrary.withComponentHeights(state: state, perform: perform)
                }
            }
        }
    }
}
