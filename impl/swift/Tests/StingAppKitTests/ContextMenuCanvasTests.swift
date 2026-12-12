import AppKit
import OneShotUI
@testable import OneShotUIAppKit
import StingProtocol
import StingRender
import Testing

struct ContextMenuCanvasTests {
    // Opt in on a Mac with Metal. Never create or order a window.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ONESHOT_TEST_OFFSCREEN_METAL"] == "1"),
          arguments: UIColorTheme.allCases)
    @MainActor func firstFrameHasVisibleTitlesAtHitTargets(theme: UIColorTheme) throws {
        let root = ResourceNode(id: "root", title: "Root", content: .project(path: "/Root"))
        let parent = ResourceNode(id: "parent", parentID: root.id, title: "Sources",
                                  content: .directory(path: "/Root/Sources"))
        let folder = ResourceNode(id: "folder", parentID: parent.id, title: "Host",
                                  content: .directory(path: "/Root/Sources/Host"))
        let file = ResourceNode(id: "file", parentID: folder.id, title: "main.swift",
                                content: .artifact(path: "/Root/Sources/Host/main.swift"))
        let index = WorkspaceIndex(.init(nodes: [root, parent, folder, file]))
        let pane = Pane(id: "tree", resourceID: root.id)
        for node in [folder, file] {
            let menu = ResourceMenuTarget(node: node, tree: pane, index: index,
                canAddResourcePane: true, conversationActions: [])
            let titles = menu.items.map(\.title)
            #expect(titles.contains("Move Up One Level") == (node.id == folder.id))
            #expect(titles.contains("Add to Workspace…") == (node.id == folder.id))
            try checkCanvas(menu.items, theme: theme)
        }
    }

    @MainActor private func checkCanvas(_ items: [UIMenuItem], theme: UIColorTheme) throws {
        let titles = items.map(\.title)
        let state = UIMenuState(items)
        let panel = UIMenuPanelLayout(
            items: items, selected: state.selection[0], at: Rect(317, 221, 0, 0),
            viewport: Rect(0, 0, 1100, 800), width: 236, scrollOffset: 0)
        var appearance = UIAppearanceValues()
        appearance.selectTheme(theme)
        let canvas = try MenuCanvas { appearance.resolve($0, reduceTransparency: false) }
        canvas.frame = NSRect(x: 0, y: 0, width: panel.rect.width, height: panel.rect.height)
        try canvas.paint(state, level: 0, panel: panel, pixelScale: 2)
        #expect(canvas.window == nil)
        #expect(canvas.accessibilityChildren()?.count == items.filter(\.navigable).count)

        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(canvas.bounds.width * 2),
            pixelsHigh: Int(canvas.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        let previous = NSGraphicsContext.current
        defer { NSGraphicsContext.current = previous }
        context.cgContext.translateBy(x: 0, y: CGFloat(bitmap.pixelsHigh))
        context.cgContext.scaleBy(x: 2, y: -2)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
        canvas.draw(canvas.bounds)

        for (index, row) in panel.rows.enumerated() where !titles[index].isEmpty {
            let y = row.y - panel.rect.y + row.height / 2
            #expect(canvas.row(at: NSPoint(x: 34, y: y)) == index)
            // Compare the title with the empty leading margin on the same row.
            let center = Int(y * 2)
            let background = try #require(bitmap.colorAt(x: 40, y: center))
            let visible = (center - 12 ... center + 12).contains { py in
                (64 ..< 200).contains { px in
                    guard let pixel = bitmap.colorAt(x: px, y: py) else { return false }
                    return abs(pixel.greenComponent - background.greenComponent) > 0.25
                }
            }
            #expect(visible, "Missing title at row \(index): \(titles[index])")
        }
    }
}
