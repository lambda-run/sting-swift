// Renders the same shared touch layout with Sting's production Metal backend.
import AppKit
import MetalKit
import StingAppKit
import StingRender

@main enum MobilePreview {
    @MainActor static func main() throws {
        let directory = URL(
            fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "dist/previews/mobile",
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("Metal is unavailable")
        }
        let renderer = try MetalBackend(device: device, appearance: Appearance())
        for (name, width, height, selection) in [
            ("phone-workspace", 402.0, 874.0, nil), ("phone-agent-list", 402, 874, nil),
            ("phone-expanded-tray", 402, 874, nil), ("phone-conversation", 402, 874, "chat"),
            ("phone-max-machine", 440, 956, "mac"), ("wide-conversation", 768, 1024, "chat"),
        ] as [(String, Double, Double, String?)] {
            var state = MobileWorkspaceState()
            state.selectedID = selection
            state.overviewList = name == "phone-agent-list"
            state.trayExpanded = name == "phone-expanded-tray"
            if selection == "chat" { state.section = .conversations }
            let frame = MobileWorkspaceLayout().draw(
                snapshot: MobilePreviewData.snapshot, state: state, width: width, height: height,
                insets: MobileInsets(top: 62, bottom: 34),
                markPath: FileManager.default.currentDirectoryPath
                    + "/assets/brand/sting-mark-white.png")
            renderer.frame = frame.displayList
            let image = try renderer.image(size: CGSize(width: width, height: height), scale: 2)
            let bitmap = NSBitmapImageRep(cgImage: image)
            guard let png = bitmap.representation(using: .png, properties: [:]) else {
                fatalError("PNG encoding failed")
            }
            let path = directory.appendingPathComponent(name + ".png")
            try png.write(to: path)
            print(path.path)
        }
    }
}
