import OneShotUIAppKit
import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingProviders
import StingRender

@MainActor private final class DelayedConnections {
    struct Load {
        let account: Bool
        let endpoint: ProxyEndpoint
        let continuation: CheckedContinuation<[String], Error>
    }
    struct Commit {
        let account: Bool
        let preset: ConnectionPreset
        let endpoint: ProxyEndpoint
        let continuation: CheckedContinuation<Void, Error>
    }
    var loads: [Load] = []
    var commits: [Commit] = []
    var signIns: [CheckedContinuation<Void, Error>] = []
    var progress: (@Sendable (String) async -> Void)?
    var finishedLoads = 0
    var finishedCommits = 0
    var finishedSignIns = 0
    var consoleOpens = 0
    var operations: ConnectionOperations {
        ConnectionOperations(
            catalog: { [self] account, endpoint, _ in
                defer { finishedLoads += 1 }
                // Deliberately ignore cancellation until resumed. The UI must reject
                // an obsolete response even when a transport finishes late.
                return try await withCheckedThrowingContinuation {
                    loads.append(Load(account: account, endpoint: endpoint, continuation: $0))
                }
            },
            connect: { [self] account, preset, endpoint in
                defer { finishedCommits += 1 }
                try await withCheckedThrowingContinuation {
                    commits.append(
                        Commit(
                            account: account, preset: preset, endpoint: endpoint, continuation: $0))
                }
            },
            signIn: { [self] _, progress in
                self.progress = progress
                defer { finishedSignIns += 1 }
                try await withCheckedThrowingContinuation { signIns.append($0) }
            }, openConsole: { [self] in consoleOpens += 1 })
    }
}

