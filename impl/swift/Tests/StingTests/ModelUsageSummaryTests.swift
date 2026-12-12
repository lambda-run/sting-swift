import Foundation
import Testing
import StingProtocol
import StingRender

struct ModelUsageSummaryTests {
    @Test func localModelShowsOnlyItsDisplayName() {
        let usage = ModelUsageSummary(provider: LocalModel.route, snapshot: .init(), model: "llama3.1-8B")
        #expect(usage.displayName == "LocalModel")
        for label in [usage.footerLabel(width: 380), usage.accessibilityLabel] {
            #expect(label.contains("LocalModel"))
            #expect(!label.contains("llama3.1-8B") && !label.contains("ChatJimmy"))
        }
    }
    @Test func generalRouteShowsLocalModelDuringItsAttemptAndMorphAfterSwitch() {
        let route = ConnectionRole.general.routingID
        var node = reply("reply", provider: route, status: .running)
        node.connectionUsage = [.init(requestID: "local-request", accountID: "api:local",
            seconds: 1, modelID: "local-backend")]
        func summary(_ node: ResourceNode) -> ModelUsageSummary {
            .init(provider: route, snapshot: .init(nodes: [node]), model: "morph-kimik31",
                localAccounts: ["api:local"])
        }
        #expect(summary(node).displayName == LocalModel.title)
        node.status = .failed
        #expect(summary(node).displayName == "morph-kimik31")
        #expect(summary(node).status == .unknown)
    }
    @Test func activeChatDoesNotBorrowAnotherChatsModelOrUsage() {
        let provider = "sting.default.general"
        let chat = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let otherChat = ResourceNode(id: "other", title: "Other", content: .conversation)
        var current = reply("current", provider: provider, tokens: 100, status: .running, time: 1)
        current.parentID = chat.id
        current.connectionUsage = [.init(requestID: "current-request", accountID: "a", seconds: 1, modelID: "morph-kimik31")]
        var other = reply("other-reply", provider: provider, tokens: 900, status: .running, time: 2)
        other.parentID = otherChat.id
        other.connectionUsage = [.init(requestID: "other-request", accountID: "b", seconds: 1, modelID: "gpt-6.1-sol")]
        let snapshot = WorkspaceSnapshot(nodes: [chat, current, otherChat, other])
        let usage = ModelUsageSummary(provider: provider, snapshot: snapshot, model: "morph-kimik31", resourceID: current.id)
        #expect(usage.displayName == "morph-kimik31" && usage.tokens == 100)
        #expect(usage.status == .responding && usage.isChatScoped)
        #expect(usage.accessibilityLabel.contains("100 tokens recorded in this chat"))
    }

    @Test func fallbackIsExplicitWithoutPretendingTheSelectedModelChanged() {
        var node = reply("reply", provider: "sting.default.general", status: .running)
        node.connectionUsage = [
            .init(requestID: "failed", accountID: "a", seconds: 3, failed: true, modelID: "morph-kimik31"),
            .init(requestID: "working", accountID: "b", seconds: 1, modelID: "gpt-6.1-sol"),
        ]
        let usage = ModelUsageSummary(provider: "sting.default.general", snapshot: .init(nodes: [node]), model: "morph-kimik31")
        #expect(usage.displayName == "gpt-6.1-sol")
        #expect(usage.selectedModel == "morph-kimik31" && usage.fallbackFrom == "morph-kimik31")
        #expect(usage.footerLabel(width: 380).contains("gpt-6.1-sol (fallback)"))
        #expect(usage.accessibilityLabel.contains("Fallback from morph-kimik31 after a failed request"))
    }

    @Test func footerKeepsModelNameInsteadOfInternalRoutingIDAtEveryWidth() {
        let usage = ModelUsageSummary(provider: "sting.default.general", snapshot: .init(),
            model: "morph-kimik31")
        for width in [120.0, 220, 380, 1000] {
            let label = usage.footerLabel(width: width)
            #expect(label.contains("morph-kimik31"))
            #expect(!label.contains("sting.default.general"))
        }
        #expect(usage.accessibilityLabel.contains("morph-kimik31"))
    }

