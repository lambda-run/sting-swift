import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRender
import StingRuntime

private struct RoutingFixture: ModelProvider {
    let text: String
    var fails = false
    func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            if !text.isEmpty { continuation.yield(.text(text)) }
            if fails {
                continuation.finish(throwing: WorkspaceError.invalid("offline"))
            } else {
                continuation.finish()
            }
        }
    }
}
private func routingReply(_ pool: RoundRobinModelProvider) async throws -> String {
    var value = ""
    for try await event in pool.stream([]) { if case .text(let text) = event { value += text } }
    return value
}
struct ConnectionRoutingTests {
    @Test func repeatedEmailsKeepTheirDistinctRoutes() {
        let original = ["chat:a", "chat:b", "api:c"].map {
            ConnectionTableRow(id: $0, provider: $0.hasPrefix("chat:") ? "ChatGPT" : "Other",
                account: "shared", model: "test", enabled: true)
        }
        let labeled = ConnectionTableRow.distinguishingAccounts(original)
        #expect(labeled.map(\.id) == original.map(\.id))
        #expect(labeled.map(\.account) == ["shared · Connection 1", "shared · Connection 2", "shared"])
    }

    @Test func vmProviderCardsKeepKeyActionsWideAndClearOfTheField() {
        for width in [340.0, 468.0, 670.0] {
            let card = VMProviderCardLayout(x: 228, y: 140, width: width)
            for rect in [card.keyHelp, card.field, card.save, card.remove, card.feedback] {
                #expect(rect.clipped(to: card.bounds) == rect)
            }
            #expect(card.editor.clipped(to: card.field) == card.editor)
            #expect(card.save.width >= 110)
            #expect(card.keyHelp.width >= 110)
            #expect(card.field.y + card.field.height < card.save.y)
            #expect(card.remove.x + card.remove.width < card.save.x)
            #expect(card.save.y + card.save.height < card.feedback.y)
        }
    }
    @Test func compactModelAccountsKeepProviderIconsAndRoleControlsVisible() throws {
        let width = 505.0, height = 650.0
        var list = DisplayList(width: width, height: height)
        ConnectionTableLayout.draw(rows: [], roundRobin: false, page: 0, width: width, height: height, into: &list)

        for brand in ConnectionBrand.allCases {
            let tile = try #require(list.hits.first { $0.value == "add:" + brand.rawValue })
            let logo = try #require(list.commands.compactMap { command -> Rect? in
                if case .imagePreview(let rect, let key, _) = command, key == brand.source { return rect }
                return nil
            }.first)
            let label = try #require(list.commands.compactMap { command -> Rect? in
                if case .centerText(let rect, let text, _, _, _) = command, text == brand.title { return rect }
                return nil
            }.first)
            #expect(logo.y + logo.height <= label.y)
            #expect(logo.clipped(to: tile.rect) == logo)
            #expect(label.clipped(to: tile.rect) == label)
        }
        for role in ConnectionRole.allCases {
            let control = try #require(list.hits.first { $0.value == "default:" + role.rawValue })
            #expect(control.rect.clipped(to: Rect(0, 0, width, height)) == control.rect)
        }
    }
    @Test func savedAPIAccountsShowTheProviderAboveTheAccountAndDescribeFailures() throws {
        let custom = ConnectionPreset.custom.routingName
        let morph = ConnectionPreset.apiAccountTitle(routingName: custom, baseURL: "https://api.morphllm.com/v1")
        #expect(morph == "Morph")
        #expect(ConnectionPreset.apiAccountTitle(routingName: custom, baseURL: "http://localhost:8317/v1") == "localhost:8317")
        #expect(ConnectionPreset.apiAccountTitle(routingName: custom, baseURL: "https://api.morphllm.com.example/v1")
            == "api.morphllm.com.example")
        let width = 740.0, height = 760.0
        var list = DisplayList(width: width, height: height)
        ConnectionTableLayout.draw(rows: [.init(id: "api:existing", provider: morph,
            account: "morphllm", model: "morph-kimik31", enabled: true, needsAttention: true)],
            roundRobin: false, page: 0, width: width, height: height, into: &list)
        let labels = list.commands.reduce(into: [String: Rect]()) { labels, command in
            if case .text(let rect, let text, _, _, _) = command { labels[text] = rect }
        }
        let provider = try #require(labels["Morph"])
        let account = try #require(labels["morphllm"])
        #expect(provider.x == account.x && provider.y < account.y)
        #expect(labels["Last request failed"] != nil)
        #expect(labels["Sign in to refresh"] == nil)
    }

    @Test func tableFooterFollowsAccountsAndKeepsStorageLabelsReadable() throws {
        for height in [700.0, 1100.0] {
            var list = DisplayList(width: 740, height: height)
            ConnectionTableLayout.draw(rows: [.init(id: "api:a", provider: "Claude",
                account: "Work", model: "Sonnet", enabled: true,
                allowance: .init(remaining: 25, limit: 100, label: "25% left", detail: "Monthly budget"))],
                roundRobin: true, page: 0, width: 740, height: height,
                credentialStorage: "Local JSON", into: &list)
            let storage = try #require(list.hits.first { $0.value == "credentials.localJSON" })
            let row = ConnectionTableGeometry(width: 740, height: height).row(0)
            #expect(storage.rect.y > row.y + row.height)
            #expect(storage.rect.y < row.y + row.height + 100)
            #expect(storage.rect.width >= 80)
            #expect(list.hits.contains { $0.value == "filter:attention" })
            #expect(list.commands.contains {
                if case .rounded(_, 2, let ink) = $0 { return ink == .success }
                return false
            })
        }
    }

    @Test func priorityFallsBackBeforeOutputAndStartsAtFirstAccountAgain() async throws {
        let pool = RoundRobinModelProvider(
            [
                RoutingFixture(text: "", fails: true), RoutingFixture(text: "second"),
            ], accountIDs: ["first", "second"], routing: .priority)
        #expect(try await routingReply(pool) == "second")
        #expect(try await routingReply(pool) == "second")
    }
    @Test func priorityNeverReplaysPartialOutput() async throws {
        let pool = RoundRobinModelProvider(
            [
                RoutingFixture(text: "partial", fails: true), RoutingFixture(text: "wrong"),
            ], routing: .priority)
        var output = ""
        do {
            for try await event in pool.stream([]) {
                if case .text(let value) = event { output += value }
            }
            Issue.record("Expected stream failure")
        } catch { #expect(output == "partial") }
    }
    @Test func autoAvoidsAnAccountAfterFailure() async throws {
        let pool = RoundRobinModelProvider(
            [
                RoutingFixture(text: "", fails: true), RoutingFixture(text: "healthy"),
            ], accountIDs: ["broken", "healthy"], routing: .auto)
        #expect(try await routingReply(pool) == "healthy")
        var firstAccount: String?
        for try await event in pool.stream([]) {
            if case .connectionUsage(let value) = event, firstAccount == nil {
                firstAccount = value.accountID
            }
        }
        #expect(firstAccount == "healthy")
    }
    @Test func changingThePreferredAccountRetriesAPreviouslyFailedSelection() async throws {
        let pool = RoundRobinModelProvider([RoutingFixture(text: "", fails: true), RoutingFixture(text: "fallback")],
            accountIDs: ["morph", "other"], routing: .auto)
        #expect(try await routingReply(pool) == "fallback")
        await pool.update([RoutingFixture(text: "other"), RoutingFixture(text: "restored")],
            accountIDs: ["other", "morph"], routing: .auto)
        await pool.update([RoutingFixture(text: "restored"), RoutingFixture(text: "other")],
            accountIDs: ["morph", "other"], routing: .auto)
        #expect(try await routingReply(pool) == "restored")
    }

    @Test func morphDefaultWinsOverLegacyLocalProviderAcrossReloadAndRemoval() throws {
        var saved = ConnectionVault.State()
        saved.routing = .auto
        var morph = ConnectionVault.Entry(name: "Custom", endpoint: .init(
            baseURL: "https://morph.example/v1", model: "original", style: .openAI))
        morph.accountID = "morph"
        saved.upsert(morph)
        saved.upsert(.init(name: LocalModel.route, endpoint: .init(
            baseURL: "https://local.example/api", model: "local", style: .chatJimmy)))
        let choice = ConnectionSelection(accountID: "api:morph", model: "morph-kimik31")
        saved.defaults = [ConnectionRole.general.rawValue: choice]
        for removeLocal in [false, true] {
            if removeLocal { saved.entries.removeAll { $0.name == LocalModel.route } }
            let restored = try JSONDecoder().decode(ConnectionVault.State.self, from: JSONEncoder().encode(saved))
            let model = try #require(restored.generalModel(enabledChatIDs: []))
            #expect(model.selection == choice && model.provider == "Custom")
            #expect(model.requestProvider == ConnectionRole.general.routingID)
            let credentials = restored.entries.reversed().map {
                ModelConnectionCredential(baseURL: $0.baseURL, model: $0.model, style: $0.style, key: "",
                    accountID: "api:" + $0.id)
            }
            let first = try #require(restored.credentials(for: .general, from: credentials,
                general: model.selection, routing: .auto).first)
            #expect(first.accountID == choice.accountID && first.model == choice.model && first.style == .openAI)

        }
        saved.entries[0].enabled = false
        #expect(saved.generalModel(enabledChatIDs: []) == nil)
    }

    @Test func emptyPoolDisconnectsNamedModelBeforeAcceptingMessages() async throws {
        let engine = try WorkspaceEngine()
        await engine.configureModel(id: LocalModel.route, provider: RoutingFixture(text: "old"))
        try await engine.configureConnectionPool(id: LocalModel.route, credentials: [])
        let root = try #require(await engine.snapshot().primaryWorkspace)
        await #expect(throws: WorkspaceError.self) {
            try await engine.send(.send(parentID: root.id, text: "hello", providerID: LocalModel.route))
        }
    }

    @Test func localWireFormatUsesCustomHostAndPort() throws {
        let endpoint = ProxyEndpoint(baseURL: "http://localhost:8042/api", model: "custom",
            style: .chatJimmy, apiKey: "unused")
        let request = try endpoint.request("chat")
        #expect(request.url?.absoluteString == "http://localhost:8042/api/chat")
        #expect(request.value(forHTTPHeaderField: "Origin") == "http://localhost:8042")
        #expect(request.value(forHTTPHeaderField: "Referer") == "http://localhost:8042/")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test func preferencesRoundTripAndLegacyStateStillDecodes() throws {
        var state = ConnectionVault.State()
        state.routing = .auto
        state.accountOrder = ["chat:a", "api:b"]
        state.defaults = ["general": .init(accountID: "api:b", model: "model")]
        #expect(
            try JSONDecoder().decode(ConnectionVault.State.self, from: JSONEncoder().encode(state))
                == state)
        let legacy = Data(#"{"entries":[],"selected":"none","roundRobin":true}"#.utf8)
        let decoded = try JSONDecoder().decode(ConnectionVault.State.self, from: legacy)
        #expect(decoded.roundRobin == true && decoded.routing == nil && decoded.defaults == nil)
    }
    @Test func screenHasRealControlsAndDoesNotInventQuota() {
        for width in [600.0, 740.0, 1024.0] {
            var list = DisplayList(width: width, height: 780)
            ConnectionTableLayout.draw(
                rows: [
                    .init(
                        id: "api:1", provider: "Claude", account: "Work", model: "Sonnet",
                        enabled: true)
                ],
                roundRobin: false, page: 0, width: width, height: 780, routing: .priority,
                into: &list)
            #expect(list.hits.contains { $0.value == "add:openRouter" })
            #expect(list.hits.contains { $0.value == "drag:api:1" })
            #expect(list.hits.contains { $0.value == "default:vision" })
            #expect(
                !list.hits.contains { $0.value == "credentials.storage" || $0.value == "morph" })
            #expect(list.hits.allSatisfy { $0.rect.x >= 0 && $0.rect.x + $0.rect.width <= width })
            #expect(
                list.commands.contains {
                    if case .text(_, let text, _, _, _) = $0 { return text == "Not reported" }
                    return false
                })
        }
    }
    @Test func brandsUseThePreparedImagePipeline() {
        for brand in ConnectionBrand.allCases {
            var list = DisplayList(width: 40, height: 40)
            brand.draw(in: Rect(0, 0, 24, 24), into: &list)
            #expect(
                list.commands.contains {
                    if case .imagePreview(_, let source, false) = $0 {
                        return SVGPreviewSource.decode(source) != nil
                    }
                    return false
                })
        }
    }
}

