import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

private struct ApprovalFixtureModel: ModelProvider {
    let call: ActionCall
    var supportsTools: Bool { true }
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            if messages.last?.role == .tool {
                continuation.yield(.text("Decision received."))
            } else {
                continuation.yield(.toolCall(call))
            }
            continuation.finish()
        }
    }
}

struct DaemonSecurityTests {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString
        ).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
    private func mode(_ file: URL) throws -> Int {
        try #require(
            FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        ).intValue & 0o777
    }
    @Test func newAndExistingStateAndExportsArePrivate() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("new/state.json")
        let engine = try WorkspaceEngine(file: file)
        let chat = try #require(
            await engine.send(.create(parentID: nil, title: "Private", content: .conversation)))
        _ = try await engine.send(.send(parentID: chat, text: "Private message"))
        await engine.shutdown()
        #expect(try mode(file) == 0o600)
        #expect(try mode(file.deletingLastPathComponent()) == 0o700)
        let exports = try FileManager.default.subpathsOfDirectory(
            atPath: file.deletingLastPathComponent().path
        )
        .filter { $0.hasSuffix("conversation.json") || $0.hasSuffix("index.json") }
        .map { file.deletingLastPathComponent().appendingPathComponent($0) }
        #expect(exports.count >= 2)
        for exported in exports { #expect(try mode(exported) == 0o600) }
        for item in [file] + exports {
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o644], ofItemAtPath: item.path)
        }
        let restored = try WorkspaceEngine(file: file)
        await restored.shutdown()
        for item in [file] + exports { #expect(try mode(item) == 0o600) }
    }
    @Test func privateStorageRejectsLinksWithoutChangingTheirTargets() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let target = directory.appendingPathComponent("outside"),
            link = directory.appendingPathComponent("link")
        try Data("original".utf8).write(to: target)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(throws: (any Error).self) {
            try PrivateStorage.write(Data("changed".utf8), to: link)
        }
        #expect(throws: (any Error).self) { try PrivateStorage.readIfPresent(link) }
        #expect(try String(contentsOf: target, encoding: .utf8) == "original")
        #expect(try mode(target) == 0o644)
        try FileManager.default.removeItem(at: link)
        try FileManager.default.linkItem(at: target, to: link)
        #expect(throws: (any Error).self) { try PrivateStorage.readIfPresent(link) }
        #expect(try mode(target) == 0o644)
    }
    @Test func privateWritePreservesAnExistingParentDirectoryMode() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: directory.path)
        try PrivateStorage.write(
            Data("private".utf8), to: directory.appendingPathComponent("state"))
        #expect(try mode(directory) == 0o755)
        #expect(try mode(directory.appendingPathComponent("state")) == 0o600)
    }
    @Test func atomicDocumentWriterPreservesFileModeAndRejectsLinks() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("document"),
            link = directory.appendingPathComponent("link")
        try Data("before".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
        try AtomicFileWriter.writePreservingMode(Data("after".utf8), to: file)
        #expect(try mode(file) == 0o640)
        #expect(try String(contentsOf: file, encoding: .utf8) == "after")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(throws: (any Error).self) {
            try AtomicFileWriter.writePreservingMode(Data("unsafe".utf8), to: link)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "after")
    }
    @Test func frontendShutdownAllowsHeadlessCleanupToFinish() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidFile = directory.appendingPathComponent("pid"),
            gate = directory.appendingPathComponent("gate"),
            escaped = directory.appendingPathComponent("escaped")
        let binary = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/debug/stingd")
        let client = StdioWorkspaceClient()
        try await client.start(executable: binary, arguments: ["--no-monitor"])
        let command =
            "trap '' TERM; printf '%s' $$ > \(SSHCommandProvider.quote(pidFile.path)); while [ ! -e \(SSHCommandProvider.quote(gate.path)) ]; do sleep 0.02; done; printf escaped > \(SSHCommandProvider.quote(escaped.path))"
        do {
            _ = try await client.send(
                .run(parentID: nil, command: command, directory: directory.path))
            for _ in 0..<200 where !FileManager.default.fileExists(atPath: pidFile.path) {
                try await Task.sleep(for: .milliseconds(10))
            }
            let pid = try #require(Int32(String(contentsOf: pidFile, encoding: .utf8)))
            defer { if getpgid(pid) == pid { _ = kill(-pid, SIGKILL) } }
            await client.shutdown()
            try Data().write(to: gate)
            try await Task.sleep(for: .milliseconds(100))
            #expect(!FileManager.default.fileExists(atPath: escaped.path))
        } catch {
            await client.shutdown()
            throw error
        }
    }
    @Test(arguments: [false, true]) func shutdownWaitsForCommandsEvenWhenTheyIgnoreTERM(
        cancelFirst: Bool
    ) async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidFile = directory.appendingPathComponent("pid"),
            gate = directory.appendingPathComponent("gate"),
            escaped = directory.appendingPathComponent("escaped")
        let command =
            "trap '' TERM; printf '%s' $$ > \(SSHCommandProvider.quote(pidFile.path)); while [ ! -e \(SSHCommandProvider.quote(gate.path)) ]; do sleep 0.02; done; printf escaped > \(SSHCommandProvider.quote(escaped.path))"
        let engine = try WorkspaceEngine()
        let run = try #require(
            await engine.send(.run(parentID: nil, command: command, directory: directory.path)))
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: pidFile.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let pid = try #require(Int32(String(contentsOf: pidFile, encoding: .utf8)))
        defer { if getpgid(pid) == pid { _ = kill(-pid, SIGKILL) } }
        if cancelFirst { _ = try await engine.send(.cancel(id: run)) }
        await engine.shutdown()
        try Data().write(to: gate)
        try await Task.sleep(for: .milliseconds(100))
        #expect(!FileManager.default.fileExists(atPath: escaped.path))
    }
    @Test(arguments: [true, false]) func sensitiveActionWaitsForTheFrontendDecision(approved: Bool)
        async throws
    {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("approved")
        let engine = try WorkspaceEngine(), initial = await engine.snapshot()
        let workspace = try #require(initial.primaryWorkspace?.id),
            machine = try #require(initial.localMachine?.id)
        let command = "printf approved > " + SSHCommandProvider.quote(marker.path)
        await engine.configureModel(
            id: "fixture",
            provider: ApprovalFixtureModel(
                call: .init(
                    id: "write", name: "command_run",
                    arguments: [
                        "resourceID": .string(machine), "command": .string(command),
                        "directory": .string(directory.path),
                    ])))
        let reply = try #require(
            await engine.send(
                .send(
                    parentID: workspace, text: "Write the test marker", providerID: "fixture",
                    approvalMode: .ask)))
        var pending: HostRequest?
        for _ in 0..<200 {
            pending = await engine.snapshot().hostRequests?.first
            if pending != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let request = try #require(pending)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        try await engine.answerHostRequest(id: request.id, approved: approved)
        for _ in 0..<200 {
            let snapshot = await engine.snapshot()
            if snapshot.node(reply)?.status != .running,
                (!approved || FileManager.default.fileExists(atPath: marker.path))
            {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: marker.path) == approved)
        #expect(await engine.snapshot().hostRequests?.isEmpty != false)
        await engine.shutdown()
    }
    @Test func shutdownRejectsPendingApprovalAndStaleAcceptance() async throws {
        let engine = try WorkspaceEngine(), initial = await engine.snapshot()
        let workspace = try #require(initial.primaryWorkspace?.id),
            machine = try #require(initial.localMachine?.id)
        await engine.configureModel(
            id: "fixture",
            provider: ApprovalFixtureModel(
                call: .init(
                    id: "rename", name: "resource_rename",
                    arguments: [
                        "resourceID": .string(machine), "title": .string("Should never happen"),
                    ])))
        _ = try await engine.send(
            .send(parentID: workspace, text: "Rename", providerID: "fixture", approvalMode: .ask))
        var pending: HostRequest?
        for _ in 0..<200 {
            pending = await engine.snapshot().hostRequests?.first
            if pending != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let request = try #require(pending)
        await engine.shutdown()
        try await engine.answerHostRequest(id: request.id, approved: true)
        #expect(await engine.snapshot().node(machine)?.title != "Should never happen")
        #expect(await engine.snapshot().hostRequests?.isEmpty != false)
    }
}
