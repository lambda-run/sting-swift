import Foundation
import Testing
import StingProtocol
import StingLink

@Suite struct WorkspaceLinkTests {
    @Test func closedClientFinishesNewSubscriptionsWithoutPolling() async throws {
        let pairing = try LinkPairing(
            name: "closed-client", key: Data(repeating: 7, count: 32), host: "127.0.0.1", port: 1)
        let client = NetworkWorkspaceClient(pairing: pairing)
        await client.shutdown()
        let updates = await client.updates()
        var iterator = updates.makeAsyncIterator()
        #expect(await iterator.next() == nil)
        let snapshots = await client.snapshots()
        var snapshotIterator = snapshots.makeAsyncIterator()
        #expect(await snapshotIterator.next() == nil)
        do {
            _ = try await client.send(.rename(id: "missing", title: "Unused"))
            Issue.record("A closed client accepted a request")
        } catch is CancellationError {}
        await client.shutdown()
    }

    @Test func pairingRoundTripsAndRejectsMalformedKeys() throws {
        let pairing = try LinkPairing.fresh(name: "test-mac")
        #expect(try LinkPairing(url: pairing.url) == pairing)
        #expect(throws: (any Error).self) { try LinkPairing(name: "test", key: Data([1, 2])) }
        #expect(throws: (any Error).self) {
            try LinkPairing(url: URL(string: "https://example.com")!)
        }
    }
    @Test @MainActor func encryptedRoundTripAndWrongKeyRejection() async throws {
        let server = WorkspaceLinkServer()
        let pairing = try LinkPairing.fresh(name: "transport-test")
        let port = try await server.start(pairing: pairing, localOnly: true) { request in
            LinkReply(
                reply: WireReply(
                    id: request.id,
                    snapshot: WorkspaceSnapshot(nodes: [
                        ResourceNode(id: "real", title: "Live response", content: .workspace)
                    ])), host: LinkHostInfo(name: "test-host", model: "test-model", canSend: true))
        }
        defer { server.stop() }
        let local = try LinkPairing(
            name: pairing.name, key: pairing.key, host: "127.0.0.1", port: port)
        let request = WireRequest(id: "roundtrip")
        let result = try await LinkExchange(pairing: local).request(
            WireCodec.encoder().encode(request), timeout: 5)
        let response = try WireCodec.decoder().decode(LinkReply.self, from: result)
        #expect(response.reply.id == "roundtrip")
        #expect(response.reply.snapshot?.node("real")?.title == "Live response")
        let wrong = try LinkPairing(
            name: pairing.name, key: Data(repeating: 1, count: 32), host: "127.0.0.1", port: port)
        do {
            _ = try await LinkExchange(pairing: wrong).request(
                WireCodec.encoder().encode(request), timeout: 2)
            Issue.record("A client with the wrong pairing key connected")
        } catch {}
    }
}

import StingRuntime

extension WorkspaceLinkTests {
    @Test @MainActor func realWorkspaceMutationsThroughEncryptedClient() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try WorkspaceEngine(
            file: directory.appendingPathComponent("workspace.json"), projectsHome: directory)
        let server = WorkspaceLinkServer()
        let original = try LinkPairing.fresh(name: "workspace-integration")
        let info = LinkHostInfo(name: "test", model: "", canSend: false)
        let port = try await server.start(pairing: original, localOnly: true) { request in
            await WorkspaceLinkAccess.handle(
                request, client: engine, host: info, provider: { _ in nil })
        }
        defer { server.stop() }
        let pairing = try LinkPairing(
            name: original.name, key: original.key, host: "127.0.0.1", port: port)
        let client = NetworkWorkspaceClient(pairing: pairing)
        let id = try #require(
            await client.send(
                .create(parentID: nil, title: "Phone note", content: .note(body: "before"))))
        let doc = try #require(await client.openDocument(id))
        _ = try await client.saveDocument(doc, text: "after")
        _ = try await client.send(.rename(id: id, title: "Renamed on phone"))
        let actual = await engine.snapshot()
        #expect(actual.node(id)?.title == "Renamed on phone")
        #expect(actual.node(id)?.content.text == "after")
        let persisted = try WireCodec.decoder().decode(
            WorkspaceSnapshot.self,
            from: Data(contentsOf: directory.appendingPathComponent("workspace.json")))
        #expect(persisted.node(id)?.content.text == "after")
        do {
            _ = try await client.send(
                .run(parentID: nil, command: "echo should-not-run", directory: directory.path))
            Issue.record("The phone endpoint accepted direct shell execution")
        } catch {}
        do {
            _ = try await client.send(
                .send(parentID: id, text: "A real request without a configured model"))
            Issue.record("The endpoint pretended an unconfigured model could reply")
        } catch {}
        let after = await engine.snapshot()
        #expect(!after.nodes.contains { $0.content.kind == .process })
        await client.shutdown()
        await engine.shutdown()
    }
}

import Network