private actor VisionRequests {
    var ordinary = 0
    var vision = 0
    func record(_ isVision: Bool) { if isVision { vision += 1 } else { ordinary += 1 } }
}
private struct VisionFixture: ModelProvider {
    let recorder: VisionRequests
    let isVision: Bool
    func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await recorder.record(isVision)
                continuation.yield(.text("done"))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
extension ConnectionRoutingTests {
    @Test func imageHistoryUsesVisionOverrideWhileTextUsesGeneralModel() async throws {
        let recorder = VisionRequests()
        let general = VisionFixture(recorder: recorder, isVision: false)
        let vision = VisionFixture(recorder: recorder, isVision: true)
        let image = ModelImage(mediaType: "image/png", data: Data([1, 2, 3]), path: "image.png")
        let registry = ActionRegistry()
        let context = ActionContext(workspaceID: "fixture", origin: .model)
        let agent = Agent(id: context.workspaceID)
        try await agent.run(
            messages: [.init(role: .user, content: "hello")], model: general,
            visionModel: vision, registry: registry, context: context, emit: { _ in })
        let result = ActionResult(callID: "image", content: .object(["image": image.value]))
        try await agent.run(
            messages: [.init(role: .tool, toolResults: [result])], model: general,
            visionModel: vision, registry: registry, context: context, emit: { _ in })
        #expect(await recorder.ordinary == 1)
        #expect(await recorder.vision == 1)
    }
}
