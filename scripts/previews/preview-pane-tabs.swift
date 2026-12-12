import StingAppKit
import Foundation
import AppKit
import MetalKit
import StingProtocol
import StingRender

@main enum PaneTabsPreview {
    @MainActor static func main() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        let nodes = [
            ResourceNode(
                id: "plan", title: "Workspace plan",
                content: .note(
                    body:
                        "# Workspace plan\n\nPanes show work side by side. Tabs keep several views in the same pane.\n\n## Next steps\n\n- Keep the resource tree as the complete library.\n- Use Open views for the current working set.\n- Drag a tab into another pane to move it."
                )),
            ResourceNode(
                id: "notes", title: "Design notes",
                content: .note(
                    body:
                        "# Design notes\n\nHorizontal and vertical tabs share the same saved group.\n\nClosing a view leaves the resource in the workspace."
                )),
            ResourceNode(
                id: "review", title: "Review checklist",
                content: .note(
                    body:
                        "# Review\n\n- Check layout memory\n- Switch tab orientation\n- Keep a preview\n- Reorder and move tabs"
                )),
        ]
        let snapshot = WorkspaceSnapshot(nodes: nodes)
        var navigator = Pane(id: "navigator", content: .tree)
        navigator.navigationMode = .openViews
        var horizontal = Pane(id: "horizontal")
        horizontal.open("plan")
        horizontal.open("notes", preview: true)
        horizontal.activateTab(horizontal.tabs[0].id)
        var vertical = Pane(id: "vertical")
        vertical.open("review")
        vertical.open("notes")
        vertical.tabPlacement = .vertical
        var state = CanvasState()
        state.sidebar = false
        state.activePane = "horizontal"
        state.selectedID = "plan"
        state.avatarNormalPath =
            FileManager.default.currentDirectoryPath + "/assets/brand/sting-mark-blue.png"
        state.notificationBadge = .unread(3)
        state.panes = .split(
            .horizontal, 0.22, .leaf(navigator),
            .split(.horizontal, 0.55, .leaf(horizontal), .leaf(vertical)))
        for theme in [ColorTheme.sting, .light] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            renderer.frame = WorkspaceLayout().draw(
                snapshot: snapshot, state: state, width: 1500, height: 850, frames: [:])
            let bitmap = NSBitmapImageRep(
                cgImage: try renderer.image(size: CGSize(width: 1500, height: 850), scale: 1))
            let destination = URL(
                fileURLWithPath: "dist/previews/sting-pane-tabs-\(theme.rawValue).png")
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bitmap.representation(using: .png, properties: [:])!.write(to: destination)
            print(destination.path)
        }
    }
}