@MainActor enum FeedbackSurfaceChecks {
    private static func text(_ list: DisplayList) -> [String] {
        list.commands.compactMap { command in
            switch command {
            case .text(_, let text, _, _, _), .centerText(_, let text, _, _, _),
                .rightText(_, let text, _, _, _):
                text
            default: nil
            }
        }
    }
    private static func has(_ value: String, in controller: SurfaceWindowController) -> Bool {
        text(PreviewSurfaces.frame(controller)).contains(value)
    }
    private static func field(_ name: String, in controller: ConnectionController) -> NSTextField {
        controller.surface.subviews.compactMap { $0 as? NSTextField }.first {
            $0.accessibilityLabel() == name
        }!
    }
    private static func type(
        _ value: String, into name: String, in controller: ConnectionController
    ) {
        let field = field(name, in: controller)
        field.stringValue = value
        controller.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
    }
    private static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw WorkspaceError.invalid("Native feedback fixture did not reach the expected state")
    }
    private static func action(_ action: HitAction, in controller: ConnectionController) {
        controller.handle(HitRegion(Rect(0, 0, 1, 1), action))
    }
    static func run(
        store: WorkspaceStore, notifications: NotificationController, output: URL, device: MTLDevice
    ) async throws {
        let table = try ConnectionController(store: store)
        _ = PreviewSurfaces.frame(table)
        var usageNode = ResourceNode(
            title: "Fixture usage", content: .message(role: .assistant, body: "OK"))
        usageNode.connectionUsage = [
            .init(
                requestID: "1", accountID: "chat:personal", inputTokens: 120000,
                outputTokens: 35000, seconds: 310),
            .init(
                requestID: "2", accountID: "chat:work", inputTokens: 99000, outputTokens: 50000,
                seconds: 345),
            .init(
                requestID: "3", accountID: "api:work", inputTokens: 55000, outputTokens: 20000,
                seconds: 250),
            .init(
                requestID: "4", accountID: "api:personal", inputTokens: 12000, outputTokens: 4000,
                seconds: 80),
        ]
        var tableList = DisplayList(width: 715, height: 660)
        tableList.fill(Rect(0, 0, 715, 660), .panel)
        ConnectionTableLayout.draw(
            rows: [
                .init(
                    id: "chat:personal", provider: "ChatGPT", account: "personal@example.invalid",
                    model: "gpt-fixture", enabled: true),
                .init(
                    id: "chat:work", provider: "ChatGPT", account: "work@example.invalid",
                    model: "gpt-fixture", enabled: true),
                .init(
                    id: "api:work", provider: "Claude", account: "Work", model: "claude-fixture",
                    enabled: true),
                .init(
                    id: "api:personal", provider: "Claude", account: "Personal",
                    model: "claude-fixture", enabled: false),
            ], roundRobin: true, page: 0, width: 715, height: 660,
            usage: .init(snapshot: .init(nodes: [usageNode])), into: &tableList)
        try PreviewSurfaces.export(
            tableList, from: table.surface, name: "connections-account-table-light", theme: .light,
            device: device, output: output)
        table.close()
        let network = DelayedConnections()
        let controller = try ConnectionController(
            store: store, operations: network.operations, showsAccounts: false)
        defer { controller.close() }
        _ = PreviewSurfaces.frame(controller)
        precondition(
            !PreviewSurfaces.frame(controller).hits.contains { $0.action == .use },
            "A missing model must not expose Use connection")
        action(.load, in: controller)
        action(.load, in: controller)
        try await wait { network.loads.count == 1 }
        precondition(
            has("Loading…", in: controller)
                && !PreviewSurfaces.frame(controller).hits.contains { $0.action == .load })
        type("typed-model", into: "Model ID", in: controller)
        try PreviewSurfaces.export(
            controller, name: "connections-loading-light", theme: .light, device: device,
            output: output)
        type("https://second.example.invalid/v1", into: "Base URL", in: controller)
        action(.load, in: controller)
        try await wait { network.loads.count == 2 }
        network.loads[0].continuation.resume(returning: ["obsolete-model"])
        try await wait { network.finishedLoads == 1 }
        precondition(
            has("Loading…", in: controller), "An old response must not finish the newer request")
        precondition(!text(PreviewSurfaces.frame(controller)).contains("1 model available"))
        let models = (0..<12).map { String(format: "model-%02d", $0) }
        network.loads[1].continuation.resume(returning: models)
        try await wait { has("12 models available", in: controller) }
        precondition(
            field("Model ID", in: controller).stringValue == "typed-model",
            "Catalogue loading must preserve a typed model ID")
        precondition(network.loads[1].endpoint.baseURL == "https://second.example.invalid/v1")
        try PreviewSurfaces.export(
            controller, name: "connections-loaded-light", theme: .light, device: device,
            output: output)
        let menu = PreviewSurfaces.frame(controller).hits.first { $0.action == .models }!
        controller.handle(menu)
        let panel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        func key(_ code: UInt16, _ characters: String) -> NSEvent {
            NativeCheckSupport.key(code, windowNumber: panel.windowNumber,
                characters: characters, ignoringModifiers: characters)
        }
        for _ in 0..<10 { panel.keyDown(with: key(125, "\u{f701}")) }
        panel.keyDown(with: key(36, "\r"))
        precondition(
            field("Model ID", in: controller).stringValue == "model-10",
            "The picker must reach models beyond the former six-item limit")
        action(.load, in: controller)
        try await wait { network.loads.count == 3 }
        action(.cancel, in: controller)
        network.loads[2].continuation.resume(returning: ["cancelled-result"])
        try await wait { network.finishedLoads == 3 }
        precondition(
            has("Request cancelled", in: controller)
                && field("Model ID", in: controller).stringValue == "model-10")
        type("not a URL", into: "Base URL", in: controller)
        controller.controlTextDidEndEditing(
            Notification(
                name: NSControl.textDidEndEditingNotification,
                object: field("Base URL", in: controller)))
        precondition(has("Connection error", in: controller))
        action(.load, in: controller)
        precondition(network.loads.count == 3, "Invalid endpoints must not make requests")
        try PreviewSurfaces.export(
            controller, name: "connections-validation-light", theme: .light, device: device,
            output: output)
        type("https://fixture.example.invalid/v1", into: "Base URL", in: controller)
        type("fixture-private-key", into: "API or proxy key", in: controller)
        let secret = field("API or proxy key", in: controller).delegate as! NativeSecretInput
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .toggleSecret, "connection.key"))
        precondition(secret.revealed && secret.visible.stringValue == "fixture-private-key")
        precondition(
            !text(PreviewSurfaces.frame(controller)).contains("fixture-private-key"),
            "Key text must stay in the native editor")
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .toggleSecret, "connection.key"))
        precondition(!secret.revealed && secret.visible.stringValue.isEmpty)
        action(.load, in: controller)
        try await wait { network.loads.count == 4 }
        network.loads[3].continuation.resume(
            throwing: WorkspaceError.invalid(
                "Rejected fixture-private-key; check the endpoint and retry."))
        try await wait { has("Connection error", in: controller) }
        precondition(
            !text(PreviewSurfaces.frame(controller)).joined().contains("fixture-private-key"),
            "Provider errors must not print the entered key")
        controller.surface.draw()
        let accessibility = (controller.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        let feedback = accessibility.first { $0.accessibilityLabel() == "Connection status" }!
        precondition(feedback.accessibilityRole() == .staticText)
        let spoken = feedback.accessibilityValue() as? String ?? ""
        precondition(
            spoken.contains("Connection error")
                && !spoken.contains("fixture-private-key"),
            "Assistive feedback must contain the redacted recovery detail")
        try PreviewSurfaces.export(
            controller, name: "connections-error-light", theme: .light, device: device,
            output: output)
        action(.load, in: controller)
        try await wait { network.loads.count == 5 }
        controller.close()
        network.loads[4].continuation.resume(returning: ["late-after-close"])
        try await wait { network.finishedLoads == 5 }
        precondition(field("Model ID", in: controller).stringValue == "model-10")
        precondition(field("API or proxy key", in: controller).stringValue.isEmpty)
        let commitController = try ConnectionController(
            store: store, operations: network.operations, showsAccounts: false)
        defer { commitController.close() }
        type("submitted-model", into: "Model ID", in: commitController)
        type("submitted-key", into: "API or proxy key", in: commitController)
        action(.use, in: commitController)
        action(.use, in: commitController)
        try await wait { network.commits.count == 1 }
        _ = PreviewSurfaces.frame(commitController)
        precondition(!field("Model ID", in: commitController).isEditable)
        precondition(has("Connecting…", in: commitController))
        commitController.close()
        network.commits[0].continuation.resume()
        try await wait { network.finishedCommits == 1 }
        precondition(
            network.commits[0].endpoint.model == "submitted-model"
                && network.commits[0].endpoint.apiKey == "submitted-key")
        precondition(field("API or proxy key", in: commitController).stringValue.isEmpty)
        let auth = try ConnectionController(
            store: store, operations: network.operations, showsAccounts: false)
        defer { auth.close() }
        type("old-api-model", into: "Model ID", in: auth)
        action(.signin, in: auth)
        try await wait { network.signIns.count == 1 }
        await network.progress?("Complete sign-in in your browser.")
        store.chatGPTEmail = "fixture@example.invalid"
        network.signIns[0].resume()
        try await wait { network.loads.count == 6 }
        precondition(network.loads[5].account)
        network.loads[5].continuation.resume(returning: [])
        try await wait { has("Sign-in saved", in: auth) }
        precondition(
            field("Model ID", in: auth).stringValue.isEmpty,
            "Account sign-in must not reuse a model from the API form")
        _ = PreviewSurfaces.frame(auth)
        precondition(
            PreviewSurfaces.frame(auth).hits.contains { $0.action == .chatGPTUsage },
            "A saved ChatGPT connection must offer Manage usage")
        precondition(
            field("Base URL", in: auth).isHidden && field("API or proxy key", in: auth).isHidden)
        precondition(!PreviewSurfaces.frame(auth).hits.contains { $0.action == .protocol })
        try PreviewSurfaces.export(
            auth, name: "connections-account-light", theme: .light, device: device, output: output)
        action(.load, in: auth)
        try await wait { network.loads.count == 7 }
        precondition(network.loads[6].account)
        network.loads[6].continuation.resume(returning: [])
        try await wait { has("No models returned", in: auth) }
        action(.signin, in: auth)
        try await wait { network.signIns.count == 2 }
        action(.cancel, in: auth)
        await network.progress?("An obsolete browser update")
        network.signIns[1].resume()
        try await wait { network.finishedSignIns == 2 }
        precondition(
            has("Request cancelled", in: auth)
                && !text(PreviewSurfaces.frame(auth)).contains("An obsolete browser update"))
        let restored = try ConnectionController(
            store: store, operations: network.operations, showsAccounts: false)
        defer { restored.close() }
        precondition(
            PreviewSurfaces.frame(restored).hits.contains { $0.action == .claude },
            "Connect Claude must stay visible when ChatGPT is signed in")
        action(.claude, in: restored)
        precondition(
            network.consoleOpens == 1
                && field("API or proxy key", in: restored).placeholderString
                    == "Paste your Claude API key"
        )
        restored.showWindow(nil)
        try await wait { restored.window?.isVisible == true }
        restored.handle(HitRegion(Rect(0, 0, 1, 1), .toggleSecret, "connection.key"))
        let revealedKey = field("API or proxy key", in: restored).delegate as! NativeSecretInput
        precondition(revealedKey.revealed)
        action(.claude, in: restored)
        precondition(
            revealedKey.visible.currentEditor() != nil,
            "Connect Claude must focus the active revealed key editor")
        type("api-only-model", into: "Model ID", in: restored)
        restored.handle(PreviewSurfaces.frame(restored).hits.first { $0.action == .connection }!)
        let sourcePanel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        for _ in 0..<20 {
            sourcePanel.keyDown(
                with: NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: sourcePanel.windowNumber, context: nil, characters: "\u{f700}",
                    charactersIgnoringModifiers: "\u{f700}", isARepeat: false, keyCode: 126)!)
        }
        sourcePanel.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: sourcePanel.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        precondition(
            field("Model ID", in: restored).stringValue == store.savedChatGPTModel,
            "Switching to an account must restore its model rather than retain an API model")
        var testRequests: [(String, CheckedContinuation<String, Error>)] = []
        var testOperations = network.operations
        testOperations.testChatGPT = { model in
            try await withCheckedThrowingContinuation { testRequests.append((model, $0)) }
        }
        let probe = try ConnectionController(
            store: store, operations: testOperations, showsAccounts: false)
        defer { probe.close() }
        type("gpt-6.1-sol", into: "Model ID", in: probe)
        precondition(
            text(PreviewSurfaces.frame(probe)).contains("ChatGPT · fixture@example.invalid"),
            "Connections must identify the signed-in account")
        action(.testConnection, in: probe)
        action(.testConnection, in: probe)
        try await wait { testRequests.count == 1 }
        _ = PreviewSurfaces.frame(probe)
        precondition(!field("Model ID", in: probe).isEditable && testRequests[0].0 == "gpt-6.1-sol")
        testRequests[0].1.resume(
            throwing: ModelRequestFailure(
                message: "Fixture quota", code: ModelRequestFailure.chatGPTUsageLimitCode,
                httpStatus: 200))
        try await wait { has("ChatGPT test blocked", in: probe) }
        precondition(
            text(PreviewSurfaces.frame(probe)).joined().contains(ModelRequestFailure.chatGPTUsageLimitCode))
        try PreviewSurfaces.export(
            probe, name: "connections-direct-test-light", theme: .light, device: device,
            output: output)
        action(.testConnection, in: probe)
        try await wait { testRequests.count == 2 }
        action(.cancel, in: probe)
        testRequests[1].1.resume(returning: "Late success")
        try await Task.sleep(for: .milliseconds(20))
        precondition(
            has("Request cancelled", in: probe),
            "A cancelled connection test cannot paint a stale success")
        var apiRequests: [(ProxyEndpoint, CheckedContinuation<String, Error>)] = []
        testOperations.testAPI = { endpoint in
            try await withCheckedThrowingContinuation { apiRequests.append((endpoint, $0)) }
        }
        let claude = try ConnectionController(
            store: store, operations: testOperations, showsAccounts: false)
        defer { claude.close() }
        action(.claude, in: claude)
        type("claude-fixture", into: "Model ID", in: claude)
        type("fixture-claude-key", into: "API or proxy key", in: claude)
        action(.testConnection, in: claude)
        action(.testConnection, in: claude)
        try await wait { apiRequests.count == 1 }
        precondition(
            apiRequests[0].0.style == .anthropic && apiRequests[0].0.model == "claude-fixture")
        precondition(
            apiRequests[0].0.baseURL == "https://api.anthropic.com/v1"
                && apiRequests[0].0.apiKey == "fixture-claude-key")
        apiRequests[0].1.resume(returning: "claude-fixture replied: OK")
        try await wait { has("Connection works", in: claude) }
        precondition(network.commits.count == 1, "Testing must not save or switch connections")
        let testHit = PreviewSurfaces.frame(claude).hits.first { $0.action == .testConnection }!
        let feedbackHit = PreviewSurfaces.frame(claude).hits.first { $0.action == .feedbackStatus }!
        precondition(
            testHit.rect.y >= feedbackHit.rect.y + feedbackHit.rect.height,
            "The test button must not overlap status feedback")
        action(.testConnection, in: claude)
        try await wait { apiRequests.count == 2 }
        apiRequests[1].1.resume(throwing: WorkspaceError.invalid("Rejected fixture-claude-key"))
        try await wait { has("Connection error", in: claude) }
        precondition(!text(PreviewSurfaces.frame(claude)).joined().contains("fixture-claude-key"))
        action(.testConnection, in: claude)
        try await wait { apiRequests.count == 3 }
        action(.cancel, in: claude)
        apiRequests[2].1.resume(returning: "Late API success")
        try await Task.sleep(for: .milliseconds(20))
        precondition(has("Request cancelled", in: claude))
        try PreviewSurfaces.export(
            claude, name: "connections-claude-tested-light", theme: .light, device: device,
            output: output)
        let consoleOpens = network.consoleOpens
        action(.claude, in: claude)
        try await wait { network.commits.count == 2 }
        precondition(
            network.consoleOpens == consoleOpens,
            "An entered key must be used directly without opening a browser or resetting the form")
        precondition(
            network.commits[1].endpoint.apiKey == "fixture-claude-key"
                && network.commits[1].endpoint.model == "claude-fixture")
        precondition(!network.commits[1].account && network.commits[1].preset == .claude)
        network.commits[1].continuation.resume()
        try await wait { network.finishedCommits == 2 }
        precondition(
            apiRequests.count == 3,
            "Connect Claude must save the connection, not silently run another test")
        try PreviewSurfaces.export(
            claude, name: "connections-claude-connect-light", theme: .light, device: device,
            output: output)
        let entryNetwork = DelayedConnections()
        let entry = try ConnectionController(
            store: store, operations: entryNetwork.operations, showsAccounts: false)
        defer { entry.close() }
        action(.claude, in: entry)
        precondition(entryNetwork.consoleOpens == 1)
        type("existing-claude-key", into: "API or proxy key", in: entry)
        let handled = entry.control(
            field("API or proxy key", in: entry), textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertNewline(_:)))
        precondition(handled)
        try await wait { entryNetwork.loads.count == 1 }
        precondition(
            !entryNetwork.loads[0].account && entryNetwork.loads[0].endpoint.style == .anthropic
                && entryNetwork.loads[0].endpoint.apiKey == "existing-claude-key")
        entryNetwork.loads[0].continuation.resume(returning: ["claude-fixture"])
        try await wait { has("1 model available", in: entry) }
        entry.handle(PreviewSurfaces.frame(entry).hits.first { $0.action == .authentication }!)
        let credentialPanel = NSApp.windows.first { $0 is NSPanel && $0.isVisible }!
        credentialPanel.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: credentialPanel.windowNumber, context: nil, characters: "\u{f701}",
                charactersIgnoringModifiers: "\u{f701}", isARepeat: false, keyCode: 125)!)
        credentialPanel.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: credentialPanel.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        precondition(
            field("Bearer token", in: entry).stringValue.isEmpty,
            "Switching credential type clears the previous secret")
        type("fixture-exchanged-access-token", into: "Bearer token", in: entry)
        let opensBeforeToken = entryNetwork.consoleOpens
        action(.load, in: entry)
        try await wait { entryNetwork.loads.count == 2 }
        precondition(entryNetwork.loads[1].endpoint.authentication == .bearerToken)
        let bearerRequest = try entryNetwork.loads[1].endpoint.request("messages")
        precondition(bearerRequest.value(forHTTPHeaderField: "x-api-key") == nil)
        entryNetwork.loads[1].continuation.resume(returning: ["claude-fixture"])
        try await wait { has("1 model available", in: entry) }
        precondition(
            entryNetwork.consoleOpens == opensBeforeToken,
            "Manual tokens do not open provider sign-in")
        try PreviewSurfaces.export(
            entry, name: "connections-claude-bearer-light", theme: .light, device: device,
            output: output)
        store.chatGPTEmail = nil
        try notificationChecks(
            store: store, controller: notifications, output: output, device: device)
        print(
            "Feedback native checks passed: captured requests, duplicate prevention, stale/cancelled/closed loads, typed-model preservation, full keyboard picker, validation, key redaction, commit completion and account recovery"
        )
    }
    private static func notificationChecks(
        store: WorkspaceStore, controller: NotificationController, output: URL, device: MTLDevice
    ) throws {
        store.dismissNotices(Set(store.inbox.notices.map(\.id)))
        precondition(has("You’re all caught up", in: controller))
        for index in 0..<10 {
            store.recordNotice(
                kind: index.isMultiple(of: 2) ? .finished : .error,
                title: "Fixture update \(index)", detail: "A readable update with a stable target.")
        }
        var list = PreviewSurfaces.frame(controller)
        let viewport = list.commands.compactMap {
            if case .clip(let rect) = $0 { return rect }
            return nil
        }.first!
        let rows = list.hits.filter { $0.action == .select }
        for (index, row) in rows.enumerated() {
            precondition(row.accessibility.label?.contains("Fixture update") == true)
            precondition(
                row.rect.y >= viewport.y
                    && row.rect.y + row.rect.height <= viewport.y + viewport.height)
            for other in rows.dropFirst(index + 1) {
                let overlap = row.rect.clipped(to: other.rect)
                precondition(
                    overlap.width * overlap.height < 0.001,
                    "Inserted notification rows must not overlap")
            }
        }
        precondition(
            rows.contains { $0.accessibility.label?.contains("Failed") == true }
                && rows.contains { $0.accessibility.label?.contains("Finished") == true })
        controller.handle(list.hits.first { $0.action == .readAll }!)
        precondition(
            store.unreadCount == 0 && !PreviewSurfaces.frame(controller).hits.contains { $0.action == .readAll })
        let dismissed = list.hits.first { $0.action == .dismiss }!
        precondition(dismissed.accessibility.label?.hasPrefix("Dismiss Fixture update") == true)
        controller.handle(dismissed)
        precondition(!store.inbox.notices.contains { $0.id == dismissed.value })
        controller.scroll(10_000)
        list = PreviewSurfaces.frame(controller)
        for hit in list.hits where hit.action == .select || hit.action == .dismiss {
            precondition(
                hit.rect.y >= viewport.y
                    && hit.rect.y + hit.rect.height <= viewport.y + viewport.height)
        }
        try PreviewSurfaces.export(
            controller, name: "notifications-reviewed-light", theme: .light, device: device,
            output: output)
        store.dismissNotices(Set(store.inbox.notices.map(\.id)))
        precondition(
            !PreviewSurfaces.frame(controller).hits.contains { $0.action == .select || $0.action == .dismiss })
        for index in 0..<16 {
            store.recordNotice(
                kind: .finished, title: "Motion fixture \(index)", detail: "Batch dismissal spacing"
            )
        }
        controller.scroll(-10_000)
        _ = PreviewSurfaces.frame(controller)
        let notices = store.inbox.notices
        store.dismissNotices(
            Set(
                notices.enumerated().filter { $0.offset != 0 && $0.offset != 12 && $0.offset != 15 }
                    .map { $0.element.id }))
        let start = CACurrentMediaTime()
        for tick in 0...90 {
            controller.motion.beginFrame(at: start + Double(tick) / 60)
            var animated = DisplayList(
                width: controller.surface.bounds.width, height: controller.surface.bounds.height)
            controller.render(&animated, width: animated.width, height: animated.height)
            controller.motion.endFrame()
            let rows = animated.hits.filter { $0.action == .select }
            for (index, row) in rows.enumerated() {
                for other in rows.dropFirst(index + 1) {
                    let overlap = row.rect.clipped(to: other.rect)
                    precondition(
                        overlap.width * overlap.height < 0.001,
                        "Batch dismissal motion must keep rows and targets separate")
                }
            }
        }
        precondition(
            !controller.motion.isAnimating, "Dismissal springs must settle without idle redraws")
        controller.motion.reset()
        store.dismissNotices(Set(store.inbox.notices.map(\.id)))
    }
}
