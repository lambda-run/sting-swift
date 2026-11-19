import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Metal
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum AIPose: String, CaseIterable {
        case liveDefault = "live-default"
        case liveStream = "live-stream"
        case liveApproval = "live-approval"
        case liveError = "live-error"
        case liveHistory = "live-history"
        case liveAttachments = "live-attachments"
        case liveEnter = "live-enter"
        case liveModel = "live-model"
        case chatChart = "chat-chart"
        case chatCode = "chat-code"
        case chatTable = "chat-table"
        case composerDefault = "composer-default"
        case composerSettings = "composer-settings"
        case composerConnectors = "composer-connectors"
        case composerQueue = "composer-queue"
        case composerApproval = "composer-approval"
        case voiceListening = "voice-listening"
        case voiceFinal = "voice-final"
        var index: Int {
            rawValue.hasPrefix("live-")
                ? 173
                : rawValue.hasPrefix("chat-") ? 174 : rawValue.hasPrefix("composer-") ? 175 : 176
        }
        var glass: Bool {
            [
                Self.liveApproval, .liveAttachments, .liveModel, .chatCode, .composerSettings,
                .composerQueue,
            ].contains(self)
        }
    }
    private struct AIRenderFailure: Error { let message: String }
    private static func aiCheck(_ value: Bool, _ message: String) throws {
        if !value { throw AIRenderFailure(message: message) }
    }
    @MainActor static func renderAIComponents(to output: URL, device: MTLDevice) async throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var records: [[String: Any]] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            let previewBytes = (0..<32 * 32).flatMap { pixel -> [UInt8] in
                let x = pixel % 32, y = pixel / 32
                return [UInt8(40 + x * 5), UInt8(70 + y * 4), UInt8(180 - (x + y)), 255]
            }
            renderer.prepareImage(
                .init(bytes: Data(previewBytes), width: 32, height: 32),
                key: "ai.gallery.attachment")
            for width in [390.0, 1280.0] {
                for pose in AIPose.allCases where theme != .glass || pose.glass {
                    var state = UILibraryState()
                    state.navigationSelected = "c\(pose.index)"
                    state.themeLabel = theme.title
                    var time = 0.0, height = 1400.0, scroll = 0.0, chunkCount = 0
                    let columns = UILibrary.columns(width: width),
                        usable = UILibrary.contentWidth(width) - UILibrary.inset * 2
                    func prepare() {
                        state.containerPorts.measure(
                            .init(
                                fullWidth: max(0, usable - 40),
                                columnWidth: max(
                                    0,
                                    (usable - Double(columns - 1) * UILibrary.cardGap)
                                        / Double(columns)
                                        - 40),
                                viewport: Rect(0, 164, width, height - 164),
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
                        state.containerPorts.prepare(
                            .init(
                                bodies: [pose.index: bodies[pose.index]!],
                                viewport: Rect(0, 164, width, height - 164),
                                overlayViewport: Rect(0, 0, width, height),
                                at: time))
                    }
                    func advance(to target: Double) {
                        while time < target {
                            time = min(target, time + 1.0 / 30)
                            prepare()
                        }
                    }
                    prepare()
                    switch pose {
                    case .liveStream, .liveApproval, .liveError:
                        let choice = pose == .liveApproval ? 1 : pose == .liveError ? 3 : 0
                        try aiCheck(
                            state.containerPorts.liveChat.activate(
                                "ai.live-chat.suggestion.\(choice)", at: 0.1),
                            "Live suggestion rejected")
                        let effects = state.containerPorts.liveChat.takeEffects()
                        let request = effects.compactMap { effect -> UIAIChatState.Request? in
                            if case .chat(.send(let request)) = effect { return request }
                            return nil
                        }.first
                        guard let request else {
                            throw AIRenderFailure(message: "Missing real stream request")
                        }
                        // Actual asynchronous source fixture, without a provider or
                        // network. Partial frames deliberately stop consuming early.
                        var streamFailure: UIAIChatError?
                        do {
                            for try await chunk in UILibraryLiveChatState.makeDemoStream(
                                messages: request.messages, delayScale: 0)
                            {
                                state.containerPorts.liveChat.providerEvent(
                                    .chunk(generation: request.generation, chunk), at: 0.2)
                                chunkCount += 1
                                if pose == .liveStream, chunkCount >= 12 { break }
                            }
                        } catch {
                            guard pose == .liveError else { throw error }
                            streamFailure =
                                (error as? UIAIChatError) ?? .provider(error.localizedDescription)
                        }
                        if pose != .liveStream {
                            state.containerPorts.liveChat.providerEvent(
                                .end(generation: request.generation, error: streamFailure), at: 0.3)
                        }
                        time = 1
                    case .liveModel:
                        try aiCheck(
                            state.containerPorts.liveChat.activate("ai.live-chat.model", at: 0.1),
                            "Model menu rejected")
                        time = 0.8
                    case .liveHistory:
                        try aiCheck(
                            state.containerPorts.liveChat.activate("ai.live-chat.older", at: 0.1),
                            "Older history rejected")
                        try aiCheck(
                            state.containerPorts.liveChat.activate("ai.live-chat.older", at: 0.2),
                            "Second history batch rejected")
                        time = 1
                    case .liveAttachments:
                        let files: [UIAIFilePart] = [
                            .init(
                                id: "gallery-image", name: "Launch moodboard.png",
                                mediaType: "image/png", size: 524288),
                            .init(
                                id: "gallery-pdf", name: "Brief.pdf", mediaType: "application/pdf",
                                size: 24576),
                        ]
                        try aiCheck(
                            state.containerPorts.liveChat.addFiles(files, at: 0.1),
                            "Attachment fixture rejected")
                        state.containerPorts.liveChat.setAttachmentPreview(
                            id: "gallery-image", key: "ai.gallery.attachment",
                            generation: state.containerPorts.liveChat.generation, at: 0.1)
                        try aiCheck(
                            state.containerPorts.liveChat.updateField(
                                id: "ai.live-chat.message", text: "Here are the launch assets",
                                at: 0.1), "Attachment message rejected")
                        try aiCheck(
                            state.containerPorts.liveChat.activate("ai.live-chat.send", at: 0.2),
                            "Attachment send rejected")
                        time = 0.21
                        prepare()
                        time = 0.8
                    case .liveEnter:
                        try aiCheck(
                            state.containerPorts.liveChat.updateField(
                                id: "ai.live-chat.message", text: "Show me the launch plan", at: 0.1
                            ), "Entrance draft rejected")
                        try aiCheck(
                            state.containerPorts.liveChat.activate("ai.live-chat.send", at: 0.2),
                            "Entrance send rejected")
                        time = 0.21
                        prepare()
                        time = 0.28
                    case .chatCode, .chatTable:
                        let text =
                            pose == .chatCode ? "Write a retry snippet" : "Top customers table"
                        try aiCheck(
                            state.containerPorts.chat.updateField(
                                id: "ai.chat.message", text: text, at: 0.1), "Chat draft rejected")
                        try aiCheck(
                            state.containerPorts.chat.activate("ai.chat.send", at: 0.2),
                            "Chat send rejected")
                        time = 0.3
                        prepare()
                        advance(to: 8)
                    case .composerSettings, .composerConnectors:
                        try aiCheck(
                            state.containerPorts.composer.activate(
                                pose == .composerSettings
                                    ? "ai.composer.settings" : "ai.composer.connectors", at: 0.1),
                            "Composer panel rejected")
                        time = 0.8
                    case .composerQueue, .composerApproval:
                        state.containerPorts.composer.updateField(
                            "ai.composer.input",
                            text: pose == .composerApproval
                                ? "Send invoice reminder" : "Summarise the invoice", at: 0.1)
                        try aiCheck(
                            state.containerPorts.composer.activate("ai.composer.send", at: 0.2),
                            "Composer send rejected")
                        time = 0.25
                        prepare()
                        if pose == .composerQueue {
                            state.containerPorts.composer.updateField(
                                "ai.composer.input", text: "Then draft the next steps", at: 0.3)
                            try aiCheck(
                                state.containerPorts.composer.activate(
                                    "ai.composer.send", at: 0.31), "Composer queue rejected")
                            time = 0.4
                        } else {
                            advance(to: 8)
                        }
                    case .voiceListening, .voiceFinal:
                        try aiCheck(
                            state.containerPorts.voice.activate("ai.voice.toggle", at: 0.1),
                            "Voice preview start rejected")
                        time = pose == .voiceListening ? 0.9 : 2.4
                        prepare()
                        if pose == .voiceFinal {
                            try aiCheck(
                                state.containerPorts.voice.activate("ai.voice.toggle", at: 2.5),
                                "Voice preview stop rejected")
                            time = 3
                        }
                    default: time = 1
                    }
                    prepare()
                    prepare()
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    let list = UILibrary.withComponentHeights(state: state) {
                        UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            presentation: presentation)
                    }
                    try validateFiniteDrawing(list)
                    let
                        card = UILibrary.withComponentHeights(state: state) {
                            UILibrary.card(pose.index, width: width, scroll: scroll)
                        }, viewport = Rect(0, 164, width, height - 164)
                    try aiCheck(viewport.contains(card, tolerance: 0.01), "AI target card clipped")
                    for panel in state.containerPorts.aiOverlayPanels {
                        try aiCheck(viewport.contains(panel, tolerance: 0.01), "AI popup clipped")
                    }
                    if pose == .liveHistory {
                        try aiCheck(
                            state.containerPorts.liveChat.chat.messages.count == 402,
                            "Expected two exact history batches")
                        try aiCheck(
                            state.containerPorts.liveChat.layout?.conversation.virtualized == true
                                && (state.containerPorts.liveChat.layout?.conversation.items.count
                                    ?? 100) < 40,
                            "History was not virtualized")
                    }
                    if pose == .composerQueue {
                        try aiCheck(
                            !state.containerPorts.composer.model.queue.isEmpty,
                            "Missing queued follow-up")
                    }
                    if pose == .composerApproval {
                        try aiCheck(
                            list.hits.contains { $0.value.hasPrefix("ai.composer.approve.") },
                            "Composer approval controls have not appeared")
                    }
                    if pose == .chatCode {
                        try aiCheck(
                            list.hits.contains { $0.value.hasSuffix(".code.copy") },
                            "Chat code viewer has not appeared")
                    }
                    if pose == .liveApproval {
                        try aiCheck(
                            state.containerPorts.liveChat.chat.messages.contains {
                                $0.parts.contains {
                                    if case .tool(let t) = $0 {
                                        return t.state == .awaitingApproval
                                    }
                                    return false
                                }
                            }, "Missing real tool approval")
                    }
                    if pose == .liveAttachments {
                        try aiCheck(
                            state.containerPorts.liveChat.chat.messages.last?.parts.filter {
                                if case .file = $0 { return true }
                                return false
                            }.count == 2, "Sent attachments disappeared")
                        try aiCheck(
                            state.containerPorts.liveChat.attachmentPreviewKeys["gallery-image"]
                                == "ai.gallery.attachment", "Sent image lost its prepared preview")
                        try aiCheck(
                            list.commands.contains {
                                if case .preparedImage(_, let key, _) = $0 {
                                    return key == "ai.gallery.attachment"
                                }
                                return false
                            }, "Sent image tile did not draw")
                    }
                    if pose == .liveEnter {
                        try aiCheck(
                            state.containerPorts.liveChat.isAnimating,
                            "Message entrance has no finite animation")
                    }
                    if pose == .voiceFinal {
                        try aiCheck(
                            state.containerPorts.voice.model.displayText
                                == "“Move the meeting to three”", "Voice final transcript lost")
                    }
                    let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                    renderer.commands = list.commands
                    let image = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            output.appendingPathComponent(name) as CFURL,
                            UTType.png.identifier as CFString, 1, nil)
                    else { throw AIRenderFailure(message: "PNG destination") }
                    CGImageDestinationAddImage(destination, image, nil)
                    try aiCheck(CGImageDestinationFinalize(destination), "PNG export")
                    records.append([
                        "file": name, "pose": pose.rawValue, "card": pose.index,
                        "theme": theme.rawValue, "width": width, "height": height,
                        "commands": list.commands.count, "hits": list.hits.count,
                        "finiteCommands": true, "localAsyncChunks": chunkCount,
                        "liveMessages": state.containerPorts.liveChat.chat.messages.count,
                        "mountedLiveRows": state.containerPorts.liveChat.layout?.conversation.items
                            .count ?? 0,
                        "composerQueued": state.containerPorts.composer.model.queue.count,
                        "voiceListening": state.containerPorts.voice.model.listening,
                        "desktopExecution": false, "nativeTextClientExecuted": false,
                        "microphoneCapture": false, "networkCalls": false,
                    ])
                }
            }
        }
        try aiCheck(records.count == 84, "Expected84 source AI frames")
        let proof: [String: Any] = [
            "status": "passed", "count": records.count, "desktopExecution": false,
            "nativeTextClientExecuted": false, "microphoneCapture": false, "networkCalls": false,
            "scope":
                "Actual catalog commands, real local asynchronous source chunks and pure source clock fixtures rendered into private Metal textures. No native input, clipboard, window or external tool execution.",
            "outputs": records,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"))
        print(
            "Exported \(records.count) AI component PNGs without desktop interaction or external providers."
        )
    }
}
