import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Metal
@testable import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum EditorWorkflowPose: String, CaseIterable {
        case richDefault = "rich-default"
        case richBubble = "rich-bubble"
        case richLink = "rich-link"
        case richFormatting = "rich-formatting"
        case richSaving = "rich-saving"
        case richSavedMotion = "rich-saved-motion"
        case mentionsEmpty = "mentions-empty"
        case mentionsPeople = "mentions-people"
        case mentionsCommands = "mentions-commands"
        case mentionsChips = "mentions-chips"
        case mentionsTokenMotion = "mentions-token-motion"
        case mentionsSent = "mentions-sent"
        case workflowIdle = "workflow-idle"
        case workflowActive = "workflow-active"
        case workflowQueue = "workflow-queue"
        case workflowAlternate = "workflow-alternate"
        case workflowEmpty = "workflow-empty"
        case workflowPan = "workflow-pan"
        var index: Int {
            rawValue.hasPrefix("rich-") ? 168 : rawValue.hasPrefix("mentions-") ? 169 : 170
        }
        var glass: Bool {
            [Self.richDefault, .richLink, .mentionsChips, .workflowActive].contains(self)
        }
    }
    private struct EditorWorkflowFailure: Error, CustomStringConvertible {
        let description: String
        init(_ s: String) { description = s }
    }
    private static func editorWorkflowCheck(_ value: Bool, _ message: String) throws {
        guard value else { throw EditorWorkflowFailure(message) }
    }
    /// Private-texture rendering only. Editor focus/selection below is an
    /// explicit synthetic model fixture; no native view or responder is created.
    @MainActor static func renderEditorWorkflows(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var evidence: [[String: Any]] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for pose in EditorWorkflowPose.allCases where theme != .glass || pose.glass {
                    var state = UILibraryState()
                    state.navigationSelected = "c\(pose.index)"
                    state.themeLabel = theme.title
                    if pose == .workflowEmpty {
                        state.containerPorts.workflows = try .init(graph: try .init())
                    }
                    var time = 0.0, height = 1100.0, scroll = 0.0, preparedBody = Rect(0, 0, 0, 0)
                    let columns = UILibrary.columns(width: width),
                        usable = UILibrary.contentWidth(width) - UILibrary.inset * 2
                    let full = max(0, usable - 40),
                        column = max(
                            0,
                            (usable - Double(columns - 1) * UILibrary.cardGap) / Double(columns)
                                - 40)
                    func prepare() {
                        let viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                        state.containerPorts.measure(
                            .init(
                                fullWidth: full,
                                columnWidth: column,
                                viewport: viewport,
                                at: time))
                        height = max(
                            1100,
                            ceil(
                                (state.containerPorts.heights[pose.index] ?? 0)
                                    + UILibrary.contentTop + 64))
                        scroll = UILibrary.withComponentHeights(state: state) {
                            UILibrary.navigationScrollTarget(
                                pose.index, width: width, height: height)
                        }
                        let bodies = UILibrary.withComponentHeights(state: state) {
                            UILibrary.containerPortBodies(width: width, scroll: scroll)
                        }
                        preparedBody = bodies[pose.index]!
                        state.containerPorts.prepare(
                            .init(
                                bodies: [pose.index: bodies[pose.index]!],
                                viewport: Rect(
                                    0, UILibrary.contentTop - 8, width,
                                    height - UILibrary.contentTop + 8),
                                at: time,
                                reducedMotion: false))
                    }
                    prepare()
                    time = try applyEditorWorkflowPose(
                        pose, to: &state, body: preparedBody,
                        viewport: Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8))
                    prepare()
                    prepare()
                    try verifyEditorWorkflowPose(pose, state: state)
                    var p = UILibraryPresentation()
                    p.time = time
                    p.hintTime = time
                    let list = UILibrary.withComponentHeights(state: state) {
                        UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            presentation: p)
                    }
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.sortedKeys]
                    _ = try encoder.encode(list.commands)
                    try editorWorkflowCheck(
                        UIDrawingLayer.inspect(list.commands) != nil,
                        "Nonfinite commands: " + pose.rawValue)
                    let card = UILibrary.withComponentHeights(state: state) {
                        UILibrary.card(pose.index, width: width, scroll: scroll)
                    }
                    let viewport = Rect(
                        0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    try editorWorkflowCheck(
                        viewport.contains(card, tolerance: 0.01),
                        "Clipped source card: " + pose.rawValue)
                    for panel in state.containerPorts.richText.overlayPanels
                        + state.containerPorts.mentions.overlayPanels
                    {
                        try editorWorkflowCheck(
                            viewport.contains(panel, tolerance: 0.01), "Clipped editor popup")
                    }
                    let prefix =
                        pose.index == 168
                        ? "forms.richtext."
                        : pose.index == 169 ? "forms.mentions." : "diagrams.workflows."
                    try editorWorkflowCheck(
                        list.hits.contains { $0.value.hasPrefix(prefix) },
                        "Missing real catalog controls")
                    let file = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                    renderer.commands = list.commands
                    let cg = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            output.appendingPathComponent(file) as CFURL,
                            UTType.png.identifier as CFString, 1, nil)
                    else { throw EditorWorkflowFailure("PNG destination") }
                    CGImageDestinationAddImage(destination, cg, nil)
                    try editorWorkflowCheck(
                        CGImageDestinationFinalize(destination), "PNG export failed")
                    let machine = state.containerPorts.workflows.model, engine = machine.engine
                    evidence.append([
                        "file": file, "pose": pose.rawValue, "theme": theme.rawValue,
                        "width": width, "height": height, "time": time, "scroll": scroll,
                        "cardIndex": pose.index, "card": [card.x, card.y, card.width, card.height],
                        "finiteCommands": true, "commandCount": list.commands.count,
                        "hitCount": list.hits.count, "desktopExecution": false,
                        "nativeTextClientExecuted": false,
                        "simulatedEditorSelection": pose.index == 168,
                        "richWords": state.containerPorts.richText.model.document.wordCount,
                        "richHTML": state.containerPorts.richText.model.document.html,
                        "richLinkOpen": state.containerPorts.richText.model.linkDraft != nil,
                        "mentionTokens": state.containerPorts.mentions.model.document.tokens.count,
                        "mentionPopup": state.containerPorts.mentions.model.open,
                        "mentionSent": state.containerPorts.mentions.model.lastSent != nil,
                        "workflowSelected": machine.selected, "workflowJobs": engine.jobs.count,
                        "workflowQueue": engine.queue.count,
                        "workflowLayoutRevision": machine.layoutRevision,
                        "workflowHorizontalOffset": machine.horizontalOffset,
                        "workflowPickerOffset": machine.pickerHorizontalOffset,
                        "workflowQueueOffset": machine.queueHorizontalOffset,
                    ])
                }
            }
        }
        try editorWorkflowCheck(evidence.count == 80, "Expected80 editor/workflow poses")
        let files = try FileManager.default.contentsOfDirectory(
            at: output, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "png" }
        try editorWorkflowCheck(
            Set(files.map(\.lastPathComponent))
                == Set(evidence.compactMap { $0["file"] as? String }),
            "Unexpected render output set")
        let proof: [String: Any] = [
            "status": "passed", "count": 80,
            "sourceCommit": "83a885a0c3893547752ca8f33aea8c3add2ede92", "desktopExecution": false,
            "nativeTextClientExecuted": false, "hardwareFPSClaim": false,
            "scope":
                "Actual catalog commands rendered to private Metal textures. Explicit synthetic editor snapshots and finite workflow clocks, no AppKit views, native focus, OS input, desktop or cursor APIs.",
            "outputs": evidence,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"), options: .atomic)
        print("Exported80 editor/workflow PNGs without desktop APIs.")
    }
    private static func applyEditorWorkflowPose(
        _ pose: EditorWorkflowPose, to state: inout UILibraryState, body: Rect, viewport: Rect
    ) throws -> Double {
        if pose.index == 168 {
            if pose == .richDefault { return 0.7 }
            state.containerPorts.richText.focus("forms.richtext.body", at: 0.1)
            state.focusedValue = "forms.richtext.body"
            let text = state.containerPorts.richText.model.document.plainText,
                range = (text as NSString).range(of: "shipping")
            state.containerPorts.richText.select(.init(range.location, range.length), at: 0.1)
            switch pose {
            case .richBubble: return 0.6
            case .richFormatting:
                try editorWorkflowCheck(
                    state.containerPorts.richText.activate("forms.richtext.tool.bold", at: 0.2),
                    "Bold rejected")
                return 0.7
            case .richLink:
                try editorWorkflowCheck(
                    state.containerPorts.richText.activate("forms.richtext.tool.link", at: 0.2),
                    "Link rejected")
                try editorWorkflowCheck(
                    state.containerPorts.richText.updateField(
                        id: "forms.richtext.link", text: "/docs", at: 0.3), "Link typing rejected")
                return 0.7
            case .richSaving:
                state.containerPorts.richText.setSaveState(.saving, at: 0.2)
                return 0.5
            case .richSavedMotion:
                state.containerPorts.richText.setSaveState(.saving, at: 0.2)
                state.containerPorts.richText.setSaveState(.saved, at: 0.5)
                return 0.56
            default: break
            }
        }
        if pose.index == 169 {
            if pose == .mentionsEmpty { return 0.7 }
            let query = pose == .mentionsCommands ? "/to" : "@al"
            try editorWorkflowCheck(
                state.containerPorts.mentions.updateNative(
                    document: .init(query),
                    selection: NSRange(location: query.utf16.count, length: 0), caret: nil,
                    generation: state.containerPorts.mentions.generation, at: 1),
                "Mention input rejected")
            if pose == .mentionsPeople || pose == .mentionsCommands { return 1.5 }
            try editorWorkflowCheck(
                state.containerPorts.mentions.activate("forms.mentions.option.0", at: 1.1),
                "Mention insertion rejected")
            var doc = state.containerPorts.mentions.model.document
            let appended = doc.replace(
                NSRange(location: doc.utf16Count, length: 0), with: "and /to")
            try editorWorkflowCheck(appended, "Command draft append rejected")
            try editorWorkflowCheck(
                state.containerPorts.mentions.updateNative(
                    document: doc, selection: NSRange(location: doc.utf16Count, length: 0),
                    caret: nil, generation: state.containerPorts.mentions.generation, at: 1.2),
                "Command input rejected")
            try editorWorkflowCheck(
                state.containerPorts.mentions.activate("forms.mentions.option.0", at: 1.3),
                "Command insertion rejected")
            if pose == .mentionsSent {
                try editorWorkflowCheck(
                    state.containerPorts.mentions.activate("forms.mentions.send", at: 1.4),
                    "Send rejected")
                return 1.8
            }
            return pose == .mentionsTokenMotion ? 1.34 : 1.7
        }
        if pose == .workflowIdle || pose == .workflowEmpty { return 0.7 }
        if pose == .workflowQueue {
            state.containerPorts.workflows.updateEngine { engine in
                engine.maxJobs = 0
                for _ in 0..<8 {
                    engine.enqueue(event: "request.received", from: "research", cause: .intake)
                }
            }
            let q = state.containerPorts.workflows.queueViewport
            _ = state.containerPorts.workflows.scrollResult(
                by: 0, horizontal: 10000, x: q.x + 4, y: q.y + 4, at: 0.1)
            return 0.7
        }
        if pose == .workflowAlternate {
            try editorWorkflowCheck(
                state.containerPorts.workflows.activate(
                    "diagrams.workflows.machine.audit", at: 0.1), "Workflow selection rejected")
            return 0.7
        }
        if pose == .workflowPan {
            let r = state.containerPorts.workflows.chartViewport
            _ = state.containerPorts.workflows.scrollResult(
                by: 0, horizontal: 260, x: r.x + 4, y: r.y + 4, at: 0.1)
            return 0.7
        }
        try editorWorkflowCheck(
            state.containerPorts.workflows.activate("diagrams.workflows.fire", at: 0),
            "Fire rejected")
        for frame in 1...195 {
            state.containerPorts.workflows.prepare(
                in: body, viewport: viewport, at: Double(frame) / 30, reducedMotion: false)
        }
        return 6.5
    }

    private static func verifyEditorWorkflowPose(_ pose: EditorWorkflowPose, state: UILibraryState)
        throws
    {
        let r = state.containerPorts.richText, m = state.containerPorts.mentions,
            w = state.containerPorts.workflows.model
        if pose.index == 168 {
            try editorWorkflowCheck(
                r.model.document.plainText.contains("Launch notes"), "Source rich fixture missing")
        }
        switch pose {
        case .richBubble: try editorWorkflowCheck(r.overlayPanel != nil, "Selection bubble missing")
        case .richLink:
            try editorWorkflowCheck(
                r.model.linkDraft == "/docs" && !r.fields.isEmpty, "Link editor missing")
        case .richFormatting:
            try editorWorkflowCheck(r.model.active.contains(.bold), "Selected bold state missing")
        case .richSaving:
            try editorWorkflowCheck(r.model.visibleSaveState == .saving, "Save state missing")
        case .richSavedMotion:
            try editorWorkflowCheck(r.model.visibleSaveState == .saved, "Saved state missing")
        case .mentionsPeople, .mentionsCommands:
            try editorWorkflowCheck(m.model.open && !m.overlayPanels.isEmpty, "Caret popup missing")
        case .mentionsChips, .mentionsTokenMotion:
            try editorWorkflowCheck(
                m.model.document.tokens.count == 2, "Authentic token runs missing")
        case .mentionsSent:
            try editorWorkflowCheck(
                m.model.lastSent != nil && m.model.document.isEmpty, "Send did not clear editor")
        case .workflowEmpty:
            try editorWorkflowCheck(
                w.graph.machines.isEmpty && w.layout.positions.isEmpty,
                "Empty generic graph differs")
        case .workflowQueue:
            try editorWorkflowCheck(
                w.engine.queue.count == 8
                    && abs(w.queueHorizontalOffset - w.maximumQueueOffset) < 0.001,
                "Queued intake/revealed overflow missing")
        case .workflowAlternate:
            try editorWorkflowCheck(w.selected == "audit", "Selected machine differs")
        case .workflowActive:
            try editorWorkflowCheck(!w.engine.jobs.isEmpty, "Generic workflow job missing")
        case .workflowPan:
            try editorWorkflowCheck(
                abs(w.horizontalOffset - min(260, w.maximumHorizontalOffset)) < 0.001,
                "Horizontal source viewport did not clamp to its available content")
        default: break
        }
    }
}
