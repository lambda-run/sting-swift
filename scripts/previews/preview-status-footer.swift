import AppKit
import Metal
import OneShotUIMetal
import StingProtocol
import StingRender

/// Synthetic workspaces, rendered through production layout and the shared GPU renderer.
@main enum StatusFooterPreview {
    @MainActor static func main() throws {
        let directory = URL(
            fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "dist/status-adoption",
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let device = MTLCreateSystemDefaultDevice()!
        var count = 0
        for (name, status) in [
            ("reply", NodeStatus.complete), ("responding", .running), ("limit", .failed),
            ("failed", .failed),
        ] {
            let machine = ResourceNode(
                id: "machine", title: "This Mac", content: .machine(host: .local))
            let chat = ResourceNode(
                id: "chat", parentID: machine.id, title: "Design review", content: .conversation)
            var reply = ResourceNode(
                id: "reply", parentID: chat.id, title: BuiltinProvider.chatGPTPlan.rawValue,
                content: .message(role: .assistant, body: "The workspace is ready for review."),
                status: status)
            reply.metrics.tokens = 12_345
            if name == "limit" {
                reply.modelFailure = ModelRequestFailure(
                    message: "Usage limit reported", code: ModelRequestFailure.chatGPTUsageLimitCode
                )
            }
            let snapshot = WorkspaceSnapshot(nodes: [machine, chat, reply])
            for width in [600.0, 1200.0] {
                for (theme, glass) in [(ColorTheme.light, false), (.sting, false), (.light, true)] {
                    var appearance = Appearance()
                    appearance.selectTheme(theme)
                    appearance.glass = glass
                    let renderer = try MetalRenderer(
                        device: device,
                        resolveInk: { appearance.resolve($0, reduceTransparency: false) })
                    var state = CanvasState()
                    state.selectedID = chat.id
                    state.executionResourceID = chat.id
                    state.modelUsage = ModelUsageSummary(
                        provider: BuiltinProvider.chatGPTPlan.rawValue, snapshot: snapshot)
                    state.pendingKeys = "10g"
                    state.glass = glass
                    let size = CGSize(width: width, height: 420)
                    let frame = WorkspaceLayout().draw(
                        snapshot: snapshot, state: state, width: width, height: 420, frames: [:])
                    let execution = frame.hits.filter { $0.action == .executionStatus },
                        usage = frame.hits.filter { $0.action == .chatGPTUsage }
                    precondition(execution.count == 1 && usage.count == 1)
                    precondition(execution[0].rect.x + execution[0].rect.width < usage[0].rect.x)
                    precondition(!frame.hits.contains { $0.value == "footer.status" })
                    renderer.commands = frame.commands
                    let image = try renderer.image(size: size, scale: 1)
                    let bitmap = NSBitmapImageRep(cgImage: image)
                    let path = directory.appendingPathComponent(
                        "footer-\(name)-\(theme.rawValue)-\(Int(width))\(glass ? "-glass":"").png")
                    try bitmap.representation(using: .png, properties: [:])!.write(to: path)
                    count += 1
                }
            }
        }
        print(
            "Rendered \(count) production workspace previews: four reply states, two widths, light/Sting/glass; footer actions remain distinct and accessible."
        )
    }
}