    @Test func runningReplyShowsRecordedModelAndIdleShowsNextSelectedModel() {
        var node = reply("reply", provider: "sting.default.general", status: .running)
        node.connectionUsage = [.init(requestID: "r", accountID: "a", seconds: 1, modelID: "actual-fallback-model")]
        let running = ModelUsageSummary(provider: "sting.default.general",
            snapshot: .init(nodes: [node]), model: "selected-model")
        #expect(running.displayName == "actual-fallback-model")
        node.status = .complete
        let idle = ModelUsageSummary(provider: "sting.default.general",
            snapshot: .init(nodes: [node]), model: "next-model")
        #expect(idle.displayName == "next-model")
        let historical = ModelUsageSummary(provider: "sting.default.general", snapshot: .init(nodes: [node]))
        #expect(historical.displayName == "actual-fallback-model")
    }
    private func reply(
        _ id: String, provider: String = BuiltinProvider.chatGPTPlan.rawValue, tokens: Int? = nil,
        status: NodeStatus = .complete, time: TimeInterval = 1
    ) -> ResourceNode {
        var node = ResourceNode(
            id: id, title: provider, content: .message(role: .assistant, body: "Reply"),
            status: status)
        node.metrics.tokens = tokens
        node.updatedAt = Date(timeIntervalSince1970: time)
        return node
    }
    @Test func countsOnlyProviderRepliesAndRetainsIdentityAfterRename() throws {
        var renamed = reply("renamed", tokens: 20)
        renamed.modelProviderID = BuiltinProvider.chatGPTPlan.rawValue
        renamed.title = "My renamed reply"
        var aggregate = ResourceNode(id: "workspace", title: "Workspace", content: .workspace)
        aggregate.metrics.tokens = 999
        let nodes = [
            reply("a", tokens: 100), renamed, reply("other", provider: "Other", tokens: 800),
            aggregate,
        ]
        let wire = try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: nodes))
        let snapshot = try WireCodec.decoder().decode(WorkspaceSnapshot.self, from: wire)
        let usage = ModelUsageSummary(
            provider: BuiltinProvider.chatGPTPlan.rawValue, snapshot: snapshot)
        #expect(usage.tokens == 120 && usage.status == .replied)
        #expect(usage.accessibilityLabel.contains("120 tokens recorded in this workspace"))
    }
    @Test func generationRateExcludesInputAndCountsRequestsOnce() {
        var first = reply("first", tokens: 100_100)
        first.connectionUsage = [ConnectionUsage(requestID: "r", accountID: "a",
            inputTokens: 100_000, outputTokens: 100, seconds: 2)]
        var duplicate = reply("duplicate")
        duplicate.connectionUsage = first.connectionUsage
        let usage = ModelUsageSummary(provider: BuiltinProvider.chatGPTPlan.rawValue,
            snapshot: WorkspaceSnapshot(nodes: [first, duplicate]))
        #expect(usage.outputRate == 50)
        #expect(usage.label.contains("50.0 avg output tok/s per request"))
        #expect(usage.burnRate == 50_050)
        let compact = usage.footerLabel(width: 380)
        #expect(compact.contains("50.0 avg output tok/s per request"))
        #expect(!compact.contains("50050") && !compact.contains("50,050"))
    }
    @Test func footerWeightsDecodeSpeedByGenerationTimeAcrossReplies() {
        var first = reply("first", provider: LocalModel.route)
        first.connectionUsage = [.init(requestID: "a", accountID: "local", outputTokens: 100, seconds: 1, decodeRate: 10_000)]
        var second = reply("second", provider: LocalModel.route)
        second.connectionUsage = [.init(requestID: "b", accountID: "local", outputTokens: 400, seconds: 3, decodeRate: 20_000)]
        let usage = ModelUsageSummary(provider: LocalModel.route, snapshot: .init(nodes: [first, second]))
        #expect(usage.outputRate == 125)
        #expect(usage.decodeRate?.rounded() == 16_667)
        #expect(usage.footerLabel(width: 380).contains("16667 avg output tok/s generating"))
        second.connectionUsage?[0].decodeRate = nil
        let partial = ModelUsageSummary(provider: LocalModel.route, snapshot: .init(nodes: [first, second]))
        #expect(partial.decodeRate == nil)
        #expect(partial.footerLabel(width: 380).contains("125.0 avg output tok/s per request"))
    }
    @Test func outputRateDoesNotRequireInputUsage() {
        var node = reply("first")
        node.connectionUsage = [ConnectionUsage(requestID: "r", accountID: "a",
            outputTokens: 100, seconds: 2)]
        let usage = ModelUsageSummary(provider: BuiltinProvider.chatGPTPlan.rawValue,
            snapshot: WorkspaceSnapshot(nodes: [node]))
        #expect(usage.outputRate == 50)
    }
    @Test func unknownUsageStaysUnknownAndNewerSuccessClearsReportedLimit() {
        var limited = reply("limit", status: .failed, time: 2)
        limited.modelFailure = ModelRequestFailure(
            message: "Quota", code: ModelRequestFailure.chatGPTUsageLimitCode)
        let unknown = ModelUsageSummary(
            provider: BuiltinProvider.chatGPTPlan.rawValue, snapshot: WorkspaceSnapshot())
        #expect(unknown.tokens == nil && unknown.label.contains("— tok"))
        let limit = ModelUsageSummary(
            provider: BuiltinProvider.chatGPTPlan.rawValue,
            snapshot: WorkspaceSnapshot(nodes: [limited]))
        #expect(limit.status == .limitReported && limit.tokens == nil)
        let recovered = ModelUsageSummary(
            provider: BuiltinProvider.chatGPTPlan.rawValue,
            snapshot: WorkspaceSnapshot(nodes: [limited, reply("later", tokens: 50, time: 3)]))
        #expect(recovered.status == .replied && recovered.tokens == 50)
    }
    @Test(arguments: [600.0, 800, 1040, 1400, 2200])
    func bottomRightUsageTargetDoesNotOverlapOtherFooterContent(width: Double) throws {
        let snapshot = WorkspaceSnapshot(nodes: [reply("a", tokens: 12_345)])
        var state = CanvasState()
        state.modelUsage = ModelUsageSummary(
            provider: BuiltinProvider.chatGPTPlan.rawValue, snapshot: snapshot)
        state.inscriptionPath = "inscription.png"
        state.pendingKeys = "10g"
        let frame = WorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: width, height: 700, frames: [:])
        let usage = try #require(frame.hits.first { $0.action == .chatGPTUsage })
        let execution = try #require(frame.hits.first { $0.action == .executionStatus })
        #expect(
            abs(usage.rect.x + usage.rect.width - (width - state.outerPadding - 14)) < 0.001
                && usage.rect.y > 650)
        #expect(execution.rect.x + execution.rect.width < usage.rect.x)
        #expect(usage.accessibility.label?.contains("12345 tokens recorded") == true)
        if let engraving = frame.hits.first(where: { $0.action == .inscription }) {
            #expect(engraving.rect.x + engraving.rect.width < execution.rect.x)
        }
    }
}
