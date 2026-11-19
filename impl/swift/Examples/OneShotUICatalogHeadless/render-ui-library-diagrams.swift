import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum DiagramPose: String, CaseIterable {
        case ganttBase = "gantt-source-plan"
        case ganttCollapseMid = "gantt-collapse-mid"
        case ganttCollapsed = "gantt-collapsed"
        case ganttCritical = "gantt-critical-baseline-links"
        case ganttWorkload = "gantt-workload-moved-tooltip"
        case flowTrace = "data-flow-fast-trace"
        case flowPaused = "data-flow-paused"
        case flowReduced = "data-flow-reduced"
        var index: Int {
            switch self {
            case .flowTrace, .flowPaused, .flowReduced: 125
            default: 124
            }
        }
        var time: Double {
            switch self {
            case .ganttCollapseMid: 1.10
            case .ganttCollapsed: 1.70
            case .ganttBase, .ganttCritical: 1.50
            case .ganttWorkload: 1.60
            case .flowTrace, .flowReduced: 3.50
            case .flowPaused: 4.20
            }
        }
        var reduced: Bool { self == .flowReduced }
    }
    private struct DiagramRowEvidence: Codable {
        let kind: String
        let bounds, label: [Double]
        let bar: [Double]?
        let entrance, opacity: Double
        let interactive: Bool
    }
    private struct DiagramParticleEvidence: Codable {
        let outgoing: Bool
        let path, source: Int
        let progress, speed: Double
    }
    private struct DiagramEvidence: Codable {
        let file, pose, theme: String
        let coverageCards: [Int], catalogComponentCount: Int
        let width, height, time, scroll: Double
        let reducedMotion: Bool
        let cards: [String: [Double]], tooltip: [Double]?
        let ganttVisible, ganttRevealed, ganttAnimating: Bool
        let ganttClock, ganttScroll, ganttMaximumScroll, ganttLate: Double
        let ganttLayoutRevision, ganttMetricRevision, ganttFixtureMetricRevision: Int
        let ganttClosed, ganttOverlays, ganttCritical: [String]
        let ganttSchedule: [String: UIGantt.Slot]
        let ganttRows: [DiagramRowEvidence]
        let ganttActiveTask: String?
        let flowVisible, flowRevealed, flowRunning, flowPaused, flowAnimating: Bool
        let flowClock, flowSpeed, flowScroll: Double
        let flowLayoutRevision, flowMetricRevision, flowFixtureMetricRevision, flowSimulationSteps,
            flowRandomDraws: Int
        let flowStage, flowTrace: String
        let flowMetricStrings: [String]
        let flowSnapshotProcessed, flowSnapshotInFlight, flowProcessedParticles: Int
        let flowDelivered: [Int]
        let particles: [DiagramParticleEvidence]
        let pausedStepCount: Int?
    }
    private enum DiagramFixtureError: Error { case invalidState(String) }

    /// Eight genuine gallery poses × two widths × three palettes. Simulation
    /// receives finite 60 Hz logical steps only through actual placed visibility.
    /// This code creates only renderer-private textures; no app/window/input API.
    @MainActor static func renderDiagrams(to output: URL, device: MTLDevice) throws {
        guard UILibrary.componentCount > 125 else {
            throw DiagramFixtureError.invalidState("Diagram cards 124/125 are not integrated")
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var evidence: [DiagramEvidence] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for pose in DiagramPose.allCases {
                    let height = 1400.0,
                        viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    prepareDiagramBackground(&state, width: width, viewport: viewport)
                    _ = placeDiagramFrame(
                        &state, width: width, height: height, viewport: viewport, pose: pose, at: 0)
                    var pauseSteps: Int?
                    // Integer frame indices prevent accumulated clock drift. A
                    // single 0→3.5 s jump would clamp dt and is deliberately avoided.
                    let frames = Int((pose.time * 60).rounded())
                    for frame in 1...frames {
                        let now = Double(frame) / 60
                        _ = placeDiagramFrame(
                            &state, width: width, height: height, viewport: viewport, pose: pose,
                            at: now)
                        if frame == 60 { try applyDiagramAction(pose, to: &state, at: now) }
                        if pose == .flowPaused, frame == 210 {
                            guard
                                state.diagramPorts.dataFlow.activate(
                                    UILibraryDataFlowState.id + ".pause", at: now)
                            else { throw DiagramFixtureError.invalidState("Pause action rejected") }
                            pauseSteps = state.diagramPorts.dataFlow.model.simulationSteps
                        }
                        _ = placeDiagramFrame(
                            &state, width: width, height: height, viewport: viewport, pose: pose,
                            at: now)
                    }
                    let time = pose.time
                    var scroll = placeDiagramFrame(
                        &state, width: width, height: height, viewport: viewport, pose: pose,
                        at: time)
                    if pose == .ganttWorkload {
                        try withDiagramFixtureHeights(state: state, at: time) {
                            let bodies = UILibrary.diagramPortBodies(width: width, scroll: scroll)
                            guard let body = bodies[124],
                                let layout = state.diagramPorts.gantt.model.layout(
                                    in: state.diagramPorts.gantt.chartBounds(in: body)),
                                let bar = layout.controls[.task("api")]
                            else {
                                throw DiagramFixtureError.invalidState("Moved API bar is missing")
                            }
                            let visibleBar = bar.clipped(to: layout.laneViewport).clipped(
                                to: viewport)
                            guard visibleBar.width > 0, visibleBar.height > 0 else {
                                throw DiagramFixtureError.invalidState(
                                    "Tooltip must point at a genuinely visible API bar")
                            }
                            _ = state.diagramPorts.gantt.perform(at: time) {
                                $0.hover(
                                    "api", x: visibleBar.x + min(visibleBar.width / 2, 60),
                                    y: visibleBar.y, at: time)
                            }
                        }
                        scroll = placeDiagramFrame(
                            &state, width: width, height: height, viewport: viewport, pose: pose,
                            at: time)
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    presentation.reduceMotion = pose.reduced
                    try withDiagramFixtureHeights(state: state, at: time) {
                        let bodies = UILibrary.diagramPortBodies(width: width, scroll: scroll),
                            gantt = state.diagramPorts.gantt.model,
                            flow = state.diagramPorts.dataFlow.model
                        guard let ganttBody = bodies[124], let flowBody = bodies[125],
                            let ganttGeometry = gantt.layout(
                                in: state.diagramPorts.gantt.chartBounds(in: ganttBody)),
                            let flowGeometry = state.diagramPorts.dataFlow.layout(in: flowBody)
                        else {
                            throw DiagramFixtureError.invalidState(
                                "Prepared diagram geometry missing")
                        }
                        let card = UILibrary.card(pose.index, width: width, scroll: scroll)
                        guard card.height > 0,
                            card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2,
                            card.y + card.height > viewport.y, card.y < height
                        else {
                            throw DiagramFixtureError.invalidState(
                                "Requested full-row card is not visible")
                        }
                        try assertDiagramPose(
                            pose, gantt: gantt, flow: flow, rows: ganttGeometry.rows,
                            pauseSteps: pauseSteps)
                        // Geometry must stay in the same sampled gallery height.
                        guard
                            UILibrary.card(124, width: width).height
                                == state.diagramPorts.gantt.contentHeight,
                            UILibrary.card(125, width: width).height
                                == state.diagramPorts.dataFlow.height
                        else {
                            throw DiagramFixtureError.invalidState(
                                "Diagram row heights did not use the shared component snapshot")
                        }
                        let flowOverlap = flowGeometry.bounds.clipped(to: viewport)
                        if flowOverlap.width == 0 || flowOverlap.height == 0 {
                            guard !flow.visible, !flow.running else {
                                throw DiagramFixtureError.invalidState(
                                    "Offscreen DataFlow must be culled")
                            }
                        }
                        if ganttGeometry.chart.clipped(to: viewport).height == 0 {
                            guard !gantt.visible else {
                                throw DiagramFixtureError.invalidState(
                                    "Offscreen Gantt must be culled")
                            }
                        }
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            nativeField: false, presentation: presentation)
                        var tooltip: Rect?
                        if pose == .ganttWorkload {
                            var overlay = DisplayList(width: width, height: height)
                            state.diagramPorts.gantt.drawOverlay(viewport: viewport, into: &overlay)
                            tooltip =
                                overlay.commands.compactMap { command -> Rect? in
                                    if case .backdrop(let r, _, _) = command { return r }
                                    return nil
                                }.first
                            guard let tooltip, viewport.contains(tooltip), overlay.hits.isEmpty
                            else {
                                throw DiagramFixtureError.invalidState(
                                    "Expected noninteractive Gantt tooltip inside readable viewport"
                                )
                            }
                            var clips = DisplayClipStack(viewport: Rect(0, 0, width, height)),
                                found = false
                            for command in list.commands {
                                if case .backdrop(let r, _, _) = command, r == tooltip {
                                    guard clips.current == viewport else {
                                        throw DiagramFixtureError.invalidState(
                                            "Tooltip inherited a specimen clip")
                                    }
                                    found = true
                                }
                                clips.consume(command)
                            }
                            guard found else {
                                throw DiagramFixtureError.invalidState(
                                    "Full gallery omitted Gantt tooltip overlay")
                            }
                        }
                        let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        try writeDiagramsPNG(image, to: output.appendingPathComponent(name))
                        var cards: [String: [Double]] = [:]
                        for index in [124, 125] {
                            cards[String(index)] = diagramRect(
                                UILibrary.card(index, width: width, scroll: scroll))
                        }
                        let rows = ganttGeometry.rows.map { row in
                            DiagramRowEvidence(
                                kind: diagramRowKind(row.kind), bounds: diagramRect(row.bounds),
                                label: diagramRect(row.label), bar: row.bar.map(diagramRect),
                                entrance: row.entrance, opacity: row.opacity,
                                interactive: row.interactive)
                        }
                        let particles = flow.particles.map {
                            DiagramParticleEvidence(
                                outgoing: $0.outgoing, path: $0.path, source: $0.source,
                                progress: $0.progress, speed: $0.speed)
                        }
                        evidence.append(
                            DiagramEvidence(
                                file: name, pose: pose.rawValue, theme: theme.rawValue,
                                coverageCards: [124, 125],
                                catalogComponentCount: UILibrary.componentCount, width: width,
                                height: height, time: time, scroll: scroll,
                                reducedMotion: pose.reduced, cards: cards,
                                tooltip: tooltip.map(diagramRect), ganttVisible: gantt.visible,
                                ganttRevealed: gantt.hasRevealed, ganttAnimating: gantt.isAnimating,
                                ganttClock: gantt.lastTime, ganttScroll: gantt.horizontalScroll,
                                ganttMaximumScroll: gantt.horizontalMaximum, ganttLate: gantt.late,
                                ganttLayoutRevision: gantt.layoutRevision,
                                ganttMetricRevision: gantt.metricRevision,
                                ganttFixtureMetricRevision: state.diagramPorts.gantt.metricRevision,
                                ganttClosed: gantt.closed.sorted(),
                                ganttOverlays: gantt.overlays.map(\.rawValue).sorted(),
                                ganttCritical: gantt.criticalTaskIDs.sorted(),
                                ganttSchedule: gantt.schedule, ganttRows: rows,
                                ganttActiveTask: gantt.activeTaskID, flowVisible: flow.visible,
                                flowRevealed: flow.hasRevealed, flowRunning: flow.running,
                                flowPaused: flow.paused, flowAnimating: flow.isAnimating,
                                flowClock: flow.lastTime, flowSpeed: flow.speed,
                                flowScroll: flow.scrollOffset,
                                flowLayoutRevision: flow.layoutRevision,
                                flowMetricRevision: flow.metricRevision,
                                flowFixtureMetricRevision: state.diagramPorts.dataFlow
                                    .metricRevision, flowSimulationSteps: flow.simulationSteps,
                                flowRandomDraws: flow.randomDrawCount, flowStage: flow.stageLabel,
                                flowTrace: flow.highlight.map {
                                    flow.id(for: $0, id: UILibraryDataFlowState.id)
                                } ?? "", flowMetricStrings: flow.metricStrings,
                                flowSnapshotProcessed: flow.snapshot.processed,
                                flowSnapshotInFlight: flow.snapshot.inFlight,
                                flowProcessedParticles: flow.processedParticles,
                                flowDelivered: flow.deliveredParticles, particles: particles,
                                pausedStepCount: pauseSteps))
                    }
                }
            }
        }
        guard evidence.count == 48 else {
            throw DiagramFixtureError.invalidState(
                "Expected 48 diagram frames; got \(evidence.count)")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(evidence).write(
            to: output.appendingPathComponent("diagrams-fixtures.json"), options: .atomic)
        print(
            "Exported \(evidence.count) offscreen Gantt/DataFlow PNGs and logical evidence. Coverage is cards 124/125; graph-row specimens are not claimed."
        )
    }

    private static func prepareDiagramBackground(
        _ state: inout UILibraryState, width: Double, viewport: Rect
    ) {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(121, width: width).width - 40)
        state.tagsOverTime.prepare(width: full, at: 0, visible: false, reducedMotion: true)
        state.upgradePrompt.prepare(width: max(0, UILibrary.card(112, width: width).width - 40))
        state.upgradePrompt.advance(at: 0, visible: false, reducedMotion: true)
        state.advancedTabs.prepare(
            width: max(0, UILibrary.card(115, width: width).width - 40), viewportWidth: width,
            at: 0, visible: false, reducedMotion: true)
        state.toolbar.prepare(width: max(0, UILibrary.card(116, width: width).width - 40))
        state.toolbar.advance(at: 0, visible: false, reducedMotion: true)
        state.linksAsButtons.prepare(width: max(0, UILibrary.card(117, width: width).width - 40))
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
    }
    @discardableResult private static func placeDiagramFrame(
        _ state: inout UILibraryState, width: Double, height: Double, viewport: Rect,
        pose: DiagramPose, at now: Double
    ) -> Double {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
        state.diagramPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport,
                at: now,
                reducedMotion: pose.reduced))
        return withDiagramFixtureHeights(state: state, at: now) {
            let scroll = UILibrary.navigationScrollTarget(pose.index, width: width, height: height)
            state.diagramPorts.prepare(
                .init(
                    bodies: UILibrary.diagramPortBodies(width: width, scroll: scroll),
                    viewport: viewport,
                    at: now,
                    reducedMotion: pose.reduced))
            // Earlier source owners were prepared hidden once. Do not drive
            // their clocks or repeatedly unmount/rebuild them for this pose.
            return scroll
        }
    }
    private static func applyDiagramAction(
        _ pose: DiagramPose, to state: inout UILibraryState, at now: Double
    ) throws {
        switch pose {
        case .ganttBase, .flowReduced: break
        case .ganttCollapseMid, .ganttCollapsed:
            _ = state.diagramPorts.gantt.perform(at: now) { $0.togglePhase("disc", at: now) }
        case .ganttCritical:
            _ = state.diagramPorts.gantt.perform(at: now) {
                $0.toggle(.critical, at: now)
                $0.toggle(.baseline, at: now)
                $0.toggle(.links, at: now)
            }
        case .ganttWorkload:
            _ = state.diagramPorts.gantt.perform(at: now) {
                $0.toggle(.workload, at: now)
                $0.toggle(.baseline, at: now)
                _ = ($0.moveTo("api", start: 17, duration: 18, at: now))
            }
        case .flowTrace, .flowPaused:
            guard state.diagramPorts.dataFlow.setSpeed(2, at: now) else {
                throw DiagramFixtureError.invalidState("Speed action rejected")
            }
            state.diagramPorts.dataFlow.hover(UILibraryDataFlowState.id + ".source.1", at: now)
        }
    }
    private static func assertDiagramPose(
        _ pose: DiagramPose, gantt: UIGantt, flow: UIDataFlow, rows: [UIGantt.Row], pauseSteps: Int?
    ) throws {
        guard gantt.allTasks.count == 9, gantt.dependencies.count == 8, flow.sources.count == 5,
            flow.targets.count == 4
        else { throw DiagramFixtureError.invalidState("Authored diagram data changed") }
        switch pose {
        case .ganttBase:
            guard gantt.visible, gantt.hasRevealed, !gantt.isAnimating, gantt.closed.isEmpty,
                gantt.overlays.isEmpty, gantt.late == 0
            else { throw DiagramFixtureError.invalidState("Expected settled source launch plan") }
        case .ganttCollapseMid:
            guard gantt.closed.contains("disc"), gantt.isAnimating,
                rows.contains(where: { row in
                    if case .task("res") = row.kind { return row.opacity > 0 && row.opacity < 1 }
                    return false
                })
            else {
                throw DiagramFixtureError.invalidState(
                    "Expected finite Discovery collapse midpoint")
            }
        case .ganttCollapsed:
            guard gantt.closed.contains("disc"), !gantt.isAnimating,
                !rows.contains(where: {
                    if case .task("res") = $0.kind { return true }
                    return false
                })
            else { throw DiagramFixtureError.invalidState("Expected settled Discovery collapse") }
        case .ganttCritical:
            guard gantt.overlays == [.links, .critical, .baseline],
                gantt.criticalTaskIDs.contains("go")
            else {
                throw DiagramFixtureError.invalidState("Critical/baseline/link overlays missing")
            }
        case .ganttWorkload:
            guard gantt.overlays.contains(.workload), gantt.overlays.contains(.baseline),
                gantt.schedule["api"]?.start == 17, gantt.schedule["qa"]?.start == 35,
                gantt.schedule["go"]?.start == 40, gantt.late == 2, gantt.activeTaskID == "api",
                gantt.hasTooltip
            else {
                throw DiagramFixtureError.invalidState(
                    "Expected moved work, propagated milestone and API details")
            }
        case .flowTrace:
            guard flow.visible, flow.running, flow.speed == 2, flow.highlight == .source(1),
                flow.simulationSteps >= 200, !flow.particles.isEmpty, flow.processedParticles > 0,
                flow.deliveredParticles.reduce(0, +) > 0
            else {
                throw DiagramFixtureError.invalidState(
                    "Finite60Hz source simulation did not produce traffic and trace")
            }
        case .flowPaused:
            guard flow.visible, flow.paused, !flow.running, flow.shownThroughput == 0,
                flow.simulationSteps == pauseSteps, !flow.particles.isEmpty
            else {
                throw DiagramFixtureError.invalidState(
                    "Pause advanced particles or lost the retained traffic")
            }
        case .flowReduced:
            guard flow.visible, flow.reducedMotion, !flow.running, flow.particles.isEmpty,
                flow.simulationSteps == 0, !flow.isAnimating
            else {
                throw DiagramFixtureError.invalidState(
                    "Reduced motion must show static pipeline with live logical metrics")
            }
        }
    }
    private static func withDiagramFixtureHeights<T>(
        state: UILibraryState, at time: Double, perform: () throws -> T
    ) rethrows -> T {
        try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: time)) {
            try UILibrary.withUpgradeHeight(96 + state.upgradePrompt.contentHeight) {
                try UILibrary.withNavigationHeights(state: state) {
                    try UILibrary.withComponentHeights(state: state, perform: perform)
                }
            }
        }
    }
    private static func diagramRect(_ rect: Rect) -> [Double] {
        [rect.x, rect.y, rect.width, rect.height]
    }
    private static func diagramRowKind(_ kind: UIGantt.Row.Kind) -> String {
        switch kind {
        case .phase(let id): "phase:" + id
        case .task(let id): "task:" + id
        case .workload: "workload"
        case .owner(let id): "owner:" + id
        }
    }
    private static func writeDiagramsPNG(_ image: CGImage, to url: URL) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw RenderError.write }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.write }
        print(url.path)
    }
}