@MainActor
private final class FixtureModelServer {
    private var ready: CheckedContinuation<UInt16, Error>?
    private var listener: NWListener?
    private var peers: [UUID: NWConnection] = [:]
    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self else { return }
                let id = UUID()
                self.peers[id] = connection
                connection.start(queue: .main)
                self.read(connection, id: id, buffer: Data())
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            ready = continuation
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self, let continuation = self.ready else { return }
                    switch state {
                    case .ready:
                        self.ready = nil
                        continuation.resume(returning: listener.port!.rawValue)
                    case .failed(let error):
                        self.ready = nil
                        continuation.resume(throwing: error)
                    default: break
                    }
                }
            }
            listener.start(queue: .main)
        }
    }
    private func read(_ connection: NWConnection, id: UUID, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
            [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self else { return }
                let all = buffer + (data ?? Data())
                guard error == nil, !done, all.count < 1_048_576 else {
                    connection.cancel()
                    self.peers[id] = nil
                    return
                }
                if let boundary = all.range(of: Data("\r\n\r\n".utf8)),
                    let headers = String(data: all[..<boundary.lowerBound], encoding: .utf8),
                    let lengthLine = headers.components(separatedBy: "\r\n").first(where: {
                        $0.lowercased().hasPrefix("content-length:")
                    }),
                    let length = Int(
                        lengthLine.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(
                            in: .whitespaces)),
                    all.count - boundary.upperBound >= length
                {
                    let body =
                        "data: {\"choices\":[{\"delta\":{\"content\":\"Actual streamed response\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
                    let response =
                        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
                        + body
                    connection.send(
                        content: Data(response.utf8),
                        completion: .contentProcessed { _ in connection.cancel() })
                    self.peers[id] = nil
                } else {
                    self.read(connection, id: id, buffer: all)
                }
            }
        }
    }
    func stop() {
        listener?.cancel()
        for peer in peers.values { peer.cancel() }
        peers.removeAll()
    }
}

extension WorkspaceLinkTests {
    @Test @MainActor func chatRunsThroughRealEngineAndStreamsBack() async throws {
        let model = FixtureModelServer()
        let modelPort = try await model.start()
        defer { model.stop() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try WorkspaceEngine(
            file: directory.appendingPathComponent("workspace.json"), projectsHome: directory)
        try await engine.configureProxy(
            id: "fixture", baseURL: "http://127.0.0.1:\(modelPort)", model: "fixture",
            style: .openAI, key: "")
        let server = WorkspaceLinkServer()
        let original = try LinkPairing.fresh(name: "chat-integration")
        let port = try await server.start(pairing: original, localOnly: true) { request in
            await WorkspaceLinkAccess.handle(
                request, client: engine,
                host: LinkHostInfo(name: "test", model: "fixture", canSend: true),
                provider: { _ in "fixture" })
        }
        defer { server.stop() }
        let pairing = try LinkPairing(
            name: original.name, key: original.key, host: "127.0.0.1", port: port)
        let client = NetworkWorkspaceClient(pairing: pairing)
        let chat = try #require(
            await client.send(.create(parentID: nil, title: "Actual chat", content: .conversation)))
        let reply = try #require(
            await client.send(.send(parentID: chat, text: "Test the real model stream")))
        let deadline = Date().addingTimeInterval(5)
        var result: ResourceNode?
        while Date() < deadline {
            result = await engine.snapshot().node(reply)
            if result?.status != .running { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(result?.content.text == "Actual streamed response")
        try #require(result?.status == .complete)
        var fromPhone: WorkspaceSnapshot?
        for await update in await client.snapshots() {
            if update.node(reply)?.status == .complete {
                fromPhone = update
                break
            }
        }
        #expect(fromPhone?.node(reply)?.content.text == "Actual streamed response")
        await client.shutdown()
        await engine.shutdown()
    }
}

extension WorkspaceLinkTests {
    @Test @MainActor func directAddressFallbackDoesNotDuplicateMutation() async throws {
        actor Count {
            var requests = 0
            func increment() { requests += 1 }
        }
        let count = Count(), server = WorkspaceLinkServer()
        let original = try LinkPairing.fresh(name: "unresolvable-" + UUID().uuidString)
        let port = try await server.start(pairing: original, localOnly: true) { request in
            await count.increment()
            return LinkReply(
                reply: WireReply(id: request.id),
                host: LinkHostInfo(name: "test", model: "", canSend: false))
        }
        defer { server.stop() }
        // The Bonjour route deliberately does not exist. Two direct candidates
        // authenticate, but only one may receive the mutating request.
        let routes = [
            try LinkEndpoint(host: "127.0.0.1", port: port),
            try LinkEndpoint(host: "localhost", port: port),
        ]
        let pairing = try original.withEndpoints(routes)
        let encoded = try WireCodec.encoder().encode(
            WireRequest(
                id: "single-mutation",
                command: .create(parentID: nil, title: "Once", content: .note(body: "once"))))
        let data = try await LinkExchange(pairing: pairing).request(encoded, timeout: 3)
        #expect(
            try WireCodec.decoder().decode(LinkReply.self, from: data).reply.id == "single-mutation"
        )
        #expect(await count.requests == 1)
        #expect(try LinkPairing(url: pairing.url) == pairing)
        #expect(
            try JSONDecoder().decode(LinkPairing.self, from: JSONEncoder().encode(pairing))
                == pairing)
    }
}
