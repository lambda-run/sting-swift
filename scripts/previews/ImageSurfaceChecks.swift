import StingAppKit
import AppKit
import MetalKit
import ImageIO
import UniformTypeIdentifiers
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

private actor SuspendedImageReads {
    private var number = 0
    private var gates: [Int: CheckedContinuation<ImagePreviewLoad, Never>] = [:]
    func read() async -> ImagePreviewLoad {
        number += 1
        let id = number
        return await withCheckedContinuation { gates[id] = $0 }
    }
    func count() -> Int { number }
    func release(_ id: Int, _ value: ImagePreviewLoad) {
        gates.removeValue(forKey: id)?.resume(returning: value)
    }
}
@MainActor private final class ImageFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor enum ImageSurfaceChecks {
    private static func wait(_ condition: () -> Bool) async throws {
        try await NativeCheckSupport.wait(
            condition, failure: WorkspaceError.invalid("Image fixture did not reach the expected state"))
    }
    private static func makeImage(_ path: URL, width: Int, height: Int, orientation: Int? = nil)
        throws
    {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.13, green: 0.32, blue: 0.53, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.32, green: 0.74, blue: 0.66, alpha: 1))
        context.fill(
            CGRect(x: width / 5, y: height / 5, width: width * 3 / 5, height: height * 3 / 5))
        let image = context.makeImage()!
        let destination = CGImageDestinationCreateWithURL(
            path as CFURL, (orientation == nil ? UTType.png : UTType.jpeg).identifier as CFString,
            1, nil)!
        CGImageDestinationAddImage(
            destination, image,
            orientation.map { [kCGImagePropertyOrientation: $0] as CFDictionary })
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-images-" + UUID().uuidString)
        let domain = "run.lambda.sting.images." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let good = directory.appendingPathComponent("landscape.png"),
            bad = directory.appendingPathComponent("damaged.png"),
            missing = directory.appendingPathComponent("missing.png")
        try makeImage(good, width: 640, height: 360)
        try Data("damaged image".utf8).write(to: bad)
        let rotated = directory.appendingPathComponent("portrait.jpg"),
            large = directory.appendingPathComponent("wide.png")
        try makeImage(rotated, width: 320, height: 180, orientation: 6)
        try makeImage(large, width: 4096, height: 256)
        guard case .ready(let rotatedImage) = ImagePreviewLoader.load(rotated.path),
            case .ready(let largeImage) = ImagePreviewLoader.load(large.path)
        else { throw WorkspaceError.invalid("Decoder fixture failed") }
        precondition(
            rotatedImage.width == 180 && rotatedImage.height == 320
                && rotatedImage.pixels.height > rotatedImage.pixels.width,
            "EXIF orientation must apply to both pixels and metadata")
        precondition(
            largeImage.pixels.width == 2048 && largeImage.pixels.height == 128,
            "Large sources must decode to bounded pixels")
        let svgSource =
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"240\" height=\"120\"><rect width=\"240\" height=\"120\" fill=\"#46b8a9\"/><circle cx=\"120\" cy=\"60\" r=\"36\" fill=\"white\"/></svg>"
        let svg = directory.appendingPathComponent("drawing.svg")
        try Data(svgSource.utf8).write(to: svg)
        guard let inlineSVG = SVGPreviewSource.encode(svgSource),
            case .ready(let inlineImage) = ImagePreviewLoader.load(inlineSVG),
            case .ready(let fileImage) = ImagePreviewLoader.load(svg.path)
        else { throw WorkspaceError.invalid("SVG previews must render inline and file sources") }
        precondition(
            inlineImage.width == 240 && inlineImage.height == 120
                && inlineImage.pixels.bytes == fileImage.pixels.bytes)
        precondition(
            ResourceViewKind.preferred(
                for: ResourceNode(id: "svg", title: "Drawing", content: .artifact(path: svg.path)))
                == .image)
        var svgFrame = DisplayList(width: 600, height: 600)
        MarkdownRenderer().draw(
            markdown: "```svg\n" + svgSource + "\n```", in: Rect(0, 0, 600, 600), scroll: 0,
            into: &svgFrame)
        precondition(
            svgFrame.commands.contains {
                if case .imagePreview(_, let source, _) = $0 {
                    return SVGPreviewSource.decode(source) != nil
                }
                return false
            })
        let presentation = svgFrame.hits.first { $0.action == .svgPresentation }!
        let presentationID = String(presentation.value.split(separator: "|", maxSplits: 1)[1])
        defer {
            SVGPresentation.shared.select(
                SVGPresentation.Mode.preview.rawValue + "|" + presentationID)
        }
        SVGPresentation.shared.select(SVGPresentation.Mode.stacked.rawValue + "|" + presentationID)
        svgFrame = DisplayList(width: 600, height: 600)
        MarkdownRenderer().draw(
            markdown: "```svg\n" + svgSource + "\n```", in: Rect(0, 0, 600, 600), scroll: 0,
            into: &svgFrame)
        precondition(
            svgFrame.hits.contains { $0.action == .copyText && $0.value.contains(svgSource) },
            "SVG source must stay available alongside its rendered preview")
        let svgRenderer = try MetalBackend(device: device)
        let svgHost = MTKView(frame: NSRect(x: 0, y: 0, width: 600, height: 600), device: device)
        svgHost.delegate = svgRenderer
        let renderedSVG = svgFrame.commands.compactMap { command -> String? in
            if case .imagePreview(_, let source, _) = command { return source }
            return nil
        }.first!
        let svgPreview = ImagePreviewController(preloaded: [renderedSVG: inlineImage])
        svgPreview.update(
            &svgFrame, in: svgHost, at: 0, reduceMotion: true, prepare: svgRenderer.prepareImage)
        try PreviewSurfaces.export(
            svgFrame, from: svgHost, name: "svg-preview-and-source", theme: .sting, device: device,
            output: output)
        let nodes = [
            ResourceNode(id: "root", title: "Image workspace", content: .workspace),
            ResourceNode(
                id: "good", parentID: "root", title: "Landscape",
                content: .artifact(path: good.path)),
            ResourceNode(
                id: "bad", parentID: "root", title: "Damaged image",
                content: .artifact(path: bad.path)),
            ResourceNode(
                id: "note", parentID: "root", title: "Inline attachment",
                content: .note(body: "# Attachments\n\n![Missing attachment](\(missing.path))")),
        ]
        let file = directory.appendingPathComponent("workspace.json")
        try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: nodes)).write(to: file)
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let engine = try WorkspaceEngine(
            file: file, projectsHome: directory,
            browsing: .init(includedDirectories: [], projectSearchDirectories: []))
        let store = WorkspaceStore(
            engine: engine, workingDirectory: directory.path, settings: settings,
            dataDirectory: directory,
            chatGPT: ChatGPTAccount(restoreCredentials: false), notificationDefaults: defaults)
        try await wait { store.receivedFirstSnapshot }
        store.selectedID = "bad"
        store.showSidebar = false
        store.showInspector = false
        var main = Pane(id: "main")
        main.open("bad")
        var right = Pane(id: "right")
        right.open("good")
        var note = Pane(id: "note-pane")
        note.open("note")
        let panes = PaneTree.split(
            .horizontal, 0.5, .leaf(main), .split(.vertical, 0.5, .leaf(right), .leaf(note)))
        let view = try MetalWorkspaceView(store: store, initialPanes: panes)
        let window = ImageFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 800), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 1100, height: 800)
        defer { window.close() }
        func frame() -> DisplayList {
            view.draw()
            return view.displayList
        }
        func image(_ source: String) -> HitRegion? {
            frame().hits.first { $0.action == .openMedia && $0.value == source }
        }
        func retry(_ source: String) -> HitRegion? {
            frame().hits.first { $0.action == .imageRetry && $0.value == source }
        }
        func export(_ name: String, theme: ColorTheme = .light) throws {
            try PreviewSurfaces.export(
                frame(), from: view, name: name, theme: theme, device: device, output: output)
        }
        func press(_ hit: HitRegion) async throws {
            _ = frame()
            let elements = (view.accessibilityChildren() ?? []).compactMap {
                $0 as? NSAccessibilityElement
            }
            precondition(
                elements.first { $0.accessibilityLabel() == hit.accessibility.label }!
                    .accessibilityPerformPress())
            try await Task.sleep(for: .milliseconds(20))
            _ = frame()
        }
        var alphas: [Double] = []
        for _ in 0..<65 {
            alphas += frame().commands.compactMap {
                if case .preparedImage(_, _, let opacity) = $0 { return opacity }
                return nil
            }
            try await Task.sleep(for: .milliseconds(12))
        }
        try await wait {
            image(good.path) != nil && retry(bad.path) != nil && retry(missing.path) != nil
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            precondition(
                alphas.contains { $0 > 0.01 && $0 < 0.99 },
                "A decoded image must have intermediate reveal frames")
        }
        precondition(alphas.last == 1)
        try export("image-states-light")
        try export("image-states-sting", theme: .sting)
        try makeImage(bad, width: 360, height: 240)
        try await press(retry(bad.path)!)
        try await wait { image(bad.path)?.accessibility.label?.contains("360 by 240") == true }
        for _ in 0..<45 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(12))
        }
        let beforeReload = frame(), oldRect = image(bad.path)!.rect
        let oldKey = beforeReload.commands.compactMap { command -> String? in
            if case .preparedImage(let rect, let key, _) = command, rect.contains(oldRect),
                oldRect.contains(rect)
            {
                return key
            }
            return nil
        }.first!
        try makeImage(bad, width: 240, height: 420)
        let pane = frame().hits.first { $0.action == .focusPane && $0.value == "main" }!
        try await press(pane)
        func key(_ code: UInt16, _ chars: String) {
            view.keyDown(
                with: NativeCheckSupport.key(code, windowNumber: window.windowNumber, characters: chars,
                ignoringModifiers: chars))
            _ = frame()
        }
        key(48, "\t")
        let reloadBox = retry(bad.path)!.rect
        precondition(
            frame().commands.contains {
                if case .roundedStroke(let rect, _, 2, let ink) = $0 {
                    return rect == reloadBox.inset(-3) && ink.role == .accent
                }
                return false
            }, "Image reload must have visible keyboard focus")
        key(36, "\r")
        try await wait { image(bad.path)?.accessibility.label?.contains("240 by 420") == true }
        precondition(
            !frame().commands.contains {
                if case .preparedImage(_, let key, _) = $0 { return key == oldKey }
                return false
            }, "Reload must replace the texture for a changed file at the same path")
        try makeImage(missing, width: 320, height: 200)
        try await press(retry(missing.path)!)
        try await wait { image(missing.path) != nil }
        for _ in 0..<45 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(12))
        }
        try export("image-recovered-light")
        window.setContentSize(NSSize(width: 460, height: 400))
        view.frame.size = NSSize(width: 460, height: 400)
        for _ in 0..<30 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        for hit in frame().hits where hit.action == .imageRetry || hit.action == .openMedia {
            precondition(hit.rect.width >= 18 && hit.rect.height >= 18)
        }
        try export("image-narrow-light")
        let detached = try ResourceWindowController(store: store, id: "good")
        defer { detached.close() }
        func detachedFrame() -> DisplayList { PreviewSurfaces.frame(detached) }
        try await wait {
            detachedFrame().commands.contains {
                if case .preparedImage = $0 { return true }
                return false
            }
        }
        for _ in 0..<45 {
            _ = detachedFrame()
            try await Task.sleep(for: .milliseconds(12))
        }
        try PreviewSurfaces.export(
            detached, name: "image-detached-light", theme: .light, device: device, output: output)
        detached.close()
        detached.showWindow(nil)
        try await wait { detachedFrame().hits.contains { $0.action == .openMedia } }
        try await ownershipChecks(good: good, device: device, output: output)
        try motionExport(good: good, device: device, output: output)
        await settings.flush()
        await engine.shutdown()
        print(
            "Image native checks passed: bounded/oriented decoding, real loading/failure/reveal, same-path repair/reload, inline missing recovery, keyboard/accessibility, narrow clipping, detached reopen and late-read ownership"
        )
    }
    private static func ownershipChecks(good: URL, device: MTLDevice, output: URL) async throws {
        guard case .ready(let decoded) = ImagePreviewLoader.load(good.path) else {
            fatalError("Fixture image unavailable")
        }
        let reads = SuspendedImageReads(), parent = NSView()
        let controller = ImagePreviewController(load: { _, _ in await reads.read() })
        let renderer = try MetalBackend(device: device)
        func frame(_ visible: Bool = true) -> DisplayList {
            var list = DisplayList(width: 400, height: 300)
            list.commands = [
                .clip(Rect(0, 0, 400, visible ? 300 : 10)),
                .imagePreview(Rect(20, 30, 360, 240), good.path, true), .unclip,
            ]
            controller.update(&list, in: parent, at: 0, prepare: renderer.prepareImage)
            return list
        }
        _ = frame(false)
        try await Task.sleep(for: .milliseconds(20))
        let offscreen = await reads.count()
        precondition(offscreen == 0, "Clipped images must not start decoder work")
        let loadingFrame = frame()
        try await Task.sleep(for: .milliseconds(20))
        let retry = HitRegion(Rect(0, 0, 1, 1), .imageRetry, good.path)
        precondition(controller.perform(retry, in: loadingFrame))
        try await Task.sleep(for: .milliseconds(20))
        let attempts = await reads.count()
        precondition(attempts == 2)
        await reads.release(1, .failure("Stale failure"))
        try await Task.sleep(for: .milliseconds(20))
        precondition(frame().hits.contains { $0.value.hasPrefix("Loading image…") })
        await reads.release(2, .ready(decoded))
        try await wait {
            frame().commands.contains {
                if case .preparedImage = $0 { return true }
                return false
            }
        }
        let readyFrame = frame()
        precondition(!readyFrame.hits.contains { $0.value.contains("Stale failure") })
        _ = controller.perform(retry, in: readyFrame)
        try await Task.sleep(for: .milliseconds(20))
        controller.close()
        await reads.release(3, .ready(decoded))
        try await Task.sleep(for: .milliseconds(20))
        precondition(
            !frame().commands.contains {
                if case .preparedImage = $0 { return true }
                return false
            }, "Closing must reject a late read")
        controller.reopen()
        _ = frame()
        try await Task.sleep(for: .milliseconds(20))
        await reads.release(4, .failure("Current failure"))
        try await wait { frame().hits.contains { $0.value.contains("Current failure") } }
        let count = await reads.count()
        for _ in 0..<20 { _ = frame() }
        let after = await reads.count()
        precondition(after == count, "Failed images must wait for an explicit retry")
    }
    private static func motionExport(good: URL, device: MTLDevice, output: URL) throws {
        guard case .ready(let decoded) = ImagePreviewLoader.load(good.path) else { fatalError() }
        let path = output.appendingPathComponent("native-image-states.gif")
        let gif = CGImageDestinationCreateWithURL(
            path as CFURL, UTType.gif.identifier as CFString, 96, nil)!
        CGImageDestinationSetProperties(
            gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        var appearance = Appearance()
        appearance.selectTheme(.light)
        let renderer = try MetalBackend(device: device, appearance: appearance)
        renderer.prepareImage(decoded.pixels, key: "fixture-image")
        var motion = ControlMotion(), intermediate = 0
        for index in 0..<96 {
            let time = Double(index) / 24
            var list = DisplayList(width: 640, height: 360)
            list.fill(Rect(0, 0, 640, 360), .panel)
            list.text("Native image preview", 24, 18, 592, size: 16)
            let state: UIImagePreview.State =
                index < 12
                ? .loading
                : (index < 28
                    ? .failure("The file could not be decoded. Try again.")
                    : .ready(key: "fixture-image", width: decoded.width, height: decoded.height))
            motion.beginFrame(at: time)
            let alpha = index < 28 ? 1 : motion.value(1, for: "image", style: .gentle, initial: 0)
            if alpha > 0 && alpha < 0.99 { intermediate += 1 }
            UIImagePreview.draw(
                state, source: good.path, in: Rect(24, 60, 592, 280), opacity: alpha, at: time,
                into: &list)
            motion.endFrame()
            renderer.frame = list
            CGImageDestinationAddImage(
                gif, try renderer.image(size: CGSize(width: 640, height: 360), scale: 1),
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 24]]
                    as CFDictionary)
        }
        precondition(intermediate > 3 && !motion.isAnimating)
        precondition(CGImageDestinationFinalize(gif))
        print(path.path)
    }
}
