import StingAppKit
// Render fixtures through the production Metal backend; no live account or workspace access.
import AppKit
import MetalKit
import StingProtocol
import StingRender

@main enum ActivityPreview {
    @MainActor static func main() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        let machine = ResourceNode(
            id: "machine", title: "This Mac", content: .machine(host: "localhost"))
        let project = ResourceNode(
            id: "project", title: "Sting", content: .project(path: "/tmp/sting"))
        let terminal = ResourceNode(
            id: "terminal", title: "Bash", content: .process(command: "Bash"), status: .running)
        var action = ResourceNode(
            id: "action", title: "resource_list",
            content: .message(role: .tool, body: "resource_list"), status: .complete)
        action.actionCall = ActionCall(id: "preview", name: "resource_list", arguments: [:])
        action.actionResult = ActionResult(
            callID: "preview",
            content: .object([
                "children": .array(
                    [machine, project, terminal].map {
                        .object([
                            "id": .string($0.id), "title": .string($0.title),
                            "kind": .string($0.content.kind.rawValue),
                            "status": .string($0.status.rawValue),
                        ])
                    })
            ]))
        let snapshot = WorkspaceSnapshot(nodes: [machine, project, terminal, action])
        let renderer = try MetalBackend(device: device)
        var list = DisplayList(width: 620, height: 270)
        list.fill(Rect(0, 0, 620, 270), .panel)
        ActionRenderer().draw(
            node: action, snapshot: snapshot, in: Rect(8, 8, 604, 254), scroll: 0, into: &list)
        renderer.frame = list
        let image = try renderer.image(size: CGSize(width: 620, height: 270), scale: 2)
        let output = URL(fileURLWithPath: "dist/previews/tool-result.png")
        try FileManager.default.createDirectory(
            at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(
            to: output)
        print(output.path)
        let root = ResourceNode(id: "notebook", title: "Notebook", content: .conversation)
        var shell = ResourceNode(
            id: "shell", parentID: root.id, title: "Bash", content: .process(command: "Bash"),
            status: .running)
        shell.execution = ProcessExecution(targetID: nil, directory: "/tmp", isSession: true)
        var command = ResourceNode(
            id: "command", parentID: shell.id, title: "pwd", content: .process(command: "pwd"),
            status: .complete)
        command.output = "/tmp\n"
        command.createdAt = Date(timeIntervalSince1970: 1)
        var request = ResourceNode(
            id: "request", parentID: root.id, title: "Explain",
            content: .message(role: .user, body: "Explain that directory, please."))
        request.createdAt = Date(timeIntervalSince1970: 2)
        let recording = ResourceNode(
            id: "voice-recording", title: "Voice recording",
            content: .artifact(path: "/tmp/voice-recording.caf"))
        request.contextIDs = [recording.id]
        var response = ResourceNode(
            id: "response", parentID: request.id, title: "Assistant",
            content: .message(
                role: .assistant,
                body:
                    "You’re working in `/tmp`. Your shell stays open, so the next command uses the same directory and environment."
            ), status: .complete)
        response.createdAt = Date(timeIntervalSince1970: 3)
        var next = ResourceNode(
            id: "next", parentID: shell.id, title: "printf",
            content: .process(command: "printf 'still here'"), status: .complete)
        next.output = "still here\n"
        next.createdAt = Date(timeIntervalSince1970: 4)
        let sessionSnapshot = WorkspaceSnapshot(nodes: [
            root, shell, command, request, recording, response, next,
        ])
        var sessionFrame = DisplayList(width: 700, height: 530)
        sessionFrame.fill(Rect(0, 0, 700, 530), .panel)
        Notebook(root: root, snapshot: sessionSnapshot).draw(
            snapshot: sessionSnapshot, in: Rect(16, 16, 668, 498), scroll: 0, into: &sessionFrame)
        renderer.frame = sessionFrame
        let sessionImage = try renderer.image(size: CGSize(width: 700, height: 530), scale: 2)
        let sessionOutput = output.deletingLastPathComponent().appendingPathComponent(
            "notebook.png")
        try NSBitmapImageRep(cgImage: sessionImage).representation(using: .png, properties: [:])!
            .write(to: sessionOutput)
        print(sessionOutput.path)
        var removal = ResourceNode(
            id: "removal", title: "resource_remove", content: .message(role: .tool, body: ""),
            status: .complete)
        removal.actionCall = ActionCall(
            id: "remove-fixture", name: "resource_remove", arguments: [:])
        removal.actionResult = ActionResult(
            callID: "remove-fixture",
            content: .object([
                "removed": .array(
                    (1...8).map {
                        .object([
                            "id": .string("history-\($0)"),
                            "title": .string("printf 'Connected to '; hostname; uname -s"),
                            "kind": .string("process"),
                        ])
                    }),
                "totalCount": .number(8), "undoable": .bool(true),
            ]))
        var removalFrame = DisplayList(width: 700, height: 540)
        removalFrame.fill(Rect(0, 0, 700, 540), .panel)
        ActionRenderer().draw(
            node: removal, snapshot: .init(nodes: [removal]), in: Rect(8, 8, 684, 524), scroll: 0,
            into: &removalFrame)
        renderer.frame = removalFrame
        let removalImage = try renderer.image(size: CGSize(width: 700, height: 540), scale: 2)
        let removalOutput = output.deletingLastPathComponent().appendingPathComponent(
            "removed-history.png")
        try NSBitmapImageRep(cgImage: removalImage).representation(using: .png, properties: [:])!
            .write(to: removalOutput)
        print(removalOutput.path)

        var activityOne = action
        activityOne.id = "activity-one"
        activityOne.parentID = root.id
        activityOne.createdAt = Date(timeIntervalSince1970: 3)
        var activityTwo = ResourceNode(
            id: "activity-two", parentID: root.id, title: "Run tests",
            content: .message(role: .tool, body: ""), status: .complete)
        activityTwo.createdAt = Date(timeIntervalSince1970: 4)
        activityTwo.actionCall = ActionCall(
            id: "tests", name: "command_run", arguments: ["command": .string("swift test")])
        var tests = ResourceNode(
            id: "tests-output", parentID: root.id, title: "swift test",
            content: .process(command: "swift test"), status: .complete)
        tests.output = "Building for debugging...\nBuild complete!\n42 tests passed in 1.2 seconds."
        tests.createdAt = Date(timeIntervalSince1970: 5)
        activityTwo.actionResult = ActionResult(
            callID: "tests", content: .object(["operationID": .string(tests.id)]))
        var manual = ResourceNode(
            id: "manual-ls", parentID: root.id, title: "ls", content: .process(command: "ls"),
            status: .complete)
        manual.createdAt = Date(timeIntervalSince1970: 6)
        manual.output = "Applications    Documents    Library    Music    Public\n"
        let activitySnapshot = WorkspaceSnapshot(nodes: [
            root, activityOne, activityTwo, tests, manual, machine, project, terminal,
        ])
        for mode in ["collapsed", "rows", "output", "graph"] {
            var state = ActivityViewState()
            if mode != "collapsed" { state.expandedGroups.insert(activityOne.id) }
            if mode == "output" || mode == "graph" { state.expandedItems.insert(activityTwo.id) }
            if mode == "graph" { state.graphGroups.insert(activityOne.id) }
            var frame = DisplayList(width: 700, height: 360)
            frame.fill(Rect(0, 0, 700, 360), .panel)
            Notebook(root: root, snapshot: activitySnapshot, activityState: state).draw(
                snapshot: activitySnapshot, in: Rect(16, 16, 668, 328), scroll: 0, into: &frame)
            renderer.frame = frame
            let rendered = try renderer.image(size: CGSize(width: 700, height: 360), scale: 2)
            let destination = output.deletingLastPathComponent().appendingPathComponent(
                "activity-" + mode + ".png")
            try NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])!
                .write(to: destination)
            print(destination.path)
        }

        let voiceStates: [(String, VoiceOverlayState)] = [
            ("permission", .permission), ("pending", .permissionPending),
            ("denied", .permissionDenied),
            ("live", .listening([0.1, 0.3, 0.5, 0.9, 0.6, 0.8, 0.4, 0.2, 0.3, 0.7, 0.4, 0.1])),
            (
                "transcript",
                .transcript(
                    "Sting keeps my workspace connected. I can keep speaking while the text updates.",
                    [0.2, 0.5, 0.8, 0.4, 0.2])
            ),
        ]
        for (name, state) in voiceStates {
            renderer.frame = VoiceOverlayLayout().draw(state)
            let voiceImage = try renderer.image(
                size: CGSize(width: state.size.width, height: state.size.height), scale: 2)
            let voiceOutput = output.deletingLastPathComponent().appendingPathComponent(
                "voice-\(name).png")
            try NSBitmapImageRep(cgImage: voiceImage).representation(using: .png, properties: [:])!
                .write(to: voiceOutput)
            print(voiceOutput.path)
        }
    }
}
