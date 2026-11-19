import StingAppKit
// Compiled with the actual Metal backend by preview-workspace.sh; no generated design mockup.
import Foundation
import AppKit
import MetalKit
import StingProtocol
import StingRender

@main enum WorkspacePreview {
    @MainActor static func main() throws {
        if CommandLine.arguments.count == 1
            || CommandLine.arguments.dropFirst().first == "--glass-window"
        {
            try showGlassWindow()
            return
        }
        guard CommandLine.arguments.count == 3, let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Usage: preview-workspace snapshot.json output-directory")
        }
        let snapshot = try WireCodec.decoder().decode(
            WorkspaceSnapshot.self,
            from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let directory = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let size = CGSize(width: 1200, height: 720)
        var state = CanvasState()
        state.selectedID = snapshot.localMachine?.id
        state.avatarNormalPath =
            FileManager.default.currentDirectoryPath + "/assets/brand/sting-mark-white.png"
        state.inscriptionPath =
            FileManager.default.currentDirectoryPath + "/assets/brand/sting-inscription-line.png"
        state.panes = .split(
            .horizontal, 0.77, .leaf(Pane(id: "tree", content: .tree)),
            .leaf(Pane(id: "inspector", content: .inspector)))
        state.activePane = "tree"
        for theme in [ColorTheme.sting, .light, .paper] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            renderer.frame = WorkspaceLayout().draw(
                snapshot: snapshot, state: state, width: size.width, height: size.height,
                frames: [:])
            let image = try renderer.image(size: size, scale: 1)
            let bitmap = NSBitmapImageRep(cgImage: image)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                fatalError("PNG encoding failed")
            }
            let path = directory.appendingPathComponent("sting-\(theme.rawValue).png")
            try png.write(to: path)
            print(path.path)
        }
        var attentionAppearance = Appearance()
        attentionAppearance.selectTheme(.paper)
        state.avatarState = .attention
        state.unreadCount = 3
        state.attentionInk = attentionAppearance.theme.attentionInk
        let attentionRenderer = try MetalBackend(device: device, appearance: attentionAppearance)
        attentionRenderer.frame = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: size.width, height: size.height, frames: [:])
        let attentionImage = try attentionRenderer.image(size: size, scale: 1)
        let attentionPath = directory.appendingPathComponent("sting-attention.png")
        try NSBitmapImageRep(cgImage: attentionImage).representation(using: .png, properties: [:])!
            .write(to: attentionPath)
        print(attentionPath.path)
        state.avatarState = .normal
        state.unreadCount = 0
        state.inscriptionHovered = true
        let hoverRenderer = try MetalBackend(device: device, appearance: attentionAppearance)
        hoverRenderer.frame = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: size.width, height: size.height, frames: [:])
        let hoverImage = try hoverRenderer.image(size: size, scale: 1)
        let hoverPath = directory.appendingPathComponent("sting-inscription-hover.png")
        try NSBitmapImageRep(cgImage: hoverImage).representation(using: .png, properties: [:])!
            .write(to: hoverPath)
        print(hoverPath.path)
        state.inscriptionHovered = false
        var transparent = Appearance()
        transparent.selectTheme(.light)
        transparent.glass = true
        state.glass = true
        let glassRenderer = try MetalBackend(device: device, appearance: transparent)
        glassRenderer.frame = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: size.width, height: size.height, frames: [:])
        let glassImage = try glassRenderer.image(size: size, scale: 1)
        let glassBitmap = NSBitmapImageRep(cgImage: glassImage)
        let alpha = glassBitmap.colorAt(x: 600, y: 600)!.alphaComponent
        precondition(
            abs(alpha - transparent.surfaceOpacity) < 0.01,
            "Combined glass tint must match the opacity setting")
        let glassOutput = directory.appendingPathComponent("sting-glass.png")
        try glassBitmap.representation(using: .png, properties: [:])!.write(to: glassOutput)
        print("Verified transparent background alpha: \(alpha)")
        print(glassOutput.path)
        var appearance = Appearance()
        appearance.selectTheme(.paper)
        let voice = VoiceOverlayLayout().draw(
            .inputProblem("No microphone audio received", "Check the input device and try again."))
        let renderer = try MetalBackend(device: device, appearance: appearance)
        renderer.frame = voice
        renderer.frame.commands.insert(
            .clipRounded(Rect(0, 0, voice.width, voice.height), 16), at: 0)
        renderer.frame.commands.append(.unclip)
        let image = try renderer.image(size: CGSize(width: voice.width, height: voice.height))
        let output = directory.appendingPathComponent("sting-input-warning.png")
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(
            to: output)
        print(output.path)
    }

    /// An isolated native-window fixture: no preferences, credentials or workspace
    /// storage. The real GlassHost and Metal backend composite over another window.
    @MainActor private static func showGlassWindow() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        guard let screen = NSScreen.main, let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Display unavailable")
        }
        let frame = NSRect(
            x: screen.visibleFrame.midX - 550, y: screen.visibleFrame.midY - 360, width: 1100,
            height: 720)
        let backdrop = NSWindow(
            contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        backdrop.title = "Sting Glass Backdrop"
        backdrop.contentView = GlassBackdrop(frame: NSRect(origin: .zero, size: frame.size))
        backdrop.isReleasedWhenClosed = false
        backdrop.level = .floating
        let size = CGSize(width: 940, height: 570)
        let window = NSWindow(
            contentRect: NSRect(
                x: frame.minX + 80, y: frame.minY + 75, width: size.width, height: size.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.title = "Sting Glass Preview"
        window.isReleasedWhenClosed = false
        window.level = .floating
        var appearance = Appearance()
        appearance.glass = true
        appearance.selectTheme(.light)
        if CommandLine.arguments.contains("--dark") { appearance.selectTheme(.sting) }
        if CommandLine.arguments.contains("--capture-layers") {
            appearance.setGlassOpacity(0.5)
            appearance.setGlassBlurAmount(0.25)
        }
        let view = MTKView(frame: NSRect(origin: .zero, size: size), device: device)
        view.colorPixelFormat = .bgra8Unorm
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.layer?.isOpaque = false
        let renderer = try MetalBackend(device: device, appearance: appearance)
        var state = CanvasState()
        state.glass = true
        state.avatarNormalPath =
            FileManager.default.currentDirectoryPath + "/assets/brand/sting-mark-white.png"
        state.panes = .split(
            .horizontal, 0.76, .leaf(Pane(id: "tree", content: .tree)),
            .leaf(Pane(id: "inspector", content: .inspector)))
        let root = ResourceNode(id: "workspace", title: "My workspace", content: .workspace)
        var machine = ResourceNode(
            id: "machine", parentID: root.id, title: "This Mac", content: .machine(host: .local))
        machine.metrics.memoryBytes = 8_500_000_000
        machine.metrics.cpuPercent = 12
        let project = ResourceNode(
            id: "project", parentID: machine.id, title: "Sting",
            content: .project(path: "/tmp/sting"))
        let file = ResourceNode(
            id: "file", parentID: project.id, title: "Architecture.md",
            content: .note(body: "A native workspace with clear boundaries."))
        let chat = ResourceNode(
            id: "chat", parentID: machine.id, title: "Design review", content: .conversation)
        let snapshot = WorkspaceSnapshot(nodes: [root, machine, project, file, chat])
        state.selectedID = project.id
        renderer.frame = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: size.width, height: size.height, frames: [:])
        view.delegate = renderer
        window.contentView = GlassHost(view, appearance: appearance)
        backdrop.orderFrontRegardless()
        window.orderFrontRegardless()
        app.activate(ignoringOtherApps: true)
        BackdropBlur.shared.includingWindow = CGWindowID(backdrop.windowNumber)
        view.draw()
        if CommandLine.arguments.contains("--capture-layers") {
            Task { @MainActor in
                @MainActor func capture(_ suffix: String) -> NSBitmapImageRep? {
                    let rect =
                        "\(Int(window.frame.minX)),\(Int(screen.frame.maxY-window.frame.maxY)),\(Int(window.frame.width)),\(Int(window.frame.height))"
                    let path = "/tmp/sting-layers-\(suffix).png"
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    process.arguments = ["-x", "-R", rect, path]
                    try? process.run()
                    process.waitUntilExit()
                    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                        return nil
                    }
                    return NSBitmapImageRep(data: data)
                }
                try? await Task.sleep(for: .seconds(3))
                let before = capture("before")
                let popupSize = CGSize(width: 420, height: 240)
                let popup = NSWindow(
                    contentRect: NSRect(
                        x: window.frame.minX + 320, y: window.frame.minY + 120,
                        width: popupSize.width, height: popupSize.height), styleMask: [.borderless],
                    backing: .buffered, defer: false)
                popup.isReleasedWhenClosed = false
                popup.level = .floating
                let popupView = MTKView(
                    frame: NSRect(origin: .zero, size: popupSize), device: device)
                popupView.colorPixelFormat = .bgra8Unorm
                popupView.isPaused = true
                popupView.enableSetNeedsDisplay = true
                let popupRenderer = try! MetalBackend(device: device, appearance: appearance)
                var popupList = DisplayList(width: popupSize.width, height: popupSize.height)
                WorkspaceSurface.window(
                    Rect(0, 0, popupSize.width, popupSize.height), into: &popupList)
                popupList.text("Glass layer · 50%", 24, 22, 360, size: 17)
                popupList.text(
                    "The workspace remains underneath this popup.", 24, 52, 370, size: 12,
                    ink: .muted)
                popupRenderer.frame = popupList
                popupView.delegate = popupRenderer
                popup.contentView = GlassHost(popupView, appearance: appearance, layered: true)
                window.addChildWindow(popup, ordered: .above)
                popup.orderFrontRegardless()
                popupView.draw()
                try? await Task.sleep(for: .seconds(4))
                let after = capture("after")
                // Flat pane interior, safely away from text, edges and shadows.
                if let before, let after {
                    let scale = Double(before.pixelsWide) / size.width
                    let x = Int(530 * scale), y = Int((size.height - 180) * scale)
                    let a = before.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                    let b = after.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                    let base = appearance.resolve(.background, reduceTransparency: false)
                    let panel = appearance.resolve(.panel, reduceTransparency: false)
                    let input = [a.redComponent, a.greenComponent, a.blueComponent]
                    let actual = [b.redComponent, b.greenComponent, b.blueComponent]
                    let under = [base.r, base.g, base.b], over = [panel.r, panel.g, panel.b]
                    let expected = (0..<3).map {
                        over[$0] * panel.a + (under[$0] * base.a + input[$0] * (1 - base.a))
                            * (1 - panel.a)
                    }
                    let error = (0..<3).map { abs(expected[$0] - actual[$0]) }.max()!
                    print(
                        "Layered popup RGB error: \(error); active capture layers: \(BackdropBlur.shared.capturedDisplayCount)"
                    )
                    precondition(
                        error < 0.07,
                        "Popup should tint the underlying workspace, not replace it with the desktop"
                    )
                }
                withExtendedLifetime(popupRenderer) { popup.orderOut(nil) }
                var finalState = state
                finalState.panes = .split(
                    .horizontal, 0.76,
                    .split(
                        .vertical, 0.65, .leaf(Pane(id: "tree", content: .tree)),
                        .leaf(Pane(id: "details", resourceID: project.id))),
                    .leaf(Pane(id: "inspector", content: .inspector)))
                let layout = WorkspaceLayout()
                var finalList = layout.draw(
                    snapshot: snapshot, state: finalState, width: size.width, height: size.height,
                    frames: [:])
                let workspace = layout.workspaceRect(width: size.width, height: size.height)
                let dividers = finalState.panes.dividers(in: workspace)
                if let junction = PaneJunction.all(in: workspace, sidebar: true, dividers: dividers)
                    .first(where: { !$0.sidebar })
                {
                    PaneHandles.draw(
                        .junction(junction), x: junction.x, y: junction.y, workspace: workspace,
                        dividers: dividers, headers: finalList.hits, into: &finalList)
                }
                if let header = finalList.hits.first(where: {
                    $0.action == .paneDrag && $0.value == "details"
                }) {
                    let hits = finalList.hits
                    PaneHandles.draw(
                        .header(header.value), x: header.rect.x, y: header.rect.y,
                        workspace: workspace, dividers: dividers, headers: hits, into: &finalList)
                }
                ToastPresentation.draw(
                    "Glass on", windowWidth: size.width, rounded: true, glass: true,
                    into: &finalList)
                renderer.frame = finalList
                view.draw()
                try? await Task.sleep(for: .seconds(1))
                _ = capture("controls")
                app.terminate(nil)
            }
        }
        if CommandLine.arguments.contains("--capture-blur") {
            Task { @MainActor in
                for amount in [0.0, 0.05, 0.25, 1.0] {
                    var value = appearance
                    value.setGlassBlurAmount(amount)
                    window.contentView = GlassHost(view, appearance: value)
                    view.draw()
                    try? await Task.sleep(for: .seconds(3))
                    let screenFrame = screen.frame
                    let rect =
                        "\(Int(window.frame.minX)),\(Int(screenFrame.maxY-window.frame.maxY)),\(Int(window.frame.width)),\(Int(window.frame.height))"
                    let output = "/tmp/sting-backdrop-\(Int(amount*100)).png"
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", "-R", rect, output]
                    try? capture.run()
                    capture.waitUntilExit()
                    print(
                        output, "access", BackdropBlur.shared.hasAccess, "captured",
                        BackdropBlur.shared.capturedDisplayCount, "failure",
                        BackdropBlur.shared.failure ?? "none")
                }
                let layout = WorkspaceLayout()
                let workspace = layout.workspaceRect(
                    width: size.width, height: size.height, sidebarWidth: state.sidebarWidth)
                let dividers = state.panes.dividers(in: workspace)
                if let divider = dividers.first {
                    let x = divider.hitRect.x + divider.hitRect.width / 2, y = workspace.y + 180
                    var list = layout.draw(
                        snapshot: snapshot, state: state, width: size.width, height: size.height,
                        frames: [:])
                    let hits = list.hits
                    PaneHandles.draw(
                        .divider(divider.path), x: x, y: y, workspace: workspace,
                        dividers: dividers, headers: hits, into: &list)
                    renderer.frame = list
                    view.draw()
                    try? await Task.sleep(for: .seconds(1))
                    let rect =
                        "\(Int(window.frame.minX)),\(Int(screen.frame.maxY-window.frame.maxY)),\(Int(window.frame.width)),\(Int(window.frame.height))"
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", "-R", rect, "/tmp/sting-pane-handles.png"]
                    try? capture.run()
                    capture.waitUntilExit()
                }
                app.terminate(nil)
            }
        }
        withExtendedLifetime((renderer, window, backdrop)) { app.run() }
    }
}

@MainActor private final class GlassBackdrop: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSGradient(colors: [
            NSColor(calibratedRed: 0.10, green: 0.23, blue: 0.16, alpha: 1),
            NSColor(calibratedRed: 0.63, green: 0.75, blue: 0.40, alpha: 1),
            NSColor(calibratedRed: 0.13, green: 0.42, blue: 0.44, alpha: 1),
        ])!.draw(in: bounds, angle: 25)
        // Sharp detail beneath the glass makes a missing backdrop blur obvious.
        for row in 0..<18 {
            let text = "Background window · The quick brown fox · 0123456789"
            (text as NSString).draw(
                at: NSPoint(x: 30, y: Double(row) * 40 + 10),
                withAttributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 17, weight: .regular),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.6),
                ])
        }
        for index in 0..<5 {
            NSColor(calibratedRed: 0.9, green: 0.8, blue: 0.45, alpha: 0.35).setFill()
            NSBezierPath(
                ovalIn: NSRect(x: 650 + index * 35, y: 90 + index * 95, width: 230, height: 120)
            ).fill()
        }
    }
}
