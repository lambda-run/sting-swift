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
    private enum CompositePose: String, CaseIterable {
        case addressEmpty = "address-empty"
        case addressMinimum = "address-minimum"
        case addressSearch = "address-search"
        case addressNoResults = "address-no-results"
        case addressFill0 = "address-fill-zero"
        case addressFill90 = "address-fill-90ms"
        case addressFill180 = "address-fill-180ms"
        case addressIME = "address-ime"
        case addressEscape = "address-escape"
        case megaProducts = "mega-products"
        case megaSolutions = "mega-solutions"
        case megaResources = "mega-resources"
        case megaMorph = "mega-morph"
        case megaClosed = "mega-closed"
        case megaKeyboard = "mega-spatial-keyboard"
        case canvasCode = "canvas-code"
        case canvasWaiting = "canvas-waiting"
        case canvasDiff = "canvas-diff"
        case canvasStream = "canvas-stream"
        case canvasComplete = "canvas-complete"
        case canvasHistory = "canvas-history"
        case canvasLine = "canvas-line-question"
        case canvasPreview = "canvas-preview-descriptor"
        case canvasFailure = "canvas-failure"
        case canvasRetry = "canvas-retry"
        var card: Int {
            switch self {
            case .addressEmpty, .addressMinimum, .addressSearch, .addressNoResults, .addressFill0,
                .addressFill90, .addressFill180, .addressIME, .addressEscape:
                return 151
            case .megaProducts, .megaSolutions, .megaResources, .megaMorph, .megaClosed,
                .megaKeyboard:
                return 152
            default: return 153
            }
        }
        var prefix: String {
            card == 151 ? "forms.address." : card == 152 ? "navigation.mega." : "ai.canvas."
        }
        var reduced: Bool {
            ![
                Self.addressFill0, .addressFill90, .addressFill180, .megaMorph, .canvasDiff,
                .canvasStream,
            ].contains(self)
        }
        var glass: Bool { self == .addressSearch || self == .megaProducts }
    }
    private struct CompositeFailure: Error, CustomStringConvertible { let description: String }
    private struct CompositeAction: Codable {
        let time: Double, kind, target: String, accepted: Bool
    }
    private struct CompositeField: Codable {
        let id: String, frame, content: Rect, fontSize: Double, generation: UInt64
    }
    private struct CompositeHit: Codable { let id, label: String, rect: Rect, onlyAX, hidden: Bool }
    private struct CompositeEvidence: Codable {
        let file, pose, theme: String, cardIndex, width, height, rootCommands, targetCommands,
            nestedCommands, clipDepth: Int, time, scroll: Double, card, body, viewport: Rect,
            sharedHeights: [Int: Double]
        let states: [String: String], numbers: [String: Double], flags: [String: Bool],
            actions: [CompositeAction], effects: [String], fields: [CompositeField],
            hits: [CompositeHit], previewFile: String?
    }
    private struct CompositeProof: Codable {
        let sourceCommit, rendering, inputScope, previewScope: String, catalogComponentCount, poses,
            expectedPNGCount, actualPNGCount: Int, outputs: [CompositeEvidence]
    }
    // Independently read from the authored rounder fixture:97UTF16 units.
    private static let canvasRounderFirstAddedLine =
        "  .cta { width: 100%; padding: 12px; border: 0; border-radius: 999px; font: 600 14px var(--font);"
    private struct CompositeHistory {
        var time = 0.0, actions: [CompositeAction] = [], effects: [String] = [], selected = 0,
            fillOrigins: [String] = [], copyRequests = 0, focusRequests = 0,
            keyboardPending = false, retryGeneration: UInt64?, providerFailureInjected = false
    }

    @MainActor static func renderCompositePorts(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let proofURL = output.appendingPathComponent("proof.json")
        if FileManager.default.fileExists(atPath: proofURL.path) {
            try FileManager.default.removeItem(at: proofURL)
        }
        guard UILibrary.componentCount >= 154, CompositePose.allCases.count == 25 else {
            throw CompositeFailure(description: "Expected at least154 cards and25 composite poses")
        }
        let widths = [390.0, 1280.0], themes: [ColorTheme] = [.sting, .light, .glass]
        var outputs: [CompositeEvidence] = [], failures: [String] = []
        for theme in themes {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in widths {
                for pose in CompositePose.allCases {
                    if theme == .glass && !pose.glass { continue }
                    do {
                        var state = UILibraryState(), history = CompositeHistory(), height = 1500.0
                        state.themeLabel = theme.title
                        prepareCompositeBackground(&state, width: width, height: height)
                        state.compositePorts.canvas.setPreviewTheme(
                            .init(
                                dark: theme != .light,
                                resolveInk: { palette.resolve($0, reduceTransparency: false) }),
                            at: 0)
                        var scroll = placeComposite(
                            &state, width: width, height: &height, pose: pose, at: 0)
                        try drainComposite(&state, history: &history)
                        try configureComposite(
                            pose, state: &state, history: &history, width: width, height: &height,
                            scroll: &scroll)
                        scroll = placeComposite(
                            &state, width: width, height: &height, pose: pose, at: history.time)
                        try drainComposite(&state, history: &history)
                        try withCompositeHeights(state: state, at: history.time) {
                            let viewport = compositeViewport(width: width, height: height),
                                card = UILibrary.card(pose.card, width: width, scroll: scroll)
                            guard
                                let body = UILibrary.compositePortBodies(
                                    width: width, scroll: scroll)[pose.card],
                                viewport.contains(card, tolerance: 0.01)
                            else {
                                throw CompositeFailure(
                                    description: "Target card is not fully visible")
                            }
                            for index in 151...153 {
                                guard let h = state.compositePorts.heights[index], h > 0,
                                    abs(
                                        UILibrary.card(index, width: width, scroll: scroll).height
                                            - h) < 1e-6
                                else {
                                    throw CompositeFailure(
                                        description: "Shared composite height mismatch at\(index)")
                                }
                            }
                            try assertComposite(pose, state: state, history: history)
                            var presentation = UILibraryPresentation()
                            presentation.time = history.time
                            presentation.hintTime = history.time
                            presentation.reduceMotion = pose.reduced
                            let list = UILibrary.draw(
                                state: state, width: width, height: height, scroll: scroll,
                                nativeField: false, presentation: presentation)
                            var target = DisplayList(width: width, height: height)
                            state.compositePorts.draw(pose.card, in: body, into: &target)
                            state.compositePorts.drawOverlays(viewport: viewport, into: &target)
                            let inspected = try inspectComposite(list.commands),
                                targetInspected = try inspectComposite(target.commands)
                            guard targetInspected.commands < 20_000 else {
                                throw CompositeFailure(
                                    description: "Composite command budget exceeded")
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
                                throw CompositeFailure(
                                    description:
                                        "Missing, nonfinite or unbounded composite hit metadata")
                            }
                            if theme == .glass {
                                guard renderer.backdropBlurRadius > 0,
                                    hasCompositeBackdrop(target.commands)
                                else {
                                    throw CompositeFailure(
                                        description:
                                            "Glass popup has no active native backdrop material")
                                }
                            }
                            let filename = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png",
                                url = output.appendingPathComponent(filename)
                            renderer.commands = list.commands
                            let image = try renderer.image(
                                size: CGSize(width: width, height: height), scale: 1)
                            try writeCompositePNG(image, to: url)
                            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                                let saved = CGImageSourceCreateImageAtIndex(source, 0, nil),
                                saved.width == Int(width), saved.height == Int(height)
                            else {
                                throw CompositeFailure(description: "Saved PNG dimensions mismatch")
                            }
                            var previewFile: String?
                            if pose == .canvasPreview,
                                let descriptor = state.compositePorts.canvas.previewDescriptor
                            {
                                let name =
                                    "\(pose.rawValue)-\(theme.rawValue)-\(Int(width))-sanitized.html"
                                try descriptor.html.write(
                                    to: output.appendingPathComponent(name), atomically: true,
                                    encoding: .utf8)
                                previewFile = name
                            }
                            outputs.append(
                                compositeEvidence(
                                    pose, state: state, history: history, file: filename,
                                    theme: theme.rawValue, width: saved.width, height: saved.height,
                                    scroll: scroll, card: card, body: body, viewport: viewport,
                                    list: list, target: target, hits: hits, inspection: inspected,
                                    previewFile: previewFile))
                        }
                    } catch {
                        failures.append(
                            "\(pose.rawValue) / \(theme.rawValue) / \(Int(width)): \(error)")
                    }
                }
            }
        }
        if !failures.isEmpty {
            let data = try JSONSerialization.data(
                withJSONObject: [
                    "status": "failed", "desktopExecution": false, "failures": failures,
                    "successfulOutputs": outputs.map(\.file),
                ], options: [.prettyPrinted, .sortedKeys])
            try data.write(
                to: output.appendingPathComponent("composite-ports-failures.json"), options: .atomic
            )
            throw CompositeFailure(description: failures.joined(separator: "; "))
        }
        let
            files = try FileManager.default.contentsOfDirectory(
                at: output, includingPropertiesForKeys: nil
            ).filter { $0.pathExtension.lowercased() == "png" },
            expected = (25 * 2 + 2) * widths.count
        guard files.count == expected, outputs.count == expected,
            Set(files.map(\.lastPathComponent)) == Set(outputs.map(\.file)),
            Set(outputs.map(\.cardIndex)) == Set(151...153)
        else {
            throw CompositeFailure(description: "Actual PNG set differs from104 expected outputs")
        }
        let failureFile = output.appendingPathComponent("composite-ports-failures.json")
        if FileManager.default.fileExists(atPath: failureFile.path) {
            try FileManager.default.removeItem(at: failureFile)
        }
        let proof = CompositeProof(
            sourceCommit: "83a885a0c3893547752ca8f33aea8c3add2ede92",
            rendering:
                "Actual UILibrary.draw using the shared catalog height snapshot and production MetalRenderer.image into private textures; full target card is in the adaptive readable viewport. Mega gallery deliberately uses the documented uncontrolled interactive correction; its literal controlled-source contract is separately SDK-tested.",
            inputScope:
                "Pure typed input/effects and deterministic caller time only. Focus, links and clipboard remain intents; no native responder, clipboard, browser, window, application, OS input or cursor acknowledgment is invented.",
            previewScope:
                "The Preview poses save the actual sanitized arbitrary HTML/CSS descriptor. Native Metal chrome honestly shows Preparing preview because no WebKit provider is instantiated or acknowledged. CSS radio/HTML rendering and platform scrolling/focus remain manual or isolated-machine checks; no canned pricing-card rendering substitutes for that provider.",
            catalogComponentCount: UILibrary.componentCount, poses: 25, expectedPNGCount: expected,
            actualPNGCount: files.count, outputs: outputs)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(proof).write(
            to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Exported \(files.count) actual composite PNGs from25 poses; native preview remains an unacknowledged descriptor. No desktop APIs used."
        )
    }
    private static func compositeViewport(width: Double, height: Double) -> Rect {
        Rect(0, UILibrary.contentTop - 8, width, max(0, height - UILibrary.contentTop + 8))
    }
    private static func withCompositeHeights<T>(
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
    private static func prepareCompositeBackground(
        _ state: inout UILibraryState, width: Double, height: Double
    ) {
        let viewport = compositeViewport(width: width, height: height),
            full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(151, width: width).width - 40)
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
        state.dataPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport))
    }
    @discardableResult private static func placeComposite(
        _ state: inout UILibraryState, width: Double, height: inout Double, pose: CompositePose,
        at time: Double
    ) -> Double {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(151, width: width).width - 40)
        var scroll = 0.0
        for _ in 0..<4 {
            let old = state.compositePorts.heights
            state.compositePorts.measure(
                .init(
                    fullWidth: full,
                    columnWidth: column,
                    viewport: compositeViewport(width: width, height: height)))
            height = min(
                10_000,
                max(
                    height,
                    ceil((state.compositePorts.heights[pose.card] ?? 0) + UILibrary.contentTop + 32)
                ))
            scroll = withCompositeHeights(state: state, at: time) {
                let target = UILibrary.navigationScrollTarget(
                    pose.card, width: width, height: height)
                state.compositePorts.prepare(
                    .init(
                        bodies: UILibrary.compositePortBodies(width: width, scroll: target),
                        viewport: compositeViewport(width: width, height: height),
                        at: time,
                        reducedMotion: pose.reduced))
                return target
            }
            if old == state.compositePorts.heights { break }
        }
        return scroll
    }
    private static func compositeRequire(_ value: Bool, _ message: String) throws {
        guard value else { throw CompositeFailure(description: message) }
    }
    private static func compositeStep(
        _ time: Double, _ pose: CompositePose, state: inout UILibraryState,
        history: inout CompositeHistory, width: Double, height: inout Double, scroll: inout Double
    ) throws {
        history.time = time
        scroll = placeComposite(&state, width: width, height: &height, pose: pose, at: time)
        try drainComposite(&state, history: &history)
    }
    private static func compositeAction(
        _ value: String, state: inout UILibraryState, history: inout CompositeHistory,
        at time: Double
    ) throws {
        let accepted = state.compositePorts.activate(value, at: time)
        history.time = time
        history.actions.append(
            .init(time: time, kind: "activate", target: value, accepted: accepted))
        try compositeRequire(accepted, "Rejected action " + value)
        try drainComposite(&state, history: &history)
    }
    private static func addressText(
        _ text: String, composing: Bool = false, state: inout UILibraryState,
        history: inout CompositeHistory, at time: Double
    ) throws {
        guard let f = state.compositePorts.address.fields.first(where: { $0.field == .street })
        else { throw CompositeFailure(description: "Missing prepared Address editor descriptor") }
        let accepted = state.compositePorts.address.updateField(
            id: f.id, text: text, at: time, isComposing: composing, generation: f.generation)
        history.time = time
        history.actions.append(
            .init(
                time: time, kind: composing ? "IME draft" : "field draft", target: text,
                accepted: accepted))
        try compositeRequire(accepted, "Rejected Address field draft")
        try drainComposite(&state, history: &history)
    }
    private static func canvasSend(
        _ prompt: String, state: inout UILibraryState, history: inout CompositeHistory,
        at time: Double
    ) throws {
        guard let f = state.compositePorts.canvas.fields.first else {
            throw CompositeFailure(description: "Missing prepared canvas editor descriptor")
        }
        state.compositePorts.canvas.updateField(
            f.id, text: prompt, generation: f.generation, at: time)
        let accepted = state.compositePorts.canvas.commitField(f.id, at: time)
        history.time = time
        history.actions.append(
            .init(time: time, kind: "field commit", target: prompt, accepted: accepted))
        try compositeRequire(accepted, "Canvas send rejected")
        try drainComposite(&state, history: &history)
    }
    private static func configureComposite(
        _ pose: CompositePose, state: inout UILibraryState, history: inout CompositeHistory,
        width: Double, height: inout Double, scroll: inout Double
    ) throws {
        if pose.card == 151 {
            if pose == .addressEmpty { return }
            try addressText(
                pose == .addressMinimum ? "B" : pose == .addressNoResults ? "zzzz" : "Bahn",
                composing: pose == .addressIME, state: &state, history: &history, at: 0.1)
            if [.addressFill0, .addressFill90, .addressFill180].contains(pose) {
                try compositeAction(
                    "forms.address.option.0", state: &state, history: &history, at: 0.2)
                let time = pose == .addressFill0 ? 0.2 : pose == .addressFill90 ? 0.291 : 0.381
                try compositeStep(
                    time, pose, state: &state, history: &history, width: width, height: &height,
                    scroll: &scroll)
            } else if pose == .addressIME {
                let accepted = state.compositePorts.key(
                    "Enter", focused: "forms.address.street", at: 0.11, isEditing: true,
                    isComposing: true)
                history.time = 0.11
                history.actions.append(
                    .init(
                        time: 0.11, kind: "composition protected Enter",
                        target: "forms.address.street", accepted: accepted))
                try compositeRequire(!accepted, "IME Enter selected an address")
            } else if pose == .addressEscape {
                let accepted = state.compositePorts.key(
                    "Escape", focused: "forms.address.street", at: 0.11, isEditing: true)
                history.time = 0.11
                history.actions.append(
                    .init(
                        time: 0.11, kind: "Escape popup", target: "forms.address.street",
                        accepted: accepted))
                try compositeRequire(accepted, "Address popup did not consume Escape")
            }
            try drainComposite(&state, history: &history)
            return
        }
        if pose.card == 152 {
            try compositeRequire(
                state.compositePorts.mega.seen,
                "Fully visible Mega host did not trigger once60% gate")
            if pose == .megaSolutions || pose == .megaMorph {
                try compositeAction(
                    "navigation.mega.top.1", state: &state, history: &history, at: 0.5)
            }
            if pose == .megaResources {
                try compositeAction(
                    "navigation.mega.top.2", state: &state, history: &history, at: 0.5)
            }
            if pose == .megaClosed {
                state.compositePorts.mega.outside(at: 0.5)
                history.actions.append(
                    .init(time: 0.5, kind: "outside pointer", target: "mega host", accepted: true))
            }
            if pose == .megaKeyboard {
                let accepted = state.compositePorts.key(
                    "ArrowDown", focused: "navigation.mega.top.0", at: 0.5)
                history.actions.append(
                    .init(time: 0.5, kind: "keyboard entry", target: "Products", accepted: accepted)
                )
                try compositeRequire(accepted, "Mega Down entry rejected")
                let first = state.compositePorts.mega.model.id(for: .link(0, "product.0")),
                    spatial = state.compositePorts.key("ArrowRight", focused: first, at: 0.51)
                history.actions.append(
                    .init(time: 0.51, kind: "spatial keyboard", target: first, accepted: spatial))
                try compositeRequire(spatial, "Mega spatial key rejected")
                history.keyboardPending = state.compositePorts.mega.model.pendingFocus != nil
            }
            try compositeStep(
                pose == .megaMorph ? 0.62 : 1.0, pose, state: &state, history: &history,
                width: width, height: &height, scroll: &scroll)
            return
        }
        if pose == .canvasCode { return }
        if pose == .canvasFailure || pose == .canvasRetry {
            var model = UIAICanvasFixtures.model()
            try compositeRequire(
                model.send(UIAICanvasFixtures.scripts[0].prompt, at: 0.01),
                "Pure failure fixture request")
            guard let request = model.pending else {
                throw CompositeFailure(description: "Missing pure failure request")
            }
            try compositeRequire(
                model.fail(
                    generation: request.generation, message: "Injected local provider failure",
                    at: 0.02), "Pure failure completion rejected")
            _ = model.takeEffects()
            state.compositePorts.canvas = .init(model: model)
            history.providerFailureInjected = true
            try compositeStep(
                0.03, pose, state: &state, history: &history, width: width, height: &height,
                scroll: &scroll)
            if pose == .canvasRetry {
                guard
                    let message = state.compositePorts.canvas.model.messages.last(where: {
                        $0.failure != nil
                    })
                else { throw CompositeFailure(description: "Missing real retry row") }
                try compositeAction(
                    "ai.canvas.retry.\(message.id)", state: &state, history: &history, at: 0.04)
                history.retryGeneration = state.compositePorts.canvas.model.pending?.generation
                try compositeStep(
                    0.05, pose, state: &state, history: &history, width: width, height: &height,
                    scroll: &scroll)
            }
            return
        }
        if pose == .canvasLine {
            try compositeAction("ai.canvas.line.0", state: &state, history: &history, at: 0.1)
            try compositeAction("ai.canvas.askLine", state: &state, history: &history, at: 0.11)
            let question = state.compositePorts.canvas.model.draft,
                committed = state.compositePorts.canvas.commitField("ai.canvas.input", at: 0.12)
            history.actions.append(
                .init(
                    time: 0.12, kind: "line question commit", target: question, accepted: committed)
            )
            try compositeRequire(committed, "Source line question commit rejected")
            try compositeStep(
                0.4, pose, state: &state, history: &history, width: width, height: &height,
                scroll: &scroll)
            return
        }
        let prompt =
            pose == .canvasStream
            ? "How does this work?"
            : pose == .canvasPreview
                ? UIAICanvasFixtures.scripts[1].prompt : UIAICanvasFixtures.scripts[0].prompt
        try canvasSend(prompt, state: &state, history: &history, at: 0.1)
        if pose == .canvasWaiting {
            try compositeStep(
                0.4, pose, state: &state, history: &history, width: width, height: &height,
                scroll: &scroll)
            return
        }
        try compositeStep(
            0.81, pose, state: &state, history: &history, width: width, height: &height,
            scroll: &scroll)
        if pose == .canvasDiff {
            guard let edit = state.compositePorts.canvas.model.edit,
                edit.rows.indices.contains(edit.typing), edit.rows[edit.typing].kind == .added,
                edit.rows[edit.typing].text == canvasRounderFirstAddedLine,
                canvasRounderFirstAddedLine.utf16.count == 97
            else {
                throw CompositeFailure(
                    description: "Rounder fixture did not begin with the exact97-unit added CTA row"
                )
            }
            // Source900UTF16 units/s: one20ms frame types18/97units, before
            // any row boundary. Repeated same-time preparation adds no frame.
            try compositeStep(
                0.83, pose, state: &state, history: &history, width: width, height: &height,
                scroll: &scroll)
        } else if pose == .canvasStream {
            try compositeStep(
                0.84, pose, state: &state, history: &history, width: width, height: &height,
                scroll: &scroll)
        }
        if pose == .canvasHistory {
            try compositeAction("ai.canvas.previous", state: &state, history: &history, at: 0.9)
        }
        if pose == .canvasPreview {
            try compositeAction("ai.canvas.mode.preview", state: &state, history: &history, at: 0.9)
        }
        try compositeStep(
            pose == .canvasDiff ? history.time : max(history.time, 0.84), pose, state: &state,
            history: &history, width: width, height: &height, scroll: &scroll)
    }
    private static func drainComposite(
        _ state: inout UILibraryState, history: inout CompositeHistory
    ) throws {
        for _ in 0..<4 {
            let effects = state.compositePorts.takeEffects()
            if effects.isEmpty { return }
            for effect in effects {
                switch effect {
                case .address(let e):
                    switch e {
                    case .selected(let r):
                        history.selected += 1
                        history.effects.append("selected " + r.street)
                    case .valuesChanged(_, let origin):
                        history.fillOrigins.append(String(describing: origin))
                        history.effects.append("Address values " + String(describing: origin))
                    case .focus(let f):
                        history.focusRequests += 1
                        history.effects.append("Address focus intent " + f.rawValue)
                    case .reveal: history.effects.append("Address reveal intent")
                    case .announce(let t): history.effects.append("announce " + t)
                    }
                case .mega(let e):
                    switch e {
                    case .openChanged(let v):
                        history.effects.append("Mega open proposal " + (v ?? "closed"))
                    case .focus(let id):
                        history.focusRequests += 1
                        history.effects.append("Mega focus intent " + id)
                    case .reveal: history.effects.append("Mega reveal intent")
                    case .link: history.effects.append("safe link intent only")
                    case .action(let id): history.effects.append("Mega action intent " + id)
                    }
                case .canvas(let e):
                    switch e {
                    case .focus(let id, _):
                        history.focusRequests += 1
                        history.effects.append("Canvas focus intent " + id)
                    case .reveal: history.effects.append("Canvas reveal intent")
                    case .copy(_, let text):
                        history.copyRequests += 1
                        history.effects.append(
                            "clipboard intent \(text.utf16.count) UTF16 units; not written")
                    case .announcement(let t): history.effects.append("announce " + t)
                    case .error(let t): history.effects.append("error " + t)
                    case .cancelRequest: history.effects.append("cancel provider generation")
                    case .respond, .explain:
                        throw CompositeFailure(
                            description:
                                "Gallery source provider effect escaped its controlled local scheduler"
                        )
                    }
                }
            }
        }
        throw CompositeFailure(description: "Composite effects did not settle")
    }
    private static func assertComposite(
        _ pose: CompositePose, state: UILibraryState, history: CompositeHistory
    ) throws {
        let a = state.compositePorts.address.model, m = state.compositePorts.mega.model,
            c = state.compositePorts.canvas.model
        switch pose {
        case .addressEmpty:
            try compositeRequire(a.values.street.isEmpty && !a.shown, "Empty Address fixture")
        case .addressMinimum:
            try compositeRequire(
                a.values.street == "B" && !a.shown && a.matches.isEmpty,
                "Address minimum2 UTF16 query")
        case .addressSearch:
            try compositeRequire(
                a.shown && a.matches.count == 2 && a.matches[0].city == "Zürich",
                "Exact local Bahn fixture")
        case .addressNoResults:
            try compositeRequire(
                a.shown && a.matches.isEmpty, "Address No matching addresses state")
        case .addressFill0, .addressFill90, .addressFill180:
            try compositeRequire(
                history.selected == 1 && a.values.street == "Bahnhofstrasse 21"
                    && a.values.city == "Zürich" && !a.shown, "Address picked record/zero callback")
            try compositeRequire(
                a.values.postcode == (pose == .addressFill0 ? "" : "8001")
                    && a.values.country == (pose == .addressFill180 ? "Switzerland" : ""),
                "Address90/180ms callback ordering")
            try compositeRequire(
                history.fillOrigins.contains(where: { $0.contains("selection") })
                    && history.fillOrigins.contains(where: { $0.contains("autofill") }),
                "Address selected and delayed value effects missing")
        case .addressIME:
            try compositeRequire(
                a.shown && a.values.street == "Bahn" && history.selected == 0,
                "IME selected an address")
        case .addressEscape:
            try compositeRequire(
                !a.shown && a.values.street == "Bahn", "Address Escape did not preserve draft")
        case .megaProducts, .megaKeyboard:
            try compositeRequire(
                m.current == 0 && state.compositePorts.mega.seen, "Mega Products once gate")
            if pose == .megaKeyboard {
                try compositeRequire(
                    history.keyboardPending && history.focusRequests > 0 && m.focused == nil,
                    "Keyboard focus was not retained as unacknowledged intent")
            }
        case .megaSolutions, .megaMorph:
            try compositeRequire(m.current == 1, "Mega Solutions switch")
            if pose == .megaMorph {
                try compositeRequire(m.isAnimating, "Mega interrupted motion pose not animated")
            }
        case .megaResources: try compositeRequire(m.current == 2, "Mega Resources switch")
        case .megaClosed:
            try compositeRequire(
                m.current == nil && m.shown == nil && state.compositePorts.mega.seen,
                "Mega close unexpectedly replayed once gate")
        case .canvasCode:
            try compositeRequire(
                c.shownCode == UIAICanvasFixtures.initial && c.versions.count == 1,
                "Exact canvas initial fixture")
        case .canvasWaiting:
            try compositeRequire(
                c.busy && c.pending != nil && c.messages.last?.dots == true
                    && c.versions.count == 1, "Canvas700ms local wait")
        case .canvasDiff:
            guard let edit = c.edit, edit.phase == .type, edit.rows.indices.contains(edit.typing)
            else {
                throw CompositeFailure(
                    description: "Canvas diff pose is not in the actual type phase")
            }
            let row = edit.rows[edit.typing], length = row.text.utf16.count
            try compositeRequire(
                row.kind == .added && row.text == canvasRounderFirstAddedLine && length == 97
                    && edit.characters > 0 && edit.characters < Double(length)
                    && abs(edit.characters - 18) < 1e-6 && c.versions.count == 1 && c.busy,
                "Canvas diff pose is not a positive partial18/97UTF16 CTA line")
        case .canvasStream:
            try compositeRequire(
                c.edit == nil && c.messages.last?.streaming == true
                    && (c.messages.last?.shownUTF16 ?? 0) > 0 && c.busy,
                "Canvas reply stream is not incremental")
        case .canvasComplete:
            try compositeRequire(
                c.versions.last == UIAICanvasFixtures.scripts[0].code && c.versions.count == 2
                    && !c.busy, "Canvas whole authored target completion")
        case .canvasHistory:
            try compositeRequire(
                c.current == 0 && c.shownCode == UIAICanvasFixtures.initial
                    && c.versions.count == 2, "Canvas history lost authored versions")
        case .canvasLine:
            try compositeRequire(
                c.pending?.context.line == 1 && c.versions.count == 1 && history.focusRequests > 0,
                "Canvas source line question context/pending focus")
        case .canvasPreview:
            guard let descriptor = state.compositePorts.canvas.previewDescriptor else {
                throw CompositeFailure(
                    description: "Actual arbitrary HTML preview descriptor missing")
            }
            try compositeRequire(
                c.view == .preview && !c.previewReady
                    && descriptor.sanitizedHTML.contains("type=\"radio\"")
                    && descriptor.csp.contains("script-src 'none'")
                    && descriptor.csp.contains("connect-src 'none'") && !descriptor.allowRemote,
                "Canvas preview descriptor/CSP/source pure-CSS toggle")
        case .canvasFailure:
            try compositeRequire(
                history.providerFailureInjected && c.messages.contains { $0.failure != nil }
                    && !c.busy, "Canvas genuine failure/retry row missing")
        case .canvasRetry:
            try compositeRequire(
                history.providerFailureInjected && history.retryGeneration != nil
                    && c.pending?.generation == history.retryGeneration && c.busy,
                "Canvas generation-keyed retry missing")
        }
        try compositeRequire(
            a.focused == nil && m.focused == nil && c.focusedID == nil && !c.previewReady
                && c.copyNote == nil && history.copyRequests == 0,
            "Headless pose falsely acknowledged native focus/clipboard/preview")
    }
    private static func inspectComposite(_ commands: [DrawCommand]) throws -> (
        commands: Int, depth: Int
    ) {
        _ = try JSONEncoder().encode(commands)
        guard let inspected = UIDrawingLayer.inspect(commands) else {
            throw CompositeFailure(description: "Invalid finite nested drawing tree")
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
                    try compositeRequire(depth >= 0, "Negative clip depth")
                case .layer(let layer):
                    try compositeRequire(
                        layer.rasterPlan(scaleX: 1, scaleY: 1) != nil, "Invalid retained layer plan"
                    )
                    stack.append(layer.commands)
                default: break
                }
            }
            try compositeRequire(depth == 0, "Unbalanced nested clips")
        }
        return (inspected.commandCount, maximum)
    }
    private static func hasCompositeBackdrop(_ commands: [DrawCommand]) -> Bool {
        for command in commands {
            switch command {
            case .backdrop: return true
            case .layer(let l): if hasCompositeBackdrop(l.commands) { return true }
            default: break
            }
        }
        return false
    }
    private static func writeCompositePNG(_ image: CGImage, to url: URL) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CompositeFailure(description: "PNG destination") }
        CGImageDestinationAddImage(destination, image, nil)
        try compositeRequire(CGImageDestinationFinalize(destination), "PNG write")
    }
    private static func compositeEvidence(
        _ pose: CompositePose, state: UILibraryState, history: CompositeHistory, file: String,
        theme: String, width: Int, height: Int, scroll: Double, card: Rect, body: Rect,
        viewport: Rect, list: DisplayList, target: DisplayList, hits: [HitRegion],
        inspection: (commands: Int, depth: Int), previewFile: String?
    ) -> CompositeEvidence {
        let a = state.compositePorts.address.model, m = state.compositePorts.mega.model,
            c = state.compositePorts.canvas.model
        let fields =
            pose.card == 151
            ? state.compositePorts.address.fields.map {
                CompositeField(
                    id: $0.id, frame: $0.frame, content: $0.contentFrame, fontSize: $0.fontSize,
                    generation: $0.generation)
            }
            : pose.card == 153
                ? state.compositePorts.canvas.fields.map {
                    CompositeField(
                        id: $0.id, frame: $0.frame, content: $0.contentFrame, fontSize: $0.fontSize,
                        generation: $0.generation)
                } : []
        let states = [
            "street": a.values.street, "city": a.values.city, "postcode": a.values.postcode,
            "country": a.values.country, "megaCurrent": m.current.map(String.init) ?? "closed",
            "megaShown": m.shown.map(String.init) ?? "none", "canvasView": c.view.rawValue,
            "canvasPhase": c.edit?.phase.rawValue ?? "none",
            "canvasLastReply": c.messages.last?.shownText ?? "",
        ]
        let numbers: [String: Double] = [
            "matches": Double(a.matches.count), "addressSelectedEffects": Double(history.selected),
            "megaPanelScroll": m.panelScroll, "megaOpacity": m.opacity,
            "canvasVersions": Double(c.versions.count), "canvasCurrent": Double(c.current),
            "canvasCodeScroll": c.codeVertical, "canvasLogScroll": c.logVertical,
            "canvasMessages": Double(c.messages.count),
            "canvasTypingCharacters": c.edit?.characters ?? 0,
            "canvasTypingRowUTF16": Double(
                c.edit.flatMap { edit in
                    edit.rows.indices.contains(edit.typing)
                        ? edit.rows[edit.typing].text.utf16.count : nil
                } ?? 0), "canvasReplyShownUTF16": Double(c.messages.last?.shownUTF16 ?? 0),
            "focusIntents": Double(history.focusRequests),
            "previewHTMLBytes": Double(
                state.compositePorts.canvas.previewDescriptor?.html.utf8.count ?? 0),
        ]
        let flags = [
            "injectedLocalProviderFailure": history.providerFailureInjected,
            "addressShown": a.shown, "megaSeenOnce": state.compositePorts.mega.seen,
            "canvasBusy": c.busy,
            "canvasPreviewDescriptor": state.compositePorts.canvas.previewDescriptor != nil,
            "nativeResponderAcknowledged": false, "clipboardWritten": false,
            "nativePreviewRendered": false, "previewProviderAcknowledged": false,
            "finiteNestedCommands": true, "balancedNestedClips": true, "sharedHeightSnapshot": true,
            "targetFullyVisible": true,
        ]
        return .init(
            file: file, pose: pose.rawValue, theme: theme, cardIndex: pose.card, width: width,
            height: height, rootCommands: list.commands.count,
            targetCommands: target.commands.count, nestedCommands: inspection.commands,
            clipDepth: inspection.depth, time: history.time, scroll: scroll, card: card, body: body,
            viewport: viewport, sharedHeights: UILibrary.componentCardHeights(state: state),
            states: states, numbers: numbers, flags: flags, actions: history.actions,
            effects: history.effects, fields: fields,
            hits: hits.map {
                .init(
                    id: $0.value, label: $0.accessibilityLabel ?? "", rect: $0.rect,
                    onlyAX: $0.accessibilityOnly == true, hidden: $0.accessibilityHidden == true)
            }, previewFile: previewFile)
    }
}
