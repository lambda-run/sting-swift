import Testing
import Foundation
import StingProtocol
import StingRuntime
@testable import StingProviders

struct DaemonTests {
    private func daemonExecutable() throws -> URL {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let paths =
            ProcessInfo.processInfo.environment["STING_TEST_DAEMON"].map { [$0] }
            ?? [".build/debug/stingd", ".build/out/Products/Debug/stingd"]
        return try #require(
            paths.map { root.appendingPathComponent($0) }.first {
                FileManager.default.isExecutableFile(atPath: $0.path)
            }, "Build stingd before running process integration tests")
    }
    @Test func conditionalPollsOmitUnchangedSnapshotsAndKeepMutations() async throws {
        let engine = try WorkspaceEngine(), session = DaemonSession(engine: engine)
        let first = await session.handle(.init(id: "first"))
        let revision = try #require(first.snapshot?.revision)
        let unchanged = await session.handle(.init(id: "same", knownRevision: revision))
        #expect(unchanged.error == nil && unchanged.snapshot == nil)
        let edited = await session.handle(
            .init(
                id: "create",
                command: .create(parentID: nil, title: "Change", content: .note(body: "new")),
                knownRevision: revision))
        #expect(edited.snapshot?.revision == revision + 1)
        let changed = await session.handle(.init(id: "changed", knownRevision: revision))
        #expect(changed.snapshot?.revision == revision + 1)
        let legacy = await session.handle(.init(id: "legacy"))
        #expect(legacy.snapshot != nil)
        let encoded = try WireCodec.encoder().encode(WireRequest(id: "optional"))
        #expect(
            try WireCodec.decoder().decode(WireRequest.self, from: encoded).knownRevision == nil)
        await engine.shutdown()
    }
    @Test func largeDaemonResponsesKeepFrameBoundariesAcrossPipeChunks() async throws {
        let binary = try daemonExecutable()
        let client = StdioWorkspaceClient()
        try await client.start(executable: binary, arguments: ["--no-monitor"])
        do {
            let text = String(repeating: "Large snapshot · escaped newline\n", count: 20_000)
            let id = try #require(
                await client.send(
                    .create(parentID: nil, title: "Large response", content: .note(body: text))))
            #expect(try await client.openDocument(id)?.originalText == text)
            let second = try #require(
                await client.send(
                    .create(
                        parentID: nil, title: "Next frame",
                        content: .note(body: "after large response"))))
            #expect(try await client.openDocument(second)?.originalText == "after large response")
            await client.shutdown()
        } catch {
            await client.shutdown()
            throw error
        }
    }
    @Test func unchangedDaemonPollsDoNotRepublishSnapshots() async throws {
        actor Revisions {
            var values: [Int] = []
            func append(_ revision: Int) { values.append(revision) }
        }
        let binary = try daemonExecutable()
        let client = StdioWorkspaceClient()
        try await client.start(executable: binary, arguments: ["--no-monitor"])
        let revisions = Revisions()
        let stream = await client.snapshots()
        let updates = Task {
            for await snapshot in stream { await revisions.append(snapshot.revision) }
        }
        do {
            // Cover two poll intervals without mutations, then another poll
            // after a real mutation. The stream should deliver only 0 and 1.
            try await Task.sleep(for: .milliseconds(750))
            _ = try await client.send(
                .create(parentID: nil, title: "New revision", content: .note(body: "saved")))
            try await Task.sleep(for: .milliseconds(400))
            await client.shutdown()
            await updates.value
            #expect(await revisions.values == [0, 1])
        } catch {
            await client.shutdown()
            updates.cancel()
            throw error
        }
    }

    @Test func wireSupportsEditingAndDiscoveryWithoutUI() async throws {
        let engine = try WorkspaceEngine(), session: DaemonSession
        session = DaemonSession(engine: engine)
        let created = await session.handle(
            .init(
                id: "create",
                command: .create(parentID: nil, title: "Test", content: .note(body: "before"))))
        let id = try #require(created.resourceID)
        let opened = await session.handle(.init(id: "open", operation: .openDocument(id: id)))
        let doc = try #require(opened.document)
        let saved = await session.handle(
            .init(id: "save", operation: .saveDocument(document: doc, text: "after")))
        #expect(saved.document?.originalText == "after")
        #expect(saved.snapshot?.node(id)?.content.text == "after")
        let invalid = await session.handle(.init(version: 99, id: "bad"))
        #expect(invalid.error != nil)
    }
    @Test func loopbackRejectsWrongStateAndRetainsEarlyCallback() async throws {
        let callback = OAuthLoopback(state: "expected-state")
        let address = try await callback.start()
        let wrong = URL(string: address.absoluteString + "?state=wrong&code=not-real")!
        let (_, rejected) = try await URLSession.shared.data(from: wrong)
        #expect((rejected as? HTTPURLResponse)?.statusCode == 400)
        let valid = URL(
            string: address.absoluteString
                + "?state=expected-state&code=test-code&client_id=test-client")!
        let (page, accepted) = try await URLSession.shared.data(from: valid)
        #expect((accepted as? HTTPURLResponse)?.statusCode == 200)
        #expect(
            (accepted as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.contains(
                "text/html") == true)
        #expect(
            (accepted as? HTTPURLResponse)?.value(forHTTPHeaderField: "Cache-Control") == "no-store"
        )
        let html = String(decoding: page, as: UTF8.self)
        #expect(html.contains("Return to Sting") && html.contains("sting://open"))
        #expect(html.contains("history.replaceState"))
        #expect(!html.contains("test-code") && !html.contains("expected-state"))
        let result = try await callback.wait()
        #expect(result["code"] == "test-code")
    }
    @Test func separateDaemonProcessRunsAndPersistsAResource() async throws {
        let binary = try daemonExecutable()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let arguments = ["--store", dir.appendingPathComponent("state.json").path, "--no-monitor"]
        let client = StdioWorkspaceClient()
        try await client.start(executable: binary, arguments: arguments)
        let id = try #require(
            await client.send(
                .create(parentID: nil, title: "Persisted", content: .note(body: "first"))))
        let document = try #require(await client.openDocument(id))
        _ = try await client.saveDocument(document, text: "saved across restart")
        await client.shutdown()
        let restarted = StdioWorkspaceClient()
        try await restarted.start(executable: binary, arguments: arguments)
        #expect(try await restarted.openDocument(id)?.originalText == "saved across restart")
        await restarted.shutdown()
    }
}
