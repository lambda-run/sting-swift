import StingAppKit
// Repeatable chat QA using the production notebook, workspace and Metal renderer.
// Synthetic content only; never opens the user's workspace or calls a provider.
import AppKit
import MetalKit
import AVFoundation
import StingProtocol
import StingRender

struct ChatFixture {
    let name: String
    let root: ResourceNode
    let snapshot: WorkspaceSnapshot
}

@MainActor final class ChatPreviewView: MTKView {
    override var isFlipped: Bool { true }
    var update: (() -> Void)?
    var clicked: ((CGPoint) -> Void)?
    var dragged: ((CGPoint) -> Void)?
    var released: (() -> Void)?
    var scroll = 0.0
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        clicked?(point)
    }
    override func mouseDragged(with event: NSEvent) {
        dragged?(convert(event.locationInWindow, from: nil))
    }
    override func mouseUp(with event: NSEvent) { released?() }
    override func scrollWheel(with event: NSEvent) {
        scroll = max(
            0, scroll - Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1 : 20))
        update?()
    }
}

@MainActor final class ChatPreviewController: NSObject, NSApplicationDelegate {
    let fixtures: [ChatFixture]
    let renderer: MetalBackend
    let view: ChatPreviewView
    var index = 0
    var window: NSWindow?
    var playingID: String?
    var seekHit: HitRegion?
    let contentActions: ChatContentActions
    let accessibilityHits = HitAccessibility()
    lazy var playback = InlineAudioPlayback { [weak self] id in
        self?.playingID = id
        self?.redraw()
    }
    init(fixtures: [ChatFixture], device: MTLDevice, previews: [String: MediaPreview] = [:]) throws
    {
        contentActions = ChatContentActions(previews: previews)
        self.fixtures = fixtures
        renderer = try MetalBackend(device: device)
        view = ChatPreviewView(frame: NSRect(x: 0, y: 0, width: 1100, height: 760), device: device)
        super.init()
        view.colorPixelFormat = .bgra8Unorm
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.delegate = renderer
        renderer.beforeDraw = { [weak self] in self?.prepareFrame() }
        view.update = { [weak self] in self?.redraw() }
        view.clicked = { [weak self] point in
            guard let self, let hit = self.renderer.frame.hit(x: point.x, y: point.y) else {
                return
            }
            self.seekHit = hit.action == .seekAudio ? hit : nil
            self.handle(hit, point: point)
        }
        view.dragged = { [weak self] point in
            guard let self, let hit = self.seekHit else { return }
            self.handle(hit, point: point)
        }
        view.released = { [weak self] in self?.seekHit = nil }
    }
    func handle(_ hit: HitRegion, point: CGPoint? = nil) {
        if contentActions.perform(
            hit, in: view, frame: renderer.frame,
            resolveAudio: { self.fixtures[self.index].snapshot.node($0)?.filePath }, at: point)
        {
            return
        }
        guard hit.action == .audioPlayback,
            let path = fixtures[index].snapshot.node(hit.value)?.filePath
        else { return }
        do { try playback.toggle(resourceID: hit.value, url: URL(fileURLWithPath: path)) } catch {
            window?.title = "Sting Chat QA · Playback error: \(error.localizedDescription)"
        }
    }
    func redraw() {
        view.draw()
    }
    func prepareFrame() {
        let fixture = fixtures[index]
        renderer.frame = ChatPreview.frame(
            fixture, width: view.bounds.width, height: view.bounds.height, scroll: view.scroll,
            playingID: playingID)
        contentActions.update(&renderer.frame, in: view)
        accessibilityHits.update(view: view, hits: renderer.frame.hits) { [weak self] hit in
            self?.handle(hit)
        }
        window?.title = "Sting Chat QA · \(fixture.name) · scroll to inspect"
    }
    @objc func nextCase() {
        index = (index + 1) % fixtures.count
        view.scroll = 0
        redraw()
    }
    @objc func previousCase() {
        index = (index + fixtures.count - 1) % fixtures.count
        view.scroll = 0
        redraw()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main enum ChatPreview {
    static func fixtures(base: String) -> [ChatFixture] {
        let image = base + "/assets/brand/StingAppIcon.png"
        func fixture(
            _ name: String, _ messages: [(MessageRole, String, NodeStatus)],
            attachments: Bool = false
        ) -> ChatFixture {
            let root = ResourceNode(id: "qa-" + name, title: name, content: .conversation)
            var nodes = [root]
            for (i, message) in messages.enumerated() {
                let parent =
                    message.0 == .assistant
                    ? nodes.last(where: {
                        if case .message(.user, _) = $0.content { true } else { false }
                    })?.id ?? root.id : root.id
                var node = ResourceNode(
                    id: "\(root.id)-\(i)", parentID: parent, title: message.0.title,
                    content: .message(role: message.0, body: message.1), status: message.2)
                node.createdAt = Date(timeIntervalSince1970: Double(i + 1))
                if attachments && i == 0 { node.contextIDs = ["qa-image", "qa-video", "qa-audio"] }
                nodes.append(node)
            }
            if attachments {
                nodes += [
                    ResourceNode(
                        id: "qa-image", title: "StingAppIcon.png", content: .artifact(path: image)),
                    ResourceNode(
                        id: "qa-video", title: "motion-demo.mp4",
                        content: .artifact(path: base + "/dist/chat-qa/assets/motion-demo.mp4")),
                    ResourceNode(
                        id: "qa-audio", title: "voice-demo.wav",
                        content: .artifact(path: base + "/dist/chat-qa/assets/voice-demo.wav")),
                ]
            }
            return ChatFixture(name: name, root: root, snapshot: WorkspaceSnapshot(nodes: nodes))
        }
        let pinRoot = ResourceNode(id: "qa-pinned", title: "Pinned output", content: .conversation)
        var live = ResourceNode(
            id: "qa-pinned-top", parentID: pinRoot.id, title: "Live CPU monitor",
            content: .process(command: "top"), status: .running,
            output:
                "Processes: 642 total, 6 running, 636 sleeping\nCPU usage: 12.5% user, 8.2% sys, 79.3% idle\n\nPID    COMMAND        %CPU   MEM\n124    WindowServer   8.2    282M\n391    Sting          3.1    119M"
        )
        live.execution = .init(targetID: nil, directory: "/tmp", sessionID: "qa-shell")
        live.chatPin = ChatPin(.user)
        let pinMessages = (0..<12).map { index in
            ResourceNode(
                id: "qa-pin-message-\(index)", parentID: pinRoot.id, title: "Follow-up",
                content: .message(
                    role: index % 2 == 0 ? .user : .assistant,
                    body: index % 2 == 0
                        ? "Keep the monitor visible while we discuss this."
                        : "The pinned output stays above this conversation. Use Open to give it a dedicated pane, or Unpin to return to the full chat."
                ))
        }
        let pinnedFixture = ChatFixture(
            name: "08 Pinned output", root: pinRoot,
            snapshot: .init(nodes: [pinRoot, live] + pinMessages))
        return [
            pinnedFixture,
            fixture(
                "01 Markdown",
                [
                    (.user, "Show me the release checklist and a small example.", .complete),
                    (
                        .assistant,
                        """
                        # Release checklist
                        A short paragraph with **bold**, *emphasis*, `inline code`, and [a link](https://example.com).

                        ## Before shipping
                        - Review the chat on light and dark backgrounds.
                        - Check text selection, wrapping, and keyboard access.
                          - Nested checklist item
                        1. Build the app
                        2. Run the rendering checks
                        > A quoted note should be visually distinct.

                        | Content | Expected |
                        | --- | --- |
                        | Image | Inline preview |
                        | Video | Playable attachment |
                        """, .complete
                    ),
                ]),
            fixture(
                "02 Code",
                [
                    (
                        .user, "Keep the indentation and blank lines when I copy this code.",
                        .complete
                    ),
                    (
                        .assistant,
                        """
                        ## Python with significant whitespace
                        ```python
                        def welcome(name):
                            if name:
                                return "Hello, " + name

                            return "Hello, world"
                        ```
                        ## A longer fence containing a shorter fence
                        ````markdown
                        ```swift
                            let greeting = "Hello"
                        ```
                        ````
                        The code above should stay indented and the nested fence should stay literal.
                        """, .complete
                    ),
                ]),
            fixture(
                "03 Media",
                [
                    (
                        .user,
                        "I attached a PNG, an MP4, and a WAV. Show all three below this message.",
                        .complete
                    ),
                    (
                        .assistant,
                        """
                        ## Image in Markdown
                        ![Sting app icon](\(image))

                        ## Video in HTML
                        <video src="\(base)/dist/chat-qa/assets/motion-demo.mp4" controls></video>

                        ## Audio in HTML
                        <audio src="\(base)/dist/chat-qa/assets/voice-demo.wav" controls></audio>

                        Each media type should have a visible preview or a clear fallback.
                        """, .complete
                    ),
                ], attachments: true),
            fixture(
                "04 Narrow and Unicode",
                [
                    (.user, "Check wrapping, Unicode, and long lines in a narrow pane.", .complete),
                    (
                        .assistant,
                        """
                        # Readable at every width
                        WWWWWWWW WWWWWWWW WWWWWWWW WWWWWWWW WWWWWWWW WWWWWWWW
                        iiiiiiii iiiiiiii iiiiiiii iiiiiiii iiiiiiii iiiiiiii iiiiiiii iiiiiiii iiiiiiii
                        Café · naïve · é · 🐝 · 👩🏽‍💻 · 中文测试 · العربية

                        https://example.com/a/very/long/path/without/spaces/that/needs/to/stay/inside/the/chat/pane?message=rendering

                        ```swift
                            let wide = "This intentionally long source line should wrap without losing any indentation or characters."
                        ```
                        """, .complete
                    ),
                ]),
            fixture(
                "05 Response states",
                [
                    (.user, "Show the fallback states in the transcript.", .complete),
                    (.assistant, "", .running),
                    (.assistant, "The provider could not complete this response.", .failed),
                    (.assistant, "", .cancelled), (.assistant, "", .complete),
                ]),
            fixture(
                "07 Conversation",
                [
                    (.user, "Can you review this?", .complete),
                    (
                        .assistant,
                        "The changes are ready. Video previews now show the first frame, and audio has a waveform you can scrub.",
                        .complete
                    ), (.user, "Looks good—keep it simple.", .complete),
                    (
                        .assistant,
                        "Done. Your messages stay on the right, separate from the replies.",
                        .complete
                    ),
                ]),
            fixture(
                "06 Long transcript",
                (0..<30).flatMap { index in
                    [
                        (.user, "Question \(index + 1): what changed?", .complete),
                        (
                            .assistant,
                            "## Update \(index + 1)\nA compact response with Unicode 🐝 and a second line.\n\n- Verify scrolling\n- Select text across messages",
                            .complete
                        ),
                    ]
                }),
        ]
    }

    static func frame(
        _ fixture: ChatFixture, width: Double, height: Double, scroll: Double = 0,
        playingID: String? = nil
    ) -> DisplayList {
        var state = CanvasState()
        state.sidebar = false
        state.panes = .leaf(Pane(id: "qa", resourceID: fixture.root.id))
        state.selectedID = fixture.root.id
        state.activePane = "qa"
        state.paneScroll["qa"] = scroll
        state.playingAudioID = playingID
        return WorkspaceLayout().draw(
            snapshot: fixture.snapshot, state: state, width: width, height: height, frames: [:])
    }

    @MainActor static func main() async throws {
        let base =
            ProcessInfo.processInfo.environment["STING_QA_ROOT"] ?? Bundle.main.object(
                forInfoDictionaryKey: "QAProjectRoot") as? String
            ?? FileManager.default.currentDirectoryPath
        let cases = fixtures(base: base)
        try makeMedia(base: base)
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        var previews: [String: MediaPreview] = [:]
        for (file, kind) in [
            ("motion-demo.mp4", MediaPreviewKind.video), ("voice-demo.wav", .audio),
        ] {
            let source = base + "/dist/chat-qa/assets/" + file
            if let result = await Task.detached(
                priority: .utility,
                operation: { await MediaPreviewLoader.load(source: source, kind: kind) }
            ).value {
                previews[source] = result
            }
        }
        if Bundle.main.bundleURL.pathExtension == "app"
            || CommandLine.arguments.contains("--window")
        {
            try showWindow(cases: cases, device: device, previews: previews)
            return
        }
        let output = URL(
            fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "dist/chat-qa/before",
            isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for theme in [ColorTheme.light, .sting] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            for fixture in cases {
                let size = CGSize(width: fixture.name.contains("Narrow") ? 390 : 850, height: 820)
                renderer.frame = frame(fixture, width: size.width, height: size.height)
                MediaPreviewPainter.apply(to: &renderer.frame, previews: previews)
                let image = try renderer.image(size: size, scale: 2)
                let url = output.appendingPathComponent(
                    "\(fixture.name.prefix(2))-\(theme.rawValue).png")
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                    .write(to: url)
                // Exact rendered text allows copy regressions to be inspected without OCR.
                try renderer.frame.textDocuments.map(\.text).joined(separator: "\n").write(
                    to: url.deletingPathExtension().appendingPathExtension("txt"), atomically: true,
                    encoding: .utf8)
                print(url.path)
                if fixture.name.hasPrefix("07") {
                    let wide = CGSize(width: 1800, height: 820)
                    renderer.frame = frame(fixture, width: wide.width, height: wide.height)
                    let image = try renderer.image(size: wide, scale: 1)
                    try NSBitmapImageRep(cgImage: image).representation(
                        using: .png, properties: [:])!.write(
                            to: output.appendingPathComponent("07-\(theme.rawValue)-wide.png"))
                }
                if fixture.name.hasPrefix("03") || fixture.name.hasPrefix("08") {
                    renderer.frame = frame(
                        fixture, width: size.width, height: size.height, scroll: 10000)
                    MediaPreviewPainter.apply(to: &renderer.frame, previews: previews)
                    let bottom = try renderer.image(size: size, scale: 2)
                    try NSBitmapImageRep(cgImage: bottom).representation(
                        using: .png, properties: [:])!.write(
                            to: output.appendingPathComponent(
                                "\(fixture.name.prefix(2))-\(theme.rawValue)-bottom.png"))
                }
            }
        }
    }

    @MainActor static func showWindow(
        cases: [ChatFixture], device: MTLDevice, previews: [String: MediaPreview]
    ) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let controller = try ChatPreviewController(
            fixtures: cases, device: device, previews: previews)
        app.delegate = controller
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 1100, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
            defer: false)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1100, height: 800))
        container.addSubview(controller.view)
        controller.view.autoresizingMask = [.width, .height]
        for (title, x, action) in [
            ("Previous case", 12.0, #selector(ChatPreviewController.previousCase)),
            ("Next case", 150.0, #selector(ChatPreviewController.nextCase)),
        ] {
            let button = NSButton(title: title, target: controller, action: action)
            button.frame = NSRect(x: x, y: 764, width: 130, height: 30)
            container.addSubview(button)
            button.autoresizingMask = [.minYMargin]
        }
        window.contentView = container
        controller.window = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        controller.redraw()
        withExtendedLifetime(controller) { app.run() }
    }

    /// Tiny deterministic fixtures; no downloads, external codecs or user media.
    static func makeMedia(base: String) throws {
        let directory = URL(fileURLWithPath: base + "/dist/chat-qa/assets", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let audio = directory.appendingPathComponent("voice-demo.wav")
        if !FileManager.default.fileExists(atPath: audio.path) {
            var data = Data()
            func ascii(_ text: String) { data.append(contentsOf: text.utf8) }
            func word<T: FixedWidthInteger>(_ value: T) {
                var v = value.littleEndian
                withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
            }
            let samples = 48_000 * 8
            ascii("RIFF")
            word(UInt32(36 + samples * 2))
            ascii("WAVEfmt ")
            word(UInt32(16))
            word(UInt16(1))
            word(UInt16(1))
            word(UInt32(48_000))
            word(UInt32(96_000))
            word(UInt16(2))
            word(UInt16(16))
            ascii("data")
            word(UInt32(samples * 2))
            for i in 0..<samples {
                let t = Double(i) / 48_000
                let envelope = 0.05 + 0.95 * pow(abs(sin(t * 2.7)) * abs(sin(t * 0.8 + 0.2)), 1.2)
                word(Int16(sin(t * 2 * Double.pi * 220) * envelope * 1800))
            }
            try data.write(to: audio)
        }
        let video = directory.appendingPathComponent("motion-demo.mp4")
        guard !FileManager.default.fileExists(atPath: video.path) else { return }
        let writer = try AVAssetWriter(outputURL: video, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
            ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360,
            ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<48 {
            while !input.isReadyForMoreMediaData {
                if writer.status == .failed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                Thread.sleep(forTimeInterval: 0.002)
            }
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                let buffer
            else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: 640, height: 360,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
            context.setFillColor(CGColor(red: 0.05, green: 0.12, blue: 0.2, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
            context.setFillColor(CGColor(red: 0.25, green: 0.85, blue: 0.75, alpha: 1))
            context.fillEllipse(in: CGRect(x: 40 + Double(i) * 10, y: 130, width: 100, height: 100))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard
                adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(i), timescale: 24))
            else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
