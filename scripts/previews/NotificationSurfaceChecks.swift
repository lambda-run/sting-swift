import AppKit
import MetalKit
import StingProtocol
import StingRender

@MainActor enum NotificationSurfaceChecks {
    static func run(store: WorkspaceStore, output: URL, device: MTLDevice) async throws {
        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw WorkspaceError.invalid("Notification review fixture did not settle")
        }
        let first = try await store.engine.send(
            .create(
                parentID: nil, title: "Review chat",
                content: .agent(provider: BuiltinProvider.chatGPTPlan.rawValue)))!
        let reply = try await store.engine.send(
            .create(
                parentID: first, title: "Assistant response",
                content: .message(
                    role: .assistant,
                    body: "The reviewable response is ready. What would you like changed?")))!
        let second = try await store.engine.send(
            .create(
                parentID: nil, title: "Another chat",
                content: .agent(provider: BuiltinProvider.chatGPTPlan.rawValue)))!
        try await wait { store.snapshot.node(reply) != nil && store.snapshot.node(second) != nil }
        store.dismissNotices(Set(store.inbox.notices.map(\.id)))
        store.recordNotice(
            kind: .finished, title: "Finished: Review chat", detail: "Ready to view",
            resourceID: reply)
        store.recordNotice(
            kind: .review, title: "Another chat", detail: "Ready to review", resourceID: second)
        var commands: [WorkspaceCommand] = []
        let controller = try NotificationController(
            store: store,
            composerOperations: .init(
                destination: { first },
                execute: { command in
                    commands.append(command)
                    return nil
                }))
        var openedInbox = false
        var openedWorkspace = false
        let overview = try MenuBarOverviewController(
            store: store, onOpenNotifications: { openedInbox = true },
            onOpenWorkspace: { openedWorkspace = true })
        defer {
            controller.close()
            overview.close()
        }
        func frame() -> DisplayList { PreviewSurfaces.frame(controller) }
        let initialSelection = store.selectedID
        let inbox = frame()
        func hasText(_ list: DisplayList, _ text: String) -> Bool {
            list.commands.contains {
                if case .text(_, let value, _, _, _) = $0 { return value.contains(text) }
                return false
            }
        }
        precondition(
            !hasText(inbox, "Tokens recorded"),
            "In-app notifications must not contain workspace metrics")
        let menu = PreviewSurfaces.frame(overview)
        precondition(hasText(menu, "Tokens recorded"), "The menu bar must show workspace metrics")
        precondition(
            !menu.hits.contains {
                $0.action == .select || $0.action == .readAll || $0.action == .dismiss
            }, "The overview must not contain inbox controls")
        let unread = store.unreadCount
        overview.handle(HitRegion(Rect(0, 0, 1, 1), .notifications))
        precondition(
            openedInbox && store.unreadCount == unread,
            "Opening the inbox must preserve unread state")
        overview.handle(HitRegion(Rect(0, 0, 1, 1), .noticeWorkspace))
        precondition(
            openedWorkspace && store.unreadCount == unread,
            "Opening Sting must preserve unread state")
        try PreviewSurfaces.export(
            controller, name: "notifications-in-app", theme: .sting, device: device, output: output)
        try PreviewSurfaces.export(
            overview, name: "sting-overview", theme: .sting, device: device, output: output)
        try PreviewSurfaces.export(
            overview, name: "sting-overview-light", theme: .light, device: device, output: output)
        precondition(
            !inbox.commands.contains {
                if case .ellipse(_, let ink) = $0 { return ink.role == .accent }
                return false
            }, "Notification rows must not draw unread dots")
        precondition(
            !inbox.commands.contains {
                if case .icon(_, let icon, _) = $0 { return icon == .check }
                return false
            }, "Notification rows must not draw completion ticks")
        let savedSnapshot = store.snapshot
        var mac = ResourceNode(
            id: "overview-mac", title: "This Mac", content: .machine(host: .local),
            metrics: Metrics(cpuPercent: 18.4, memoryBytes: 8_400_000_000))
        mac.createdAt = Date()
        let remote = ResourceNode(
            id: "overview-remote", title: "Development", content: .machine(host: "dev"))
        var shell = ResourceNode(
            id: "overview-shell", title: "Remote shell", content: .process(command: "bash"),
            status: .running)
        shell.execution = ProcessExecution(targetID: remote.id, directory: "/", isSession: true)
        let command = ResourceNode(
            id: "overview-command", title: "Build", content: .process(command: "swift build"),
            status: .running)
        var samples = [mac, remote, shell, command]
        for (hour, count) in [1, 2, 1, 3, 6, 2, 1, 5, 3, 8, 2, 4].enumerated() {
            for n in 0..<count {
                var sample = ResourceNode(
                    id: "overview-reply-\(hour)-\(n)", title: "Reply",
                    content: .message(role: .assistant, body: ""), status: .complete,
                    metrics: Metrics(tokens: 840))
                sample.updatedAt = Date().addingTimeInterval(-Double(hour) * 3_600 - 60)
                samples.append(sample)
            }
        }
        store.snapshot.nodes.removeAll { $0.content.isLocalMachine }
        store.snapshot.nodes.append(contentsOf: samples)
        try PreviewSurfaces.export(
            overview, name: "sting-overview-populated", theme: .sting, device: device,
            output: output)
        store.snapshot = savedSnapshot
        controller.reviewResource(reply)
        precondition(frame().hits.contains { $0.action == .noticeBack })
        precondition(
            store.selectedID == initialSelection, "Reading a notice must stay inside notifications")
        precondition(commands.isEmpty, "Opening a notice must not send a reply")
        func descendants(_ view: NSView) -> [NSView] {
            view.subviews.flatMap { [$0] + descendants($0) }
        }
        func editor() -> NSTextView {
            descendants(controller.surface).compactMap { $0 as? NSTextView }.first!
        }
        var input = editor()
        input.string = "Please revise the plan."
        input.delegate?.textDidChange?(
            Notification(name: NSText.didChangeNotification, object: input))
        _ = frame()
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .noticeBack))
        controller.reviewResource(second)
        _ = frame()
        precondition(editor().string.isEmpty, "A different chat must have its own draft")
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .noticeBack))
        controller.reviewResource(reply)
        _ = frame()
        input = editor()
        precondition(
            input.string == "Please revise the plan.", "Returning to a chat must preserve its draft"
        )
        controller.window?.orderFront(nil)
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: controller.window!.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
        input.keyDown(with: event)
        try await wait { commands.count == 1 }
        guard case .send(let parent, let text, _, _, _, _, _) = commands[0] else {
            preconditionFailure("Expected an in-notification chat reply")
        }
        precondition(
            parent == first && text == "Please revise the plan.",
            "Reply must target the reviewed conversation")
        try PreviewSurfaces.export(
            controller, name: "notification-chat-review", theme: .sting, device: device,
            output: output)
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .noticeBack))
        precondition(frame().hits.contains { $0.action == .select })
        print(
            "Notification review checks passed: clean rows, inline reading, independent drafts, correct reply destination, and inbox navigation"
        )
    }
}
