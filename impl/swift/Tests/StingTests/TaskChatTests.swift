import Foundation
import Testing
import StingProtocol
import StingProviders
@testable import StingRuntime

private struct WaitingTaskModel: ModelProvider {
    var supportsTools: Bool { true }
    func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { _ in }
    }
}

private struct TaskRegistryModel: ModelProvider {
    var supportsTools: Bool { true }
    func stream(_ messages: [ModelTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { output in
            defer { output.finish() }
            let names = Set(request.tools.map(\.name))
            if request.messages.last?.role == .tool {
                output.yield(.text("Tool finished."))
            } else if request.messages.first?.content.contains("You are the Coordinator") == true {
                if names.contains("task_start") || names.contains("file_edit") || names.contains("ssh_connect") {
                    output.finish(throwing: WorkspaceError.invalid("VM worker received host tools."))
                } else {
                    output.yield(.toolCall(ActionCall(id: "vm", name: "shell_run",
                        arguments: ["command": .string("printf isolated")])))
                }
            } else {
                output.yield(.toolCall(ActionCall(id: "start", name: "task_start",
                    arguments: ["text": .string("Check isolation"), "vmProvider": .string("boat")])))
            }
        }
    }
}

private final class TaskVMFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        do {
            let url = try #require(request.url)
            let host = try #require(url.host)
            let boat = host == "boat.dev"
            #expect(host == "boat.dev" || host == "api.freestyle.sh")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-only")
            let method = try #require(request.httpMethod)
            let path = url.path
            let status: Int
            let data: Data
            switch method {
            case "POST":
                let stream = try #require(request.httpBody.map(InputStream.init(data:)) ?? request.httpBodyStream)
                stream.open()
                defer { stream.close() }
                let body = try #require(JSONSerialization.jsonObject(with: stream) as? [String: Any])
                if path == (boat ? "/api/v1/sandboxes" : "/v5/vms") {
                    #expect(body["ttlSeconds"] as? Int == 3600)
                    if boat {
                        #expect(body["noEnv"] as? Bool == true)
                        #expect(body["snapshots"] as? Bool == false)
                        #expect((body["network"] as? [String: String])?["mode"] == "deny")
                        #expect(request.value(forHTTPHeaderField: "Idempotency-Key")?.hasPrefix("sting-") == true)
                    } else {
                        #expect((body["firewall"] as? [String: [String]])?["rules"] == [])
                        #expect((body["slug"] as? String)?.hasPrefix("sting-") == true)
                    }
                    status = boat ? 202 : 201
                    data = Data(#"{"sandbox":{"id":"bx_abcde234","state":"starting"}}"#.utf8)
                } else {
                    #expect(path.hasSuffix(boat ? "/bx_abcde234/commands" : "/exec-await"))
                    #expect(body["command"] as? String == "printf isolated")
                    status = 200
                    data = Data((boat
                        ? #"{"ok":true,"exitCode":0,"stdout":"isolated","stderr":"","timedOut":false}"#
                        : #"{"statusCode":0,"stdout":"isolated","stderr":""}"#).utf8)
                }
            case "GET":
                status = 200
                data = Data((boat
                    ? #"{"sandbox":{"id":"bx_abcde234","state":"ready"}}"#
                    : #"{"id":"provider-id","state":"running"}"#).utf8)
            case "DELETE":
                if boat { #expect(request.value(forHTTPHeaderField: "X-Ascii-Confirm-Delete") == "bx_abcde234") }
                status = boat ? 202 : 204
                data = Data()
            default:
                throw WorkspaceError.invalid("Unexpected VM request.")
            }
            let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Self.self]
        return URLSession(configuration: configuration)
    }
}

private extension WorkspaceEngine {
    func useTaskVMFixture() {
        taskVMClients[.boat] = TaskVMClient(provider: .boat, key: "fixture-only", session: TaskVMFixture.session())
    }
}

struct TaskChatTests {
    @Test func directTaskCommandsWorkWithoutAModel() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let request = QueuedMessage(parentID: workspace, text: "/task list", providerID: nil)
        let response = try #require(await engine.send(.taskChat(request)))
        #expect(try await engine.send(.taskChat(request)) == response)
        let snapshot = await engine.snapshot()
        #expect(snapshot.node(response)?.content.text == "There are no tasks in this workspace.")
        #expect(snapshot.nodes.filter { $0.content == .message(role: .user, body: request.text) }.count == 1)
        #expect(TaskChatCommand.parse("/task start --vm freestyle Audit the build") == .start("Audit the build", .freestyle))
        #expect(TaskChatCommand.parse("/task start --vm boat") == .invalid)
        await engine.shutdown()
    }

    @Test func taskRegistryStartsAVMAndItsModelReceivesOnlyGuestTools() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.useTaskVMFixture()
        await engine.configureModel(id: "fixture-model", provider: TaskRegistryModel())
        _ = try await engine.send(.queueMessage(QueuedMessage(
            parentID: workspace, text: "Start a task on Boat", providerID: "fixture-model",
            approvalMode: .yolo, startsNewConversation: true)))
        var snapshot = await engine.snapshot()
        for _ in 0..<200 {
            if snapshot.nodes.contains(where: { $0.task != nil && $0.status != .running }) { break }
            try await Task.sleep(for: .milliseconds(10))
            snapshot = await engine.snapshot()
        }
        let task = try #require(snapshot.nodes.first { $0.task != nil })
        #expect(task.status == .complete)
        #expect(task.task?.isolation == .boat)
        #expect(snapshot.nodes.contains { node in
            guard node.actionCall?.name == "shell_run", case .object(let result) = node.actionResult?.content else { return false }
            return result["stdout"] == .string("isolated")
        })
        await #expect(throws: WorkspaceError.self) {
            try await engine.send(.shell(parentID: task.id, command: "printf host", directory: "/tmp"))
        }
        #expect(!String(decoding: try WireCodec.encoder().encode(snapshot), as: UTF8.self).contains("fixture-only"))
        let open = QueuedMessage(parentID: workspace, text: "/task open \(task.id)", providerID: nil)
        #expect(try await engine.send(.taskChat(open)) == task.task?.activeOperationID)
        await engine.shutdown()
    }

