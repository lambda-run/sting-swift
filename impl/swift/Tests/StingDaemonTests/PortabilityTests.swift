import Foundation
import Testing
import StingProtocol
@testable import StingProviders
import StingRuntime

struct PortabilityTests {
    @Test func discoveryHashesStayCompatibleAcrossPlatforms() {
        #expect(DiscoveryIdentity.file("abc") == "file:ba7816bf8f01cfea414140de")
        #expect(DiscoveryIdentity.file("") == "file:e3b0c44298fc1c149afbf4c8")
    }

    @Test func linuxCountersUseDeltasAndExcludeLoopbackAndGuestDoubleCounting() {
        let previous = LinuxHostCounters(
            stat: "cpu  10 10 10 60 5 2 3 0 4 0\n", meminfo: nil,
            netdev: "eth0: 100 0 0 0 0 0 0 0 200\nlo: 5000 0 0 0 0 0 0 0 5000", tcp: [],
            processCount: nil, time: 1)
        let current = LinuxHostCounters(
            stat: "cpu  20 10 20 120 10 4 6 10 8 0\n",
            meminfo: "MemTotal: 1000 kB\nMemAvailable: 250 kB\n",
            netdev: "eth0: 300 0 0 0 0 0 0 0 600\nlo: 9000 0 0 0 0 0 0 0 9000",
            tcp: ["header\n0: 0100007F:0016 00000000:0000 0A\n1: 0100007F:1234 00000000:0000 01"],
            processCount: 8, time: 3)
        let metrics = current.metrics(since: previous)
        #expect(metrics.cpuPercent == 35)
        #expect(metrics.cpuUserPercent == 10)
        #expect(metrics.cpuSystemPercent == 15)
        #expect(metrics.memoryBytes == Int64(750 * 1024))
        #expect(metrics.receiveBytesPerSecond == 100)
        #expect(metrics.sendBytesPerSecond == 200)
        #expect(metrics.networkBytesPerSecond == 300)
        #expect(metrics.processCount == 8 && metrics.portCount == 1)
        #expect(current.metrics(since: nil).cpuPercent == nil)
        #expect(previous.metrics(since: current).networkBytesPerSecond == nil)
    }

    @Test func missingProcFilesDoNotInventZeroReadings() {
        let counters = LinuxHostCounters(
            stat: nil, meminfo: nil, netdev: nil, tcp: [], processCount: nil, time: 0)
        let metrics = counters.metrics(since: nil)
        #expect(metrics.cpuPercent == nil && metrics.memoryBytes == nil)
        #expect(metrics.portCount == nil && metrics.processCount == nil)
        #expect(metrics.networkBytesPerSecond == nil)
    }

    @Test func eventLinesSurviveSplitUTF8AndRejectUnboundedInput() throws {
        let data = Data("data: 🗡️\r\ndata: done\nlast".utf8)
        var lines = SSELineBuffer(), decoded: [String] = []
        for byte in data { decoded += try lines.append(Data([byte])) }
        #expect(decoded == ["data: 🗡️", "data: done"])
        #expect(lines.finish() == "last")
        #expect(lines.finish() == nil)
        #expect(throws: WorkspaceError.self) {
            _ = try lines.append(Data(repeating: 65, count: 1_048_577))
        }
    }

    @Test func headlessRuntimePersistsAndEditsWithoutDesktopModules() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file), session = DaemonSession(engine: engine)
        let configured = await session.handle(
            .init(
                id: "proxy",
                operation: .configureProxy(
                    id: "fixture",
                    baseURL: "https://sting.invalid", model: "fixture", style: .openAI,
                    key: "fixture-key-must-stay-private")))
        #expect(configured.error == nil)
        #expect(
            !String(decoding: try WireCodec.encoder().encode(configured), as: UTF8.self).contains(
                "fixture-key-must-stay-private"))
        let created = await session.handle(
            .init(
                id: "create",
                command: .create(parentID: nil, title: "Note", content: .note(body: "before"))))
        let id = try #require(created.resourceID)
        let opened = await session.handle(.init(id: "open", operation: .openDocument(id: id)))
        let document = try #require(opened.document)
        let saved = await session.handle(
            .init(id: "save", operation: .saveDocument(document: document, text: "after")))
        #expect(saved.error == nil && saved.document?.originalText == "after")
        await engine.shutdown()
        #expect(
            !String(decoding: try Data(contentsOf: file), as: UTF8.self).contains(
                "fixture-key-must-stay-private"))
        let restored = try WorkspaceEngine(file: file)
        #expect(await restored.snapshot().node(id)?.content.text == "after")
        await restored.shutdown()
    }

    @Test func nativeShellAndHostMetricsAreAvailable() async throws {
        let result = try await CommandCapture.read(
            provider: LocalProcessProvider(), command: "printf 'portable:'; uname -s",
            directory: "/tmp", limits: .init(bytes: 1024, seconds: 5))
        #expect(result.status == 0)
        #if os(Linux)
            #expect(String(decoding: result.output, as: UTF8.self).contains("portable:Linux"))
        #else
            #expect(String(decoding: result.output, as: UTF8.self).contains("portable:Darwin"))
        #endif
        let metrics = await HostMetrics().sample()
        #expect(metrics.memoryBytes != nil)
    }

    #if os(Linux)
        @Test func appleFileGrantsAreRejectedWithoutGrantingAccess() async throws {
            let engine = try WorkspaceEngine()
            let reply = await DaemonSession(engine: engine).handle(
                .init(id: "bookmark", operation: .grantFileAccess(bookmark: Data())))
            #expect(reply.error?.contains("unavailable on Linux") == true)
            await engine.shutdown()
        }

        @Test func unsupportedTrashDoesNotDeleteTheFileOrResource() async throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
                UUID().uuidString)
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("keep.txt")
            try Data("keep".utf8).write(to: file)
            let engine = try WorkspaceEngine()
            let id = try #require(
                await engine.send(
                    .create(parentID: nil, title: "Keep", content: .artifact(path: file.path))))
            await #expect(throws: WorkspaceError.self) {
                try await engine.send(.removeMany(ids: [id]))
            }
            #expect(try String(contentsOf: file, encoding: .utf8) == "keep")
            #expect(await engine.snapshot().node(id) != nil)
            await engine.shutdown()
        }
    #endif
}
