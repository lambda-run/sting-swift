import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import StingProtocol
import OneShotUI
import OneShotUIMetal
import StingRender

extension HeadlessCatalogRenderer {
    private enum ActivityFeedbackRenderError: Error { case geometry, write }
    @MainActor static func renderActionDetails(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let target = ResourceNode(
            id: "machine", title: "Development machine", content: .machine(host: "localhost"),
            status: .offline)
        var receipt = ResourceNode(
            id: "resources", title: "resource_list", content: .message(role: .tool, body: ""),
            status: .complete)
        receipt.actionCall = ActionCall(
            id: "list", name: "resource_list", arguments: ["resourceID": .string(target.id)])
        receipt.actionResult = ActionResult(
            callID: "list",
            content: .object([
                "children": .array([
                    .object([
                        "id": .string(target.id), "title": .string(target.title),
                        "kind": .string("machine"), "status": .string("offline"),
                    ])
                ])
            ]))
        var failure = ResourceNode(
            id: "failure", title: "command_run", content: .message(role: .tool, body: ""),
            status: .failed)
        failure.actionCall = ActionCall(
            id: "build", name: "command_run", arguments: ["command": .string("swift build")])
        failure.actionResult = ActionResult(
            callID: "build",
            content: .string(
                "The build failed. Your command and output are retained for inspection."),
            isError: true, failure: .failed)
        var running = ResourceNode(
            id: "running", title: "command_run", content: .message(role: .tool, body: ""),
            status: .running)
        running.actionCall = ActionCall(
            id: "check", name: "command_run", arguments: ["command": .string("swift test")])
        let actions = [receipt, failure, running],
            snapshot = WorkspaceSnapshot(nodes: [target] + actions), drawer = ActionRenderer()
        var records: [[String: Any]] = []
        for theme in [ColorTheme.sting, .light] {
            for width in [180.0, 240, 760] {
                var appearance = Appearance()
                appearance.selectTheme(theme)
                let palette = appearance
                let renderer = try MetalRenderer(
                    device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
                let heights = actions.map {
                    drawer.height(
                        ActionPresentation(node: $0, snapshot: snapshot), width: width - 24) + 24
                }
                let height = heights.reduce(56, +) + Double(actions.count) * 12
                var list = DisplayList(width: width, height: height)
                list.fill(Rect(0, 0, width, height), .background)
                list.text("Action details", 16, 18, width - 32, size: 16)
                var y = 52.0
                for (i, action) in actions.enumerated() {
                    drawer.draw(
                        node: action, snapshot: snapshot, in: Rect(0, y, width, heights[i]),
                        scroll: 0, into: &list)
                    y += heights[i] + 12
                }
                guard list.hits.filter({ $0.action == .actionRaw }).count == 3,
                    LoadingIndicatorPainter.apply(to: &list, at: 0.2),
                    UIDrawingLayer.inspect(list.commands) != nil
                else { throw ActivityFeedbackRenderError.geometry }
                renderer.commands = list.commands
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 2)
                let name = "action-details-\(theme.rawValue)-\(Int(width)).png"
                guard
                    let destination = CGImageDestinationCreateWithURL(
                        output.appendingPathComponent(name) as CFURL,
                        UTType.png.identifier as CFString, 1, nil)
                else { throw ActivityFeedbackRenderError.write }
                CGImageDestinationAddImage(destination, image, nil)
                guard CGImageDestinationFinalize(destination) else {
                    throw ActivityFeedbackRenderError.write
                }
                records.append([
                    "file": name, "width": width, "height": height, "theme": theme.rawValue,
                    "desktopExecution": false,
                ])
            }
        }
        try JSONSerialization.data(
            withJSONObject: [
                "status": "passed", "count": records.count, "outputs": records,
                "desktopExecution": false,
            ], options: [.prettyPrinted, .sortedKeys]
        ).write(to: output.appendingPathComponent("proof.json"))
        print("Exported6 production action-detail frames without desktop interaction.")
    }
    @MainActor static func renderActivityFeedback(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var records: [[String: Any]] = []
        for theme in [ColorTheme.sting, .light] {
            for width in [240.0, 760] {
                var appearance = Appearance()
                appearance.selectTheme(theme)
                let palette = appearance
                let renderer = try MetalRenderer(
                    device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
                let height = 790.0, viewport = Rect(12, 36, width - 24, height - 48)
                var list = DisplayList(width: width, height: height)
                list.fill(Rect(0, 0, width, height), .panel)
                list.text("Activity feedback", 16, 12, width - 32, size: 14)
                var y = 42.0
                for (i, status) in [
                    NodeStatus.running, .failed, .cancelled, .offline, .idle, .complete,
                ].enumerated() {
                    var node = ResourceNode(
                        id: "activity.\(i)", title: "Read resources",
                        content: .process(command: "Read resources"), status: status)
                    if status == .failed {
                        node.content = .process(command: "./tool --help")
                        node.output = "exec format error: ./tool\nMore output\n"
                        node.execution = ProcessExecution(targetID: nil, directory: "/tmp", exitCode: 126)
                    }
                    let model = ActivityPresentation(
                        nodes: [node], snapshot: WorkspaceSnapshot(nodes: [node]))
                    let bodyHeight = model.height(width: width - 24, state: .init())
                    model.draw(
                        in: Rect(12, y, width - 24, bodyHeight), viewport: viewport, state: .init(),
                        into: &list)
                    list.commands.append(.line(16, y + bodyHeight + 3, width - 16, y + bodyHeight + 3, 0.5, .line))
                    y += bodyHeight + 8
                }
                list.text("Expanded work", 16, y + 8, width - 32, size: 11, ink: .muted)
                y += 34
                let nodes = [
                    ("Read the source", NodeStatus.complete), ("Build the interface", .running),
                    ("Review the result", .idle),
                    ("Run the previous check", .failed),
                ].enumerated().map { i, value in
                    var node = ResourceNode(
                        id: "work.\(i)", title: value.0, content: .process(command: value.0),
                        status: value.1)
                    if value.1 == .complete { node.operationDuration = 1.2 }
                    if value.1 == .failed { node.output = "The previous check returned an error." }
                    return node
                }
                let model = ActivityPresentation(
                    nodes: nodes, snapshot: WorkspaceSnapshot(nodes: nodes))
                var state = ActivityViewState()
                state.expandedGroups.insert(model.id)
                let body = Rect(12, y, width - 24, model.height(width: width - 24, state: state))
                model.draw(in: body, viewport: viewport, state: state, into: &list)
                y += body.height + 16
                let failed = ResourceNode(
                    id: "failed", title: "Build", content: .process(command: "Build"),
                    status: .failed)
                let stopped = ResourceNode(
                    id: "stopped", title: "Review", content: .process(command: "Review"),
                    status: .cancelled)
                let attention = ActivityPresentation(
                    nodes: [failed, stopped], snapshot: WorkspaceSnapshot(nodes: [failed, stopped]))
                attention.draw(
                    in: Rect(12, y, width - 24, attention.height(width: width - 24, state: .init())),
                    viewport: viewport, state: .init(), into: &list
                )
                guard LoadingIndicatorPainter.apply(to: &list, at: 0.2),
                    UIDrawingLayer.inspect(list.commands) != nil
                else { throw ActivityFeedbackRenderError.geometry }
                renderer.commands = list.commands
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 2)
                let name = "activity-feedback-\(theme.rawValue)-\(Int(width)).png"
                guard
                    let destination = CGImageDestinationCreateWithURL(
                        output.appendingPathComponent(name) as CFURL,
                        UTType.png.identifier as CFString, 1, nil)
                else { throw ActivityFeedbackRenderError.write }
                CGImageDestinationAddImage(destination, image, nil)
                guard CGImageDestinationFinalize(destination) else {
                    throw ActivityFeedbackRenderError.write
                }
                records.append([
                    "file": name, "width": width, "theme": theme.rawValue,
                    "desktopExecution": false,
                ])
            }
        }
        try JSONSerialization.data(
            withJSONObject: [
                "status": "passed", "count": records.count, "outputs": records,
                "desktopExecution": false,
            ], options: [.prettyPrinted, .sortedKeys]
        ).write(to: output.appendingPathComponent("proof.json"))
        print("Exported4 production activity-feedback frames without desktop interaction.")
    }
}
