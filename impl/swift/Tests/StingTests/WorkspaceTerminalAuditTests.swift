import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

private actor AuditShellEvents {
    var output = ""
    var completed: [String: Int32] = [:]
    func record(_ event: ShellEvent) {
        if case .output(_, let data) = event { output += String(decoding: data, as: UTF8.self) }
        if case .completed(let id, let status, _) = event { completed[id] = status }
    }
}

struct WorkspaceTerminalAuditTests {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func recentFoldersPersistDeduplicateAndFallBackWhenMissing() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var settings = UserSettings()
        settings.workspaceFolders.record(directory.appendingPathComponent("child/.."))
        settings.workspaceFolders.record(directory)
        #expect(settings.workspaceFolders.paths == [directory.path])
        let decoded = try JSONDecoder().decode(
            UserSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.workspaceFolders.availableDirectory(fallback: "/") == directory.path)
        try FileManager.default.removeItem(at: directory)
        #expect(decoded.workspaceFolders.availableDirectory(fallback: "/") == "/")
        #expect(
            try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8)).workspaceFolders
                .paths.isEmpty)
    }

    @Test func openedFolderListsAllChildrenLazilyAndSurvivesRestart() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appendingPathComponent("arbitrary folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<325 {
            try Data().write(to: folder.appendingPathComponent("file-\(index)"))
        }
        let store = directory.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(
            file: store,
            browsing: .init(includedDirectories: [], projectSearchDirectories: []))
        let machine = try #require(await engine.snapshot().localMachine)
        let id = try #require(
            await engine.send(
                .create(
                    parentID: machine.id,
                    title: "arbitrary folder", content: .project(path: folder.path))))
        #expect(await engine.snapshot().children(of: id).isEmpty)
        try await engine.discover(id)
        #expect(await engine.snapshot().children(of: id).count == 325)
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: store)
        #expect(await restored.snapshot().node(id)?.content == .project(path: folder.path))
        #expect(
            CommandLocation.resolve(
                resourceID: id, index: WorkspaceIndex(await restored.snapshot()),
                localFallback: "/"
            ).directory == folder.path)
        await restored.shutdown()
    }

    @Test func explicitProjectSearchDoesNotSilentlyDropLargeCollections() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for index in 0..<105 {
            let project = directory.appendingPathComponent("project-\(index)")
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            try Data().write(to: project.appendingPathComponent("Package.swift"))
        }
        let projects = LocalFilesProvider.projects(
            home: directory, parentID: "machine",
            configuration: .init(includedDirectories: [], projectSearchDirectories: ["~"]))
        #expect(projects.count == 105)
        #expect(LocalBrowsingConfiguration().projectSearchDirectories.isEmpty)
    }

    @Test func newTerminalCommandCreatesIndependentSessionsAtTheChosenFolder() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try WorkspaceEngine()
        let machine = try #require(await engine.snapshot().localMachine)
        let command = WorkspaceCommand.terminal(
            parentID: machine.id, directory: directory.path,
            executionTargetID: machine.id)
        let roundTrip = try WireCodec.decoder().decode(
            WorkspaceCommand.self,
            from: WireCodec.encoder().encode(command))
        let first = try #require(await engine.send(roundTrip))
        let second = try #require(await engine.send(command))
        #expect(first != second)
        #expect(await engine.snapshot().node(first)?.execution?.directory == directory.path)
        #expect(await engine.snapshot().node(second)?.execution?.isSession == true)
        await engine.shutdown()
    }

    @Test func alternateScreenExitRestoresPriorOutput() {
        let transcript = "before\n\u{1b}[?1049hfull-screen\u{1b}[?1049lafter\n"
        #expect(TerminalText.snapshot(transcript) == "before\nafter\n")
    }

    @Test func loginShellLoadsUserSetupAndCompletesAliases() async throws {
        for executable in ["/bin/bash", "/bin/zsh"]
        where FileManager.default.isExecutableFile(atPath: executable) {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let setup =
                "cd /\nexport AUDIT_SETUP=loaded\nfixture_fn() { printf FUNCTION_OK; }\nalias fixture_alias='printf ALIAS_OK'\n"
            for file in [".bash_profile", ".zprofile", ".zshrc"] {
                try setup.write(
                    to: directory.appendingPathComponent(file), atomically: true, encoding: .utf8)
            }
            var environment = ProcessInfo.processInfo.environment
            environment["HOME"] = directory.path
            environment["ZDOTDIR"] = directory.path
            environment["HISTFILE"] = directory.appendingPathComponent("history").path
            environment.removeValue(forKey: "BASH_ENV")
            environment.removeValue(forKey: "ENV")
            let session = BashSession(
                configuration: .init(executable: executable, environment: environment))
            let events = AuditShellEvents()
            let reader = Task { for await event in session.events { await events.record(event) } }
            defer {
                reader.cancel()
                Task { await session.close() }
            }
            try await session.start(host: nil, directory: directory.path)
            try await session.enqueue(
                id: "setup",
                command:
                    "fixture_fn; fixture_alias; printf '%s' \"$AUDIT_SETUP\"; printf 'DIR:%s' \"$PWD\""
            )
            for _ in 0..<500 {
                if await events.completed["setup"] != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(await events.completed["setup"] == 0, "\(executable)")
            #expect(await events.output.contains("FUNCTION_OKALIAS_OKloaded"), "\(executable)")
            #expect(await events.output.contains("DIR:" + directory.path), "\(executable)")
            let query = try #require(ShellCompletion(text: "fixture_a", cursor: 9))
            let completions = try await session.complete(query)
            #expect(completions.candidates.contains("fixture_alias "), "\(executable)")
            await session.close()
            reader.cancel()
        }
    }

    @Test func programInputUsesWireAndRejectsStaleCommandTargets() async throws {
        let engine = try WorkspaceEngine()
        let root = try #require(await engine.snapshot().primaryWorkspace?.id)
        let id = try #require(
            await engine.send(
                .shell(
                    parentID: root,
                    command: "printf READY; read -r value; printf 'VALUE:%s' \"$value\"",
                    directory: "/tmp")))
        for _ in 0..<500 {
            if await engine.snapshot().node(id)?.output.contains("READY") == true { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let request = WireRequest(
            id: "input", operation: .shellInput(resourceID: id, text: "hello\n"))
        let decoded = try WireCodec.decoder().decode(
            WireRequest.self, from: WireCodec.encoder().encode(request))
        #expect(await DaemonSession(engine: engine).handle(decoded).error == nil)
        for _ in 0..<500 {
            if await engine.snapshot().node(id)?.status != .running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await engine.snapshot().node(id)?.output.contains("VALUE:hello") == true)
        let next = try #require(
            await engine.send(
                .shell(
                    parentID: id,
                    command: "printf NEXT; read -r value", directory: "/tmp")))
        for _ in 0..<500 {
            if await engine.snapshot().node(next)?.output.contains("NEXT") == true { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await #expect(throws: (any Error).self) {
            try await engine.writeShellInput(resourceID: id, text: "wrong target\n")
        }
        try await engine.writeShellInput(resourceID: next, text: "done\n")
        await engine.shutdown()
    }

    @Test func sessionOutputPreservesSplitUTF8AndMarksTrimmedHistory() async throws {
        let engine = try WorkspaceEngine()
        let root = try #require(await engine.snapshot().primaryWorkspace?.id)
        let id = try #require(
            await engine.send(
                .shell(
                    parentID: root,
                    command: "printf '\\342'; sleep 0.05; printf '\\202\\254'", directory: "/tmp")))
        for _ in 0..<500 {
            if await engine.snapshot().node(id)?.status != .running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let sessionID = try #require(await engine.snapshot().node(id)?.execution?.sessionID)
        let output = try #require(await engine.snapshot().node(sessionID)?.output)
        #expect(output.contains("€"))
        #expect(!output.contains("�"))
        let large = try #require(
            await engine.send(
                .shell(
                    parentID: id,
                    command: "head -c 280000 /dev/zero | tr '\\0' x", directory: "/tmp")))
        for _ in 0..<500 {
            if await engine.snapshot().node(large)?.status != .running { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(
            await engine.snapshot().node(sessionID)?.output.hasPrefix(
                "[Earlier output trimmed to 256 KiB]\n") == true)
        await engine.shutdown()
    }

    @Test func leftoverProgramInputCannotBecomeAShellCommand() async throws {
        let session = BashSession(), events = AuditShellEvents()
        let reader = Task { for await event in session.events { await events.record(event) } }
        defer {
            reader.cancel()
            Task { await session.close() }
        }
        try await session.start(host: nil, directory: "/tmp")
        try await session.enqueue(
            id: "input", command: "printf INPUT_READY; read -r -n 1 value; sleep 0.05")
        for _ in 0..<500 {
            if await events.output.contains("INPUT_READY") { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try await session.sendInput("x\nprintf 'BAD'_'EXECUTED'\n", commandID: "input")
        for _ in 0..<500 {
            if await events.completed["input"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try await session.enqueue(id: "after", command: "printf GOOD_FRAME")
        for _ in 0..<500 {
            if await events.completed["after"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await events.completed["after"] == 0)
        #expect(await events.output.contains("GOOD_FRAME"))
        #expect(!(await events.output.contains("BAD_EXECUTED")))
        await session.close()
        reader.cancel()
    }

    @Test func controlCInterruptsAProgramWithoutLosingTheSession() async throws {
        let session = BashSession(), events = AuditShellEvents()
        let reader = Task { for await event in session.events { await events.record(event) } }
        defer {
            reader.cancel()
            Task { await session.close() }
        }
        try await session.start(host: nil, directory: "/tmp")
        try await session.enqueue(id: "setup", command: "export AUDIT_KEEP=kept")
        try await session.enqueue(id: "wait", command: "printf WAITING; sleep 30")
        for _ in 0..<500 {
            if await events.output.contains("WAITING") { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        try await session.sendInput("\u{3}", commandID: "wait")
        for _ in 0..<500 {
            if await events.completed["wait"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await events.completed["wait"] == 130)
        try await session.enqueue(id: "after", command: "printf 'AFTER:%s' \"$AUDIT_KEEP\"")
        for _ in 0..<500 {
            if await events.completed["after"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await events.completed["after"] == 0)
        #expect(await events.output.contains("AFTER:kept"))
        await session.close()
        reader.cancel()
    }
}
