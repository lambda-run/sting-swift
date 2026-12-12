import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

private let quotaMessage =
    "The ChatGPT user has reached their Subscription Sharing usage limit. Ask the user to try again after their usage limit resets or use an API key instead."

private final class ModelFailureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let streamed = request.url!.path.contains("streamed")
        let error: [String: Any] = [
            "code": ModelRequestFailure.chatGPTUsageLimitCode, "message": quotaMessage,
            "param": "model",
        ]
        let root: [String: Any] =
            streamed ? ["type": "response.failed", "response": ["error": error]] : ["error": error]
        let json = try! JSONSerialization.data(withJSONObject: root)
        let body =
            streamed ? Data(("data: " + String(decoding: json, as: UTF8.self) + "\n\n").utf8) : json
        let response = HTTPURLResponse(
            url: request.url!, statusCode: streamed ? 200 : 429, httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Type": streamed ? "text/event-stream" : "application/json",
                "x-request-id": "req-fixture-limit",
            ])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

struct ModelFailureTests {
    @Test(arguments: ["http", "streamed"])
    func usageFailureRetainsDiagnosticsAndNeverRunsAnAction(path: String) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ModelFailureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let provider = ProxyModelProvider(
            endpoint: ProxyEndpoint(
                baseURL: "https://fixture.invalid/" + path,
                model: "fixture", style: .responses, apiKey: "fixture-secret"), session: session)
        let engine = try WorkspaceEngine()
        let root = try #require(await engine.snapshot().primaryWorkspace)
        await engine.configureModel(id: BuiltinProvider.chatGPTPlan.rawValue, provider: provider)
        let id = try #require(
            await engine.send(
                .send(
                    parentID: root.id, text: "Check my SSH connections",
                    providerID: BuiltinProvider.chatGPTPlan.rawValue)))
        for _ in 0..<100 {
            if await engine.snapshot().node(id)?.status != .running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let snapshot = await engine.snapshot(), reply = try #require(snapshot.node(id))
        let failure = try #require(reply.modelFailure)
        #expect(reply.status == .failed && failure.isChatGPTUsageLimit)
        #expect(failure.message == quotaMessage && failure.parameter == "model")
        #expect(failure.httpStatus == (path == "http" ? 429 : 200))
        #expect(failure.requestID == "req-fixture-limit")
        #expect(snapshot.children(of: id).isEmpty)
        #expect(snapshot.node(reply.parentID)?.content.text == "Check my SSH connections")
        #expect(!reply.output.contains("Ask the user"))
        let data = try WireCodec.encoder().encode(snapshot)
        #expect(!String(decoding: data, as: UTF8.self).contains("fixture-secret"))
        let restored = try WireCodec.decoder().decode(WorkspaceSnapshot.self, from: data)
        #expect(restored.node(id)?.modelFailure == failure)
        var frame = DisplayList(width: 420, height: 900)
        Notebook(root: root, snapshot: restored).draw(
            snapshot: restored, in: Rect(0, 0, 420, 900), scroll: 0, into: &frame)
        #expect(
            frame.hits.contains {
                $0.action == .openLink && $0.value == ModelRequestFailure.chatGPTUsageURL
            })
        await engine.shutdown()
    }

    @Test func legacyQuotaFailuresGetRecoveryWithoutRewritingOtherMessages() {
        var reply = ResourceNode(
            title: BuiltinProvider.chatGPTPlan.rawValue,
            content: .message(role: .assistant, body: ""), status: .failed)
        reply.output = "Model request failed: " + quotaMessage
        #expect(ModelFailurePresentation.isChatGPTUsageLimit(reply))
        #expect(ModelFailurePresentation.output(for: reply).contains("Manage ChatGPT usage"))
        #expect(!ModelFailurePresentation.output(for: reply).contains("Ask the user"))
        reply.status = .complete
        #expect(!ModelFailurePresentation.isChatGPTUsageLimit(reply))
        reply.status = .failed
        reply.content = .message(role: .user, body: quotaMessage)
        #expect(!ModelFailurePresentation.isChatGPTUsageLimit(reply))
        reply.content = .message(role: .assistant, body: "")
        reply.title = "Another provider"
        #expect(!ModelFailurePresentation.isChatGPTUsageLimit(reply))
    }

    @Test func failureMessageAndMetadataShareSanitization() throws {
        let longCode = "private-key\n" + String(repeating: "x", count: 1100)
        let event: [String: Any] = [
            "type": "response.failed", "request_id": "req\nprivate-key",
            "response": [
                "error": [
                    "message": "  Failed\nprivate-key  ", "code": longCode,
                    "param": "private-key\tmodel",
                ]
            ],
        ]
        do {
            _ = try ProxyModelProvider.decodeEvent(
                JSONSerialization.data(withJSONObject: event), style: .responses,
                apiKey: "private-key")
            Issue.record("Expected provider failure")
        } catch {
            let failure = try #require(error as? ModelRequestFailure)
            #expect(failure.message == "Failed [redacted]")
            #expect(failure.parameter == "[redacted] model")
            #expect(failure.requestID == "req [redacted]")
            #expect(failure.code?.count == 1024)
            #expect(failure.code?.hasPrefix("[redacted] ") == true)
        }
    }

    @Test func ordinaryRateLimitsStayDistinctAndCredentialsAreRedacted() throws {
        var decoder = ToolStreamDecoder(style: .responses, apiKey: "private-key")
        let event: [String: Any] = [
            "type": "error", "code": "rate_limit_exceeded", "message": "Slow down private-key",
        ]
        do {
            _ = try decoder.consume(JSONSerialization.data(withJSONObject: event))
            Issue.record("Expected failure")
        } catch {
            let failure = try #require(error as? ModelRequestFailure)
            #expect(!failure.isChatGPTUsageLimit)
            #expect(failure.message == "Slow down [redacted]")
        }
    }
    @Test(arguments: ["reasoning.effort", "service_tier"])
    func rejectedEnumsStayDistinctFromUsageLimits(parameter: String) throws {
        let event: [String: Any] = [
            "type": "error", "code": "subscription_sharing_unsupported_capability",
            "param": parameter,
            "message": "Unsupported request option",
        ]
        do {
            _ = try ProxyModelProvider.decodeEvent(
                JSONSerialization.data(withJSONObject: event), style: .responses)
            Issue.record("Expected a rejected option")
        } catch {
            let failure = try #require(error as? ModelRequestFailure)
            #expect(failure.isUnsupportedInferenceOption && !failure.isChatGPTUsageLimit)
            #expect(
                failure.errorDescription?.contains(
                    parameter == "service_tier" ? "Speed to Auto" : "Thinking to Auto") == true)
        }
    }
}
