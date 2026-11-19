import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum MapRunPose: String, CaseIterable {
        case mapUsers = "map-users"
        case mapRevenue = "map-revenue"
        case mapGrowth = "map-growth"
        case mapMetricMid = "map-revenue-transition-mid"
        case mapCountry = "map-country-tooltip"
        case mapRow = "map-row-spotlight"
        case mapHub = "map-hub-tooltip"
        case mapSparse = "map-source-five-markets"
        case mapNoData = "map-no-data"
        case globeStill = "globe-reduced-still"
        case globeAuto = "globe-source-auto-rotation"
        case globeOff = "globe-auto-off"
        case globeRoute = "globe-route-highlight"
        case globeDrag = "globe-mouse-drag"
        case globeMomentum = "globe-momentum"
        case globeTouch = "globe-horizontal-touch-drag"
        case globeReturn = "globe-offscreen-return"
        case otelWaterfall = "run-otel-waterfall"
        case otelTransit = "run-otel-transit"
        case otelLanes = "run-otel-lanes"
        case sdkWaterfall = "run-ai-sdk-waterfall"
        case sdkTransit = "run-ai-sdk-transit"
        case sdkLanes = "run-ai-sdk-lanes"
        case graphWaterfall = "run-langgraph-waterfall"
        case graphTransit = "run-langgraph-transit"
        case graphLanes = "run-langgraph-lanes"
        case otelMid = "run-otel-replay-mid"
        case sdkMid = "run-ai-sdk-replay-mid"
        case graphMid = "run-langgraph-replay-mid"
        case replayComplete = "run-replay-complete"
        case sourceCancellation = "run-source-switch-cancellation"
        case runSelection = "run-span-selection"
        case runScroll = "run-partial-scroll"
        var card: Int {
            switch self {
            case .mapUsers, .mapRevenue, .mapGrowth, .mapMetricMid, .mapCountry, .mapRow, .mapHub,
                .mapSparse, .mapNoData:
                return 139
            case .globeStill, .globeAuto, .globeOff, .globeRoute, .globeDrag, .globeMomentum,
                .globeTouch, .globeReturn:
                return 140
            default: return 141
            }
        }
        var source: UIAgentRunFixtures.Source {
            switch self {
            case .sdkWaterfall, .sdkTransit, .sdkLanes, .sdkMid: return .aiSDK
            case .graphWaterfall, .graphTransit, .graphLanes, .graphMid, .runSelection, .runScroll:
                return .langgraph
            default: return .otel
            }
        }
        var mode: UIAgentRunView.Mode {
            switch self {
            case .otelTransit, .sdkTransit, .graphTransit, .sdkMid, .replayComplete,
                .sourceCancellation, .runSelection, .runScroll:
                return .transit
            case .otelLanes, .sdkLanes, .graphLanes, .graphMid: return .lanes
            default: return .waterfall
            }
        }
        var frames: Int {
            switch self {
            case .mapMetricMid: return 69
            case .globeDrag, .globeTouch: return 52
            case .globeMomentum: return 60
            case .globeReturn: return 90
            case .otelMid: return 210
            case .sdkMid: return 330
            case .graphMid: return 390
            case .replayComplete: return 420
            case .sourceCancellation: return 240
            case .runScroll: return 120
            default: return 90
            }
        }
        var time: Double { Double(frames) / 60 }
        var reduced: Bool {
            if card == 141 {
                return ![.otelMid, .sdkMid, .graphMid, .replayComplete, .sourceCancellation]
                    .contains(self)
            }
            return [.globeStill, .mapSparse, .mapNoData].contains(self)
        }
        var replay: Bool {
            [.otelMid, .sdkMid, .graphMid, .replayComplete, .sourceCancellation].contains(self)
        }
        func available(frame: Int) -> Bool { self != .globeReturn || !(31...60).contains(frame) }
    }
    private enum MapRunRenderError: Error { case invalid(String) }
    private struct MapRunAction: Codable { let frame: Int, kind, value: String }
    private struct MapRunWheel: Codable {
        let frame: Int, inputVertical, inputHorizontal, consumedVertical, consumedHorizontal,
            remainderVertical, remainderHorizontal: Double
    }
    private struct MapRunHit: Codable {
        let value, label, role: String
        let rect: Rect
        let accessibilityOnly, hidden: Bool
        let checked: Bool?
    }
    private struct MapRunMark: Codable {
        let kind, id: String
        let x, y, size, opacity: Double
    }
    private struct MapRunEvidence: Codable {
        let file, pose, theme: String
        let targetCard, frame, pixelWidth, pixelHeight, commandCount, hitCount: Int
        let width, height, time, scroll: Double
        let card, body, readableViewport: Rect
        let sharedHeights: [Int: Double], bounds: [String: Rect]
        let states: [String: String], numbers: [String: Double], flags: [String: Bool],
            deadlines: [String: Double]
        let sourceRun: UIAgentRun?, sourceMapData: [String: [String: Double]]?
        let routeHeads: [Double], capturedMarkers: [MapRunMark], targetHits: [MapRunHit]
        let actions: [MapRunAction], effects: [String], wheels: [MapRunWheel]
        let finiteCommands, balancedClips, targetCardFullyVisible,
            sharedHeightSnapshotVerified: Bool
    }
    private struct MapRunProof: Codable {
        let sourceCommit, rendering, focusVerification, providerScope: String
        let catalogComponentCount, poseCount, expectedPNGCount, actualPNGCount: Int
        let widths: [Int], themes: [String], coverageCards: [Int], outputs: [MapRunEvidence]
    }
    private struct MapRunHistory {
        var actions: [MapRunAction] = [], effects: [String] = [], wheels: [MapRunWheel] = []
        var replayGeneration: UInt64?, staleGenerationRejected = false, hiddenYaw: Double?,
            returnYaw: Double?
    }
    /// Source-only fixture authoring: runtime creates private Metal textures,
    /// encodes the real catalog display list, and writes PNGs. No applications,
    /// windows, desktop capture, native focus or OS input are involved.
    @MainActor static func renderMapRuns(to output: URL, device: MTLDevice) throws {
        guard UILibrary.componentCount >= 142 else {
            throw MapRunRenderError.invalid("Expected map/run cards139–141 in the catalog")
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try checkMapRunRadialStops(
            device: device, proofURL: output.appendingPathComponent("radial-stop-gpu-proof.json"))
        let themes: [ColorTheme] = [.sting, .light], widths = [390.0, 1280.0]
        var evidence: [MapRunEvidence] = []
        for theme in themes {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in widths {
                for pose in MapRunPose.allCases {
                    let height = 1800.0,
                        viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    var state = UILibraryState(), history = MapRunHistory()
                    state.themeLabel = theme.title
                    configureMapRunPose(pose, state: &state)
                    prepareMapRunBackground(&state, width: width, viewport: viewport)
                    var scroll = placeMapRunFrame(
                        &state, width: width, height: height, pose: pose, frame: 0)
                    for frame in 1...pose.frames {
                        scroll = placeMapRunFrame(
                            &state, width: width, height: height, pose: pose, frame: frame)
                        try applyMapRunActions(pose, frame: frame, state: &state, history: &history)
                        drainMapRunEffects(&state, history: &history)
                        scroll = placeMapRunFrame(
                            &state, width: width, height: height, pose: pose, frame: frame)
                        drainMapRunEffects(&state, history: &history)
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = pose.time
                    presentation.hintTime = pose.time
                    presentation.reduceMotion = pose.reduced
                    try withMapRunHeights(state: state, at: pose.time) {
                        let card = UILibrary.card(pose.card, width: width, scroll: scroll)
                        guard
                            let body = UILibrary.mapRunPortBodies(width: width, scroll: scroll)[
                                pose.card],
                            body == Rect(card.x + 20, card.y, card.width - 40, card.height),
                            viewport.contains(card, tolerance: 0.001)
                        else {
                            throw MapRunRenderError.invalid(
                                "Target card not fully placed: " + pose.rawValue)
                        }
                        for index in 139...141 {
                            guard let expected = state.mapRunPorts.heights[index], expected > 0,
                                abs(
                                    UILibrary.card(index, width: width, scroll: scroll).height
                                        - expected) < 0.000001
                            else {
                                throw MapRunRenderError.invalid(
                                    "Shared map/run height disagreement at card\(index)")
                            }
                        }
                        try assertMapRunPose(pose, state: state, history: history)
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            nativeField: false, presentation: presentation)
                        // Encoding before renderer submission rejects NaN/Infinity
                        // in every command and hit, including new mark/gradient data.
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.sortedKeys]
                        _ = try encoder.encode(list)
                        try verifyMapRunClips(list.commands)
                        let targetHits = list.hits.filter {
                            $0.value.hasPrefix(mapRunPrefix(pose.card))
                        }
                        guard !targetHits.isEmpty,
                            targetHits.allSatisfy({
                                [$0.rect.x, $0.rect.y, $0.rect.width, $0.rect.height].allSatisfy(
                                    \.isFinite)
                            }),
                            targetHits.allSatisfy({
                                $0.accessibilityOnly == true
                                    || viewport.contains($0.rect, tolerance: 0.001)
                            })
                        else {
                            throw MapRunRenderError.invalid(
                                "Missing, nonfinite or unclipped target hits: " + pose.rawValue)
                        }
                        let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard image.width == Int(width), image.height == Int(height) else {
                            throw MapRunRenderError.invalid("Unexpected image dimensions")
                        }
                        guard
                            let destination = CGImageDestinationCreateWithURL(
                                output.appendingPathComponent(name) as CFURL,
                                UTType.png.identifier as CFString, 1, nil)
                        else { throw MapRunRenderError.invalid("PNG destination") }
                        CGImageDestinationAddImage(destination, image, nil)
                        guard CGImageDestinationFinalize(destination) else {
                            throw MapRunRenderError.invalid("PNG write")
                        }
                        evidence.append(
                            mapRunEvidence(
                                pose, state: state, file: name, theme: theme.rawValue, width: width,
                                height: height, scroll: scroll, card: card, body: body,
                                viewport: viewport, list: list, pixelWidth: image.width,
                                pixelHeight: image.height, history: history))
                    }
                }
            }
        }
        let expected = MapRunPose.allCases.count * themes.count * widths.count,
            names = Set(evidence.map(\.file))
        let written = try FileManager.default.contentsOfDirectory(
            at: output, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension.lowercased() == "png" }
        let actualNames = Set(written.map(\.lastPathComponent)), actual = written.count
        guard (100...160).contains(expected), evidence.count == expected, names.count == expected,
            actual == expected, actualNames == names,
            Set(evidence.map(\.targetCard)) == Set(139...141)
        else {
            throw MapRunRenderError.invalid("Output PNG set/count does not match authored poses")
        }
        let proof = MapRunProof(
            sourceCommit: UIAgentRunFixtures.commit,
            rendering:
                "Actual \(UILibrary.componentCount)-card root catalog with shared immutable card-height snapshot; production native Metal renderer into private textures; no browser-pixel equivalence claim",
            focusVerification:
                "Logical focus and capture intents recorded only; no native focus, OS pointer capture, editor, desktop or window verification",
            providerScope:
                "Exact recorded OpenTelemetry/AI SDK/LangGraph payloads, deterministic source map data and geographic route fixtures; no network, actual provider, live telemetry or simulated workflow used",
            catalogComponentCount: UILibrary.componentCount, poseCount: MapRunPose.allCases.count,
            expectedPNGCount: expected, actualPNGCount: actual, widths: widths.map(Int.init),
            themes: themes.map(\.rawValue),
            coverageCards: Array(Set(evidence.map(\.targetCard))).sorted(), outputs: evidence)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(proof).write(
            to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Exported \(actual) offscreen map/globe/run PNGs from \(MapRunPose.allCases.count) poses and proof.json; no desktop APIs used."
        )
    }
    private static func mapRunPrefix(_ card: Int) -> String {
        card == 139 ? "diagrams.map." : card == 140 ? "diagrams.globe." : "live-agent-run."
    }
    private static func configureMapRunPose(_ pose: MapRunPose, state: inout UILibraryState) {
        if pose == .mapSparse || pose == .mapNoData {
            let source = UILibraryGeographyFixture.mapData(),
                markets = Set([
                    "United States of America", "United Kingdom", "Germany", "Switzerland", "Japan",
                ])
            let data = pose == .mapNoData ? [:] : source.filter { markets.contains($0.key) }
            state.mapRunPorts.map = UILibraryMapState(
                model: UIWorldMap(
                    data: data, metrics: UILibraryGeographyFixture.mapMetrics,
                    hubs: UILibraryGeographyFixture.mapHubs,
                    names: UILibraryGeographyFixture.mapNames))
        }
        if pose.card == 141 {
            _ = state.mapRunPorts.run.setSource(pose.source, at: 0)
            _ = state.mapRunPorts.run.setView(pose.mode, at: 0)
        }
    }
    private static func prepareMapRunBackground(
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
    @discardableResult private static func placeMapRunFrame(
        _ state: inout UILibraryState, width: Double, height: Double, pose: MapRunPose, frame: Int
    ) -> Double {
        let now = Double(frame) / 60,
            viewport = Rect(0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8),
            full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
        state.mapRunPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport,
                coarse: false))
        var scroll = 0.0
        for _ in 0..<2 {
            let previous = state.mapRunPorts.heights
            scroll = withMapRunHeights(state: state, at: now) {
                let target = UILibrary.navigationScrollTarget(
                    pose.card, width: width, height: height)
                state.mapRunPorts.prepare(
                    .init(
                        bodies: UILibrary.mapRunPortBodies(width: width, scroll: target),
                        viewport: viewport,
                        at: now,
                        available: pose.available(frame: frame),
                        reducedMotion: pose.reduced,
                        coarse: false))
                return target
            }
            state.mapRunPorts.measure(
                .init(
                    fullWidth: full,
                    viewport: viewport,
                    coarse: false))
            if previous == state.mapRunPorts.heights { break }
        }
        return scroll
    }
    private static func applyMapRunActions(
        _ pose: MapRunPose, frame: Int, state: inout UILibraryState, history: inout MapRunHistory
    ) throws {
        let now = Double(frame) / 60
        func record(_ kind: String, _ value: String) {
            history.actions.append(.init(frame: frame, kind: kind, value: value))
        }
        func require(_ value: Bool, _ message: String) throws {
            guard value else { throw MapRunRenderError.invalid(pose.rawValue + ": " + message) }
        }
        if pose.card == 139 {
            if frame == 30, pose == .mapRevenue || pose == .mapGrowth {
                let key = pose == .mapGrowth ? "growth" : "rev"
                let accepted = state.mapRunPorts.activate("diagrams.map.metric." + key, at: now)
                try require(accepted, "metric rejected")
                record("activate", "diagrams.map.metric." + key)
            }
            if frame == 60, pose == .mapMetricMid {
                let accepted = state.mapRunPorts.activate("diagrams.map.metric.rev", at: now)
                try require(accepted, "midpoint metric rejected")
                record("activate", "diagrams.map.metric.rev")
            }
            if frame == 60, pose == .mapCountry {
                guard let body = state.mapRunPorts.preparedBodies[139],
                    let g = state.mapRunPorts.map.layout(in: body),
                    let country = state.mapRunPorts.map.model.world.countries.first(where: {
                        $0.name == "United States of America"
                    }), let point = mapRunInterior(country)
                else { throw MapRunRenderError.invalid("Source country interior") }
                let x = g.map.x + point.x * g.scale, y = g.map.y + point.y * g.scale
                state.mapRunPorts.map.pointerMove(x: x, y: y, in: body, at: now)
                state.hoveredValue = "diagrams.map.map"
                record("exact-contour-pointer", "\(country.id)@\(x),\(y)")
            }
            if frame == 60, pose == .mapRow {
                guard
                    let country = state.mapRunPorts.map.model.world.countries.first(where: {
                        $0.name == "United States of America"
                    })
                else { throw MapRunRenderError.invalid("Source row country") }
                let value = "diagrams.map.row." + country.id
                state.hoveredValue = value
                state.mapRunPorts.hover(value, at: now)
                record("hover", value)
            }
            if frame == 60, pose == .mapHub {
                guard let body = state.mapRunPorts.preparedBodies[139],
                    let g = state.mapRunPorts.map.layout(in: body),
                    let hub = state.mapRunPorts.map.model.hubs.first
                else { throw MapRunRenderError.invalid("Source map hub") }
                let x = g.map.x + hub.x * g.scale, y = g.map.y + hub.y * g.scale
                state.mapRunPorts.map.pointerMove(x: x, y: y, in: body, at: now)
                record("hub-pointer", "London@\(x),\(y)")
            }
        }
        if pose.card == 140 {
            if frame == 30, pose == .globeOff {
                let accepted = state.mapRunPorts.activate("diagrams.globe.auto", at: now)
                try require(accepted, "auto toggle rejected")
                record("activate", "diagrams.globe.auto")
            }
            if frame == 60, pose == .globeRoute {
                state.hoveredValue = "diagrams.globe.route.0"
                state.mapRunPorts.hover(state.hoveredValue, at: now)
                record("hover", "diagrams.globe.route.0")
            }
            if [.globeDrag, .globeMomentum, .globeTouch].contains(pose),
                let body = state.mapRunPorts.preparedBodies[140],
                let layout = state.mapRunPorts.globe.layout(in: body)
            {
                if frame == 45 {
                    let accepted = state.mapRunPorts.globe.beginDrag(
                        x: layout.center.x, y: layout.center.y, in: body, at: now,
                        touch: pose == .globeTouch)
                    try require(accepted, "drag begin rejected")
                    record("logical-drag-begin", pose == .globeTouch ? "touch" : "mouse")
                }
                if frame == 48 {
                    let accepted = state.mapRunPorts.globe.drag(
                        x: layout.center.x + 30,
                        y: layout.center.y + (pose == .globeTouch ? 3 : -10), in: body, at: now)
                    try require(accepted, "drag move rejected")
                    record("logical-drag-move", pose == .globeTouch ? "dx30,dy3" : "dx30,dy-10")
                }
                if frame == 49, pose == .globeMomentum {
                    state.mapRunPorts.globe.endDrag(at: now)
                    record("logical-drag-end", "release into momentum")
                }
            }
            if pose == .globeReturn, frame == 30 {
                history.hiddenYaw = state.mapRunPorts.globe.model.yaw
                record("owner-visibility", "suspend frames31...60")
            }
            if pose == .globeReturn, frame == 61 {
                history.returnYaw = state.mapRunPorts.globe.model.yaw
                record("owner-visibility", "resume without hidden-time catchup")
            }
        }
        if pose.card == 141 {
            if frame == 30, pose.replay {
                let accepted = state.mapRunPorts.run.beginReplay(at: now)
                try require(accepted, "replay rejected")
                history.replayGeneration = state.mapRunPorts.run.generation
                record("replay", "generation\(state.mapRunPorts.run.generation),2×")
            }
            if frame == 120, pose == .sourceCancellation {
                let accepted = state.mapRunPorts.run.setSource(.aiSDK, at: now)
                try require(accepted, "source switch rejected")
                record("source-switch", "ai-sdk")
            }
            if frame == 180, pose == .sourceCancellation, let generation = history.replayGeneration
            {
                let accepted = state.mapRunPorts.run.advanceReplay(at: now, generation: generation)
                history.staleGenerationRejected = !accepted
                try require(!accepted, "stale generation accepted")
                record("stale-generation-rejected", String(generation))
            }
            if frame == 60, pose == .runSelection {
                guard
                    let span = state.mapRunPorts.run.run.spans.first(where: { $0.status == .error })
                else { throw MapRunRenderError.invalid("Recorded error span") }
                let value = "live-agent-run.run.transit.row." + span.id,
                    accepted = state.mapRunPorts.activate(value, at: now)
                try require(accepted, "span selection rejected")
                record("activate", value)
            }
            if pose == .runScroll, [60, 90, 100].contains(frame) {
                let table = state.mapRunPorts.run.view.tableBounds,
                    delta = frame == 60 ? 42.0 : (frame == 90 ? 10000 : 70)
                let result = state.mapRunPorts.run.scrollResult(
                    by: delta, atX: table.x + 10, y: table.y + 50, at: now)
                history.wheels.append(
                    .init(
                        frame: frame, inputVertical: delta, inputHorizontal: 0,
                        consumedVertical: result.consumedVertical,
                        consumedHorizontal: result.consumedHorizontal,
                        remainderVertical: result.remainderVertical,
                        remainderHorizontal: result.remainderHorizontal))
                try require(
                    abs(result.consumedVertical + result.remainderVertical - delta) < 0.000001,
                    "wheel delta lost")
                record(
                    "nested-wheel",
                    "input\(delta),consumed\(result.consumedVertical),outer-remainder\(result.remainderVertical)"
                )
            }
        }
    }
    private static func mapRunInterior(_ country: UIWorldMap.Country) -> UIChartVertex? {
        let strip = country.geometry.strip
        guard strip.count >= 3 else { return nil }
        for i in 2..<strip.count {
            let a = strip[i - 2], b = strip[i - 1], c = strip[i],
                area = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
            if abs(area) > 0.00001 {
                let p = UIChartVertex((a.x + b.x + c.x) / 3, (a.y + b.y + c.y) / 3)
                if country.geometry.contains(p) { return p }
            }
        }
        return nil
    }
    private static func drainMapRunEffects(
        _ state: inout UILibraryState, history: inout MapRunHistory
    ) {
        for effect in state.mapRunPorts.takeEffects() {
            switch effect {
            case .map(.focus(let value)), .globe(.focus(let value)), .run(.focus(let value)):
                state.focusedValue = value
                history.effects.append("logical-focus:" + value)
            case .globe(.capturePointer(let on)):
                history.effects.append("logical-capture-intent:\(on)")
            case .run(.sourceChanged(let source, let generation)):
                history.effects.append("source:\(source.rawValue),generation\(generation)")
            case .run(.viewChanged(let mode)): history.effects.append("view:" + mode.rawValue)
            case .run(.replayStarted(let generation)):
                history.effects.append("replay-start:generation\(generation)")
            case .run(.replayCompleted(let generation)):
                history.effects.append("replay-complete:generation\(generation)")
            case .run(.selection(let selection)):
                history.effects.append("selection:" + String(describing: selection))
            case .run(.announcement(let message)): history.effects.append("announcement:" + message)
            }
        }
    }
    private static func assertMapRunPose(
        _ pose: MapRunPose, state: UILibraryState, history: MapRunHistory
    ) throws {
        let map = state.mapRunPorts.map.model, globe = state.mapRunPorts.globe.model,
            run = state.mapRunPorts.run
        func require(_ value: Bool, _ message: String) throws {
            guard value else { throw MapRunRenderError.invalid(pose.rawValue + ": " + message) }
        }
        if pose.card == 139 {
            try require(
                map.world.countries.count == 175 && map.hubs.count == 8,
                "source world/hub count changed")
            switch pose {
            case .mapRevenue: try require(map.metric == "rev", "revenue metric not selected")
            case .mapMetricMid:
                try require(
                    map.metric == "rev" && map.barProgress(row: 0) > 0
                        && map.barProgress(row: 0) < 1,
                    "metric transition is not at a source midpoint")
            case .mapGrowth: try require(map.metric == "growth", "growth metric not selected")
            case .mapCountry:
                try require(
                    map.hoveredCountry == "United States of America" && map.tooltip != nil,
                    "country contour hover missing")
            case .mapRow:
                try require(
                    map.spotlightCountry == "United States of America", "row spotlight missing")
            case .mapHub: try require(map.tooltip == .hub(0), "hub tooltip missing")
            case .mapSparse:
                try require(
                    map.data.count == 5 && map.ranked.count == 5, "source market subset changed")
            case .mapNoData:
                try require(map.data.isEmpty && map.ranked.isEmpty, "no-data state populated")
            default:
                try require(
                    map.metric == "users" && map.data.count == 107, "default source map changed")
            }
        }
        if pose.card == 140 {
            try require(
                globe.landVectors.count == 2237 && globe.hubs.count == 10
                    && globe.routes.count == 9, "source globe dataset changed")
            switch pose {
            case .globeStill:
                try require(
                    !globe.autoRotate && globe.reducedMotion && !globe.isAnimating,
                    "reduced-motion still not settled")
            case .globeAuto:
                try require(
                    globe.autoRotate && abs(globe.yaw - (-10 * Double.pi / 180)) > 0.01,
                    "source auto rotation missing")
            case .globeOff: try require(!globe.autoRotate, "toggle did not stop auto rotation")
            case .globeRoute: try require(globe.highlightedRoute == 0, "route highlight missing")
            case .globeDrag:
                try require(
                    globe.isDragging && globe.velocityYaw > 0 && globe.velocityPitch < 0,
                    "mouse drag state missing")
            case .globeMomentum:
                try require(
                    !globe.isDragging && globe.isCoasting && globe.velocityYaw > 0,
                    "coast state missing")
            case .globeTouch:
                try require(
                    globe.isDragging && globe.velocityYaw > 0 && globe.velocityPitch == 0,
                    "horizontal touch intent missing")
            case .globeReturn:
                try require(
                    history.hiddenYaw != nil && history.returnYaw != nil
                        && abs(history.hiddenYaw! - history.returnYaw!) < 0.000001,
                    "hidden interval advanced source rotation")
            default: break
            }
        }
        if pose.card == 141 {
            if pose == .sourceCancellation {
                try require(
                    run.source == .aiSDK && run.playback == .recorded
                        && history.staleGenerationRejected, "source generation cancellation failed")
            } else {
                try require(
                    run.source == pose.source && run.mode == pose.mode, "source/view mismatch")
            }
            if [.otelMid, .sdkMid, .graphMid].contains(pose) {
                try require(
                    run.playback == .streaming && run.run.status == .running
                        && run.run.spans.count > 0
                        && run.run.spans.count <= run.recorded.spans.count,
                    "replay midpoint missing")
            } else if pose == .replayComplete {
                try require(
                    run.playback == .replayed && run.run.status == .ok && run.run.spans.count == 12
                        && run.run.events.count == 5 && run.run.totals().durationMs == 5925,
                    "2× completion changed")
            } else if pose != .sourceCancellation {
                try require(
                    run.playback == .recorded && run.run == run.recorded, "recorded fixture changed"
                )
            }
            if pose == .runSelection {
                try require(run.view.selection != nil, "selected span missing")
            }
            if pose == .runScroll {
                try require(
                    history.wheels.count == 3 && history.wheels[0].consumedVertical == 42
                        && history.wheels[1].consumedVertical > 0
                        && history.wheels[1].remainderVertical > 0
                        && history.wheels[2].consumedVertical == 0
                        && history.wheels[2].remainderVertical == 70,
                    "partial wheel boundary state missing")
            }
        }
    }
    private static func verifyMapRunClips(_ commands: [DrawCommand]) throws {
        var depth = 0
        for command in commands {
            switch command {
            case .clip, .clipRounded: depth += 1
            case .unclip:
                depth -= 1
                guard depth >= 0 else { throw MapRunRenderError.invalid("Negative clip depth") }
            default: break
            }
        }
        guard depth == 0 else { throw MapRunRenderError.invalid("Unbalanced clip stack") }
    }
    private static func mapRunEvidence(
        _ pose: MapRunPose, state: UILibraryState, file: String, theme: String, width: Double,
        height: Double, scroll: Double, card: Rect, body: Rect, viewport: Rect, list: DisplayList,
        pixelWidth: Int, pixelHeight: Int, history: MapRunHistory
    ) -> MapRunEvidence {
        let ports = state.mapRunPorts, map = ports.map.model, globe = ports.globe.model,
            run = ports.run
        var bounds: [String: Rect] = [:], marks: [MapRunMark] = [], states: [String: String] = [:],
            numbers: [String: Double] = [:], flags: [String: Bool] = [:],
            deadlines: [String: Double] = [:]
        if let mapBody = ports.preparedBodies[139], let layout = ports.map.layout(in: mapBody) {
            bounds["map"] = layout.map
            bounds["mapMetricControls"] = layout.controls
            bounds["mapList"] = layout.list
            if pose.card == 139 {
                marks = map.hubs.enumerated().map { i, hub in
                    .init(
                        kind: "source-map-hub", id: "\(i):" + hub.name,
                        x: layout.map.x + hub.x * layout.scale,
                        y: layout.map.y + hub.y * layout.scale, size: 5.2 * layout.scale, opacity: 1
                    )
                }
            }
        }
        if let globeBody = ports.preparedBodies[140], let layout = ports.globe.layout(in: globeBody)
        {
            bounds["globe"] = layout.globe
            bounds["globeToggle"] = layout.toggle
            bounds["globeRouteList"] = layout.list
            if pose.card == 140 {
                marks = globe.hubs.enumerated().map { i, hub in
                    let q = globe.projection(globe.hubVectors[i], in: layout)
                    return .init(
                        kind: "projected-source-globe-hub", id: "\(i):" + hub.name, x: q.x, y: q.y,
                        size: 6, opacity: q.z >= 0 ? 1 : 0)
                }
                for command in list.commands {
                    if case .marks(let points, _, _) = command {
                        marks.append(
                            contentsOf: points.prefix(12).enumerated().map { i, p in
                                .init(
                                    kind: "actual-draw-land-mark-sample", id: String(i), x: p.x,
                                    y: p.y, size: p.size, opacity: p.opacity)
                            })
                    }
                }
            }
        }
        bounds["runPanel"] = run.panel
        bounds["runSourceControls"] = run.sourceBounds
        bounds["runViewControls"] = run.viewBounds
        bounds["runTransitTable"] = run.view.tableBounds
        if pose.card == 141, run.mode == .transit {
            let mapRect = Rect(
                run.view.contentBounds.x, run.view.contentBounds.y + 52,
                run.view.contentBounds.width,
                UIAgentTransitMap.height(width: run.view.contentBounds.width))
            let layout = UIAgentTransitMap.layout(
                in: mapRect, horizontalOffset: run.view.horizontal)
            marks = run.view.displayedTransitTokens.compactMap { token in
                guard let point = UIAgentTransitMap.point(on: token.line, distance: token.distance)
                else { return nil }
                let q = layout.screen(.init(point.x, point.y))
                return .init(
                    kind: "actual-run-agent-token", id: token.id, x: q.x, y: q.y,
                    size: 20 * layout.scale, opacity: 1)
            }
        }
        states["mapMetric"] = map.metric
        states["mapHoveredCountry"] = map.hoveredCountry ?? ""
        states["mapSpotlightCountry"] = map.spotlightCountry ?? ""
        states["mapTooltip"] = String(describing: map.tooltip)
        states["mapRanking"] = map.ranked.map { $0.country + "=" + $0.valueText }.joined(
            separator: " | ")
        states["runSource"] = run.source.rawValue
        states["runMode"] = run.mode.rawValue
        states["runPlayback"] = run.playback.rawValue
        states["runStatus"] = run.run.status.rawValue
        states["runSelection"] = String(describing: run.view.selection)
        states["logicalFocus"] = state.focusedValue ?? ""
        states["hoveredValue"] = state.hoveredValue ?? ""
        numbers["worldCountries"] = Double(map.world.countries.count)
        numbers["populatedCountries"] = Double(map.data.count)
        numbers["noDataCountries"] = Double(map.world.countries.count - map.data.count)
        numbers["mapPulseTime"] = map.pulseTime
        numbers["mapFirstBarProgress"] = map.barProgress(row: 0)
        numbers["globeLandSamples"] = Double(globe.landVectors.count)
        numbers["globeYaw"] = globe.yaw
        numbers["globePitch"] = globe.pitch
        numbers["globeVelocityYaw"] = globe.velocityYaw
        numbers["globeVelocityPitch"] = globe.velocityPitch
        numbers["globeAnimationTime"] = globe.animationTime
        numbers["globeHighlightedRoute"] = Double(globe.highlightedRoute ?? -1)
        numbers["globeEntranceOpacity"] = globe.entrance.opacity
        numbers["globeEntranceScale"] = globe.entrance.scale
        numbers["runGeneration"] = Double(run.generation)
        numbers["runSpans"] = Double(run.run.spans.count)
        numbers["runEvents"] = Double(run.run.events.count)
        numbers["runDurationMs"] = run.run.totals().durationMs
        numbers["runInputTokens"] = run.run.totals().tokens.input
        numbers["runOutputTokens"] = run.run.totals().tokens.output
        numbers["runCostUSD"] = run.run.totals().costUsd
        numbers["runVerticalScroll"] = run.view.vertical
        flags["reducedMotion"] = pose.reduced
        flags["coarsePointerFixture"] = false
        flags["touchInputInjected"] = pose == .globeTouch
        flags["mapAnimating"] = map.isAnimating
        flags["globeAnimating"] = globe.isAnimating
        flags["globeAutoRotate"] = globe.autoRotate
        flags["globeDragging"] = globe.isDragging
        flags["globeCoasting"] = globe.isCoasting
        flags["runAnimating"] = run.isAnimating
        flags["staleReplayGenerationRejected"] = history.staleGenerationRejected
        flags["nativeFocusOrInputUsed"] = false
        flags["privateTextureRendering"] = true
        deadlines["aggregate"] = ports.nextDeadline
        deadlines["run"] = run.nextDeadline
        let hits = list.hits.filter { $0.value.hasPrefix(mapRunPrefix(pose.card)) }.map { h in
            MapRunHit(
                value: h.value, label: h.accessibilityLabel ?? "",
                role: h.accessibilityRole?.rawValue ?? "", rect: h.rect,
                accessibilityOnly: h.accessibilityOnly == true,
                hidden: h.accessibilityHidden == true, checked: h.accessibilityChecked)
        }
        return .init(
            file: file, pose: pose.rawValue, theme: theme, targetCard: pose.card,
            frame: pose.frames, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            commandCount: list.commands.count, hitCount: list.hits.count, width: width,
            height: height, time: pose.time, scroll: scroll, card: card, body: body,
            readableViewport: viewport, sharedHeights: UILibrary.componentCardHeights(state: state),
            bounds: bounds, states: states, numbers: numbers, flags: flags, deadlines: deadlines,
            sourceRun: pose.card == 141 ? run.run : nil,
            sourceMapData: pose.card == 139 ? map.data : nil,
            routeHeads: pose.card == 140 ? globe.heads : [], capturedMarkers: marks,
            targetHits: hits, actions: history.actions, effects: history.effects,
            wheels: history.wheels, finiteCommands: true, balancedClips: true,
            targetCardFullyVisible: true, sharedHeightSnapshotVerified: true)
    }
    private static func withMapRunHeights<T>(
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
