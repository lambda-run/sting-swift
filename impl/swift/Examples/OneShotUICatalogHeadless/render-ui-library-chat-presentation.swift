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
    private enum ChatPose: String, CaseIterable {
        case header = "header"
        case sentEntry = "sent-entry"
        case draftEntry = "draft-entry"
        case draftExit = "draft-exit"
        case typing = "typing"
        case blocked = "blocked"
        case scriptedTyping = "scripted-typing"
        var card: Int { self == .scriptedTyping ? 174 : 173 }
    }
    private struct ChatPoseFailure: Error { let message: String }
    private static func checkChat(_ value: Bool, _ message: String) throws {
        if !value { throw ChatPoseFailure(message: message) }
    }
    @MainActor static func renderChatPresentation(to output: URL, device: MTLDevice) throws {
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
            var bytes: [UInt8] = []
            for pixel in 0..<1024 {
                let red = UInt8(40 + (pixel % 32) * 5), green = UInt8(70 + (pixel / 32) * 4)
                bytes.append(contentsOf: [red, green, 150, 255])
            }
            renderer.prepareImage(
                .init(bytes: Data(bytes), width: 32, height: 32), key: "chat.presentation.image")
            for width in [390.0, 1280] {
                for pose in ChatPose.allCases {
                    var state = UILibraryState(), time = 0.0, height = 1400.0, scroll = 0.0
                    state.navigationSelected = "c\(pose.card)"
                    state.themeLabel = theme.title
                    let usable = UILibrary.contentWidth(width) - UILibrary.inset * 2,
                        columns = UILibrary.columns(width: width)
                    func prepare(available: Bool = true) {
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
                                (state.containerPorts.heights[pose.card] ?? 0)
                                    + UILibrary.contentTop + 64))
                        scroll = UILibrary.withComponentHeights(state: state) {
                            UILibrary.navigationScrollTarget(
                                pose.card, width: width, height: height)
                        }
                        let bodies = UILibrary.withComponentHeights(state: state) {
                            UILibrary.containerPortBodies(width: width, scroll: scroll)
                        }
                        state.containerPorts.prepare(
                            .init(
                                bodies: [pose.card: bodies[pose.card]!],
                                viewport: Rect(0, 164, width, height - 164),
                                overlayViewport: Rect(0, 0, width, height),
                                at: time,
                                available: available))
                    }
                    prepare()
                    if pose == .header || pose == .blocked {
                        guard
                            let message = state.containerPorts.liveChat.chat.messages.first(where: {
                                $0.role == .assistant
                            })
                        else { throw ChatPoseFailure(message: "Missing initial assistant") }
                        let avatar = UIDrawingLayer(
                            id: "chat.presentation.avatar", revision: 1, width: 28, height: 28,
                            in: Rect(0, 0, 28, 28),
                            commands: [
                                .rounded(Rect(0, 0, 28, 28), 7, .accent),
                                .centerText(Rect(0, 0, 28, 28), "S", 12, .onPrimary, false),
                            ])
                        let changed = state.containerPorts.liveChat.setMessageHeader(
                            .init(name: "Sting", avatarWidth: 28, avatarHeight: 28),
                            for: message.id, avatar: avatar, at: 0.1)
                        try checkChat(changed, "Custom header rejected")
                        time = 1
                        prepare()
                        if pose == .blocked {
                            time = 1.1
                            prepare(available: false)
                        }
                    } else if pose == .draftEntry || pose == .draftExit || pose == .sentEntry {
                        let file = UIAIFilePart(
                            id: "photo", name: "Launch moodboard.png", mediaType: "image/png",
                            size: 524288)
                        let added = state.containerPorts.liveChat.addFiles([file], at: 0.1)
                        try checkChat(added, "File rejected")
                        state.containerPorts.liveChat.setAttachmentPreview(
                            id: file.id, key: "chat.presentation.image",
                            generation: state.containerPorts.liveChat.generation, at: 0.1)
                        if pose == .draftEntry {
                            time = 0.18
                            prepare()
                        } else {
                            time = 0.5
                            prepare()
                            if pose == .draftExit {
                                let removed = state.containerPorts.liveChat.activate(
                                    "ai.live-chat.remove.photo", at: 2)
                                try checkChat(removed, "Remove rejected")
                                time = 2.075
                                prepare()
                            } else {
                                _ = state.containerPorts.liveChat.updateField(
                                    id: "ai.live-chat.message", text: "Here are the launch assets",
                                    at: 0.6)
                                let sent = state.containerPorts.liveChat.activate(
                                    "ai.live-chat.send", at: 0.6)
                                try checkChat(sent, "Send rejected")
                                time = 0.68
                                prepare()
                            }
                        }
                    } else if pose == .typing {
                        _ = state.containerPorts.liveChat.updateField(
                            id: "ai.live-chat.message", text: "Hello", at: 0.1)
                        let sent = state.containerPorts.liveChat.activate(
                            "ai.live-chat.send", at: 0.2)
                        try checkChat(sent, "Typing send rejected")
                        let request = state.containerPorts.liveChat.takeEffects().compactMap {
                            effect -> UIAIChatState.Request? in
                            if case .chat(.send(let request)) = effect { return request }
                            return nil
                        }.first
                        guard let request else {
                            throw ChatPoseFailure(message: "Missing typing request")
                        }
                        state.containerPorts.liveChat.providerEvent(
                            .chunk(
                                generation: request.generation, .start(messageID: "typing.preview")),
                            at: 0.3)
                        time = 0.475
                        prepare()
                    } else {
                        _ = state.containerPorts.chat.updateField(
                            id: "ai.chat.message", text: "Show me a chart", at: 0.1)
                        let sent = state.containerPorts.chat.activate("ai.chat.send", at: 0.2)
                        try checkChat(sent, "Scripted typing send rejected")
                        time = 0.4
                        prepare()
                    }
                    if pose != .blocked { prepare() }
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    let list = UILibrary.withComponentHeights(state: state) {
                        UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            compositeOwnerAvailable: pose != .blocked, presentation: presentation)
                    }
                    try validateFiniteDrawing(list)
                    let card = UILibrary.withComponentHeights(state: state) {
                        UILibrary.card(pose.card, width: width, scroll: scroll)
                    }
                    try checkChat(
                        Rect(0, 164, width, height - 164).contains(card, tolerance: 0.01),
                        "Target clipped")
                    if pose == .header {
                        try checkChat(
                            list.commands.contains {
                                if case .text(_, "Sting", _, _, _) = $0 { return true }
                                return false
                            }, "Custom header missing")
                    }
                    if pose == .blocked {
                        try checkChat(
                            !list.hits.contains { $0.value.hasPrefix("ai.live-chat.") },
                            "Blocked owner interactive")
                        try checkChat(
                            list.commands.contains {
                                if case .text(_, "Sting", _, _, _) = $0 { return true }
                                return false
                            }, "Blocked owner lost its prepared header")
                    }
                    if pose == .draftExit {
                        try checkChat(
                            state.containerPorts.liveChat.prompt.files.isEmpty
                                && state.containerPorts.liveChat.prompt.presentationFiles.count
                                    == 1,
                            "Outgoing tile lost")
                        try checkChat(
                            !list.hits.contains { $0.value == "ai.live-chat.remove.photo" },
                            "Outgoing tile interactive")
                    }
                    if pose == .typing || pose == .scriptedTyping {
                        let prefix = pose == .typing ? "ai.live-chat." : "ai.chat."
                        try checkChat(
                            list.hits.filter {
                                $0.value.hasPrefix(prefix)
                                    && $0.accessibility.label == "Assistant is typing"
                            }.count == 1, "Missing or duplicate typing status")
                    }
                    let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                    renderer.commands = list.commands
                    let image = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            output.appendingPathComponent(name) as CFURL,
                            UTType.png.identifier as CFString, 1, nil)
                    else { throw ChatPoseFailure(message: "PNG destination") }
                    CGImageDestinationAddImage(destination, image, nil)
                    try checkChat(CGImageDestinationFinalize(destination), "PNG export")
                    records.append([
                        "file": name, "card": pose.card, "pose": pose.rawValue, "width": width,
                        "height": height, "theme": theme.rawValue, "commands": list.commands.count,
                        "hits": list.hits.count,
                        "markupPreparations": state.containerPorts.liveChat
                            .markdownPreparationCount,
                        "conversationPreparations": state.containerPorts.liveChat
                            .conversationPreparationCount,
                        "typingTime": state.containerPorts.liveChat.typingTime,
                        "activePromptFiles": state.containerPorts.liveChat.prompt.files.count,
                        "presentedPromptFiles": state.containerPorts.liveChat.prompt
                            .presentationFiles.count, "desktopExecution": false,
                    ])
                }
            }
        }
        try checkChat(records.count == 42, "Expected42 presentation frames")
        let proof: [String: Any] = [
            "status": "passed", "count": records.count, "outputs": records,
            "desktopExecution": false, "nativeTextClientExecuted": false,
            "externalProviders": false,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"))
        print("Exported42 chat presentation PNGs without desktop interaction.")
    }
}