    @Test func directStopCancelsTheActiveRunAndQueuedFollowUp() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        await engine.configureModel(id: "waiting", provider: WaitingTaskModel())
        let task = try #require(await engine.send(.startTask(
            parentID: workspace, objective: "Wait for an update", providerID: "waiting")))
        let followUp = QueuedMessage(parentID: workspace, text: "/task continue \(task) Check again", providerID: nil)
        _ = try await engine.send(.taskChat(followUp))
        #expect(await engine.snapshot().messageQueue?.first { $0.id == "task-chat-" + followUp.id }?.status == .waiting)
        let stop = QueuedMessage(parentID: workspace, text: "/task stop \(task)", providerID: nil)
        _ = try await engine.send(.taskChat(stop))
        let stopped = await engine.snapshot()
        #expect(stopped.node(task)?.status == .cancelled)
        #expect(stopped.messageQueue?.first { $0.id == "task-chat-" + followUp.id }?.status == .cancelled)
        await engine.shutdown()
    }

    @Test func freestyleAdapterUsesTheV5VMLifecycle() async throws {
        let client = TaskVMClient(provider: .freestyle, key: "fixture-only", session: TaskVMFixture.session())
        let lease = try await client.create(runID: UUID().uuidString)
        try await client.waitUntilReady(id: lease.id)
        let output = try await client.execute(id: lease.id, command: "printf isolated")
        guard case .object(let result) = output else {
            Issue.record("Expected a guest process result")
            return
        }
        #expect(result["stdout"] == .string("isolated") && result["exitCode"] == .number(0))
        try await client.destroy(id: lease.id)
    }
}
