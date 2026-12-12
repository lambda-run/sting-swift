import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingRender

/// Renders the real workspace footer with synthetic usage, without accounts or network.
@main enum UsagePreview {
    @MainActor static func main() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw MetalBackend.RenderError.unavailable
        }
        let output = URL(
            fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "dist/usage",
            isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let root = ResourceNode(id: "workspace", title: "My workspace", content: .workspace)
        let local = ResourceNode(
            id: "local", parentID: root.id, title: "This Mac", content: .machine(host: .local))
        var reply = ResourceNode(
            id: "reply", parentID: local.id, title: BuiltinProvider.chatGPTPlan.rawValue,
            content: .message(role: .assistant, body: ""), status: .failed)
        reply.metrics.tokens = 14_682
        reply.modelFailure = ModelRequestFailure(
            message: "Fixture usage limit", code: ModelRequestFailure.chatGPTUsageLimitCode)
        let snapshot = WorkspaceSnapshot(nodes: [root, local, reply])
        for width in [800.0, 1200] {
            for theme in [ColorTheme.light, .sting] {
                var state = CanvasState()
                state.sidebar = false
                state.selectedID = local.id
                state.panes = .leaf(Pane(id: "tree", content: .tree))
                state.activePane = "tree"
                state.modelUsage = ModelUsageSummary(
                    provider: BuiltinProvider.chatGPTPlan.rawValue, snapshot: snapshot)
                state.inscriptionPath =
                    FileManager.default.currentDirectoryPath
                    + "/assets/brand/sting-inscription-line.png"
                var appearance = Appearance()
                appearance.selectTheme(theme)
                let renderer = try MetalBackend(device: device, appearance: appearance)
                renderer.frame = WorkspaceLayout().draw(
                    snapshot: snapshot, state: state, width: width, height: 500, frames: [:])
                let image = try renderer.image(size: CGSize(width: width, height: 500), scale: 2)
                let path = output.appendingPathComponent(
                    "usage-\(Int(width))-\(theme.rawValue).png")
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                    .write(to: path)
                print(path.path)
            }
        }
    }
}
