import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingRender
import StingProviders
import Darwin

private actor NotebookRequests {
    var turns: [[ChatTurn]] = []
    func record(_ value: [ChatTurn]) { turns.append(value) }
}
private actor RecordedShellEvents {
    var output = ""
    var completed: [String: Int32] = [:]
    func record(_ event: ShellEvent) {
        switch event {
        case .output(_, let data): output += String(decoding: data, as: UTF8.self)
        case .completed(let id, let status, _): completed[id] = status
        default: break
        }
    }
}
private struct NotebookModel: ModelProvider {
    let requests: NotebookRequests
    func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await requests.record(messages)
                continuation.yield(.text("The shell is ready for another command."))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

struct ShellSessionTests {
    @Test func resizeWireUpdatesExistingCommandWithoutAddingHistory() async throws {
        let engine = try WorkspaceEngine()
        let root = try #require(await engine.snapshot().primaryWorkspace?.id)
        let id = try #require(
            await engine.send(
                .shell(
                    parentID: root, command: "printf READY; read -r answer; /bin/stty size",
                    directory: "/tmp")))
        for _ in 0..<300 {
            if await engine.snapshot().node(id)?.output.contains("READY") == true { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let count = await engine.snapshot().nodes.count
        let request = WireRequest(
            id: "resize", operation: .resizeShell(resourceID: id, columns: 132, rows: 37))
        let decoded = try WireCodec.decoder().decode(
            WireRequest.self, from: WireCodec.encoder().encode(request))
        let reply = await DaemonSession(engine: engine).handle(decoded)
        #expect(reply.error == nil)
        #expect(reply.snapshot?.node(id)?.terminalSize == TerminalSize(columns: 132, rows: 37))
        #expect(reply.snapshot?.nodes.count == count)
        let registry = try await engine.actionRegistry(authorize: { _, _, _ in true })
        let input = await registry.invoke(
            .init(
                id: "input", name: "shell_input",
                arguments: ["resourceID": .string(id), "text": .string("\n")]),
            context: .init(workspaceID: root, origin: .keyboard))
        #expect(!input.isError)
        let result = try await finished(engine, id)
        #expect(result.status == .complete && result.output.contains("37 132"))
        await engine.shutdown()
    }
    @Test func resizingAnActiveTerminalDeliversWinchWithoutUsingProgramInput() async throws {
        let session = BashSession(), recorded = RecordedShellEvents()
        let reader = Task { for await event in session.events { await recorded.record(event) } }
        defer {
            reader.cancel()
            Task { await session.close() }
        }
        try await session.start(host: nil, directory: "/tmp")
        try await session.enqueue(
            id: "resize",
            command:
                "trap 'printf WINCH:; /bin/stty size' WINCH; printf READY; while :; do read -t 1 -r answer; if [ \"$answer\" = q ]; then break; fi; done; trap - WINCH; printf ':finished'"
        )
        for _ in 0..<300 {
            if await recorded.output.contains("READY") { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await recorded.output.contains("READY"))
        try await session.resize(columns: 132, rows: 37)
        for _ in 0..<300 {
            if await recorded.output.contains("WINCH:37 132") { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await recorded.output.contains("WINCH:37 132"))
        #expect(await recorded.completed["resize"] == nil)
        try await session.sendInput("q\n")
        for _ in 0..<300 {
            if await recorded.completed["resize"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await recorded.completed["resize"] == 0)
        #expect(await recorded.output.contains(":finished"))
        await session.close()
    }
    @Test func builtInTopRendersAndQuitsThroughTerminalInput() async throws {
        let session = BashSession(), recorded = RecordedShellEvents()
        let reader = Task { for await event in session.events { await recorded.record(event) } }
        defer {
            reader.cancel()
            Task { await session.close() }
        }
        try await session.start(host: nil, directory: "/tmp")
        try await session.enqueue(id: "top", command: "/usr/bin/top -s 1 -n 2")
        for _ in 0..<500 {
            if await recorded.output.contains("CPU usage") { break }
            if await recorded.completed["top"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let output = await recorded.output
        #expect(output.contains("CPU usage"))
        #expect(!output.contains("Error opening terminal"))
        let screen = TerminalText.snapshot(output)
        #expect(screen.contains("CPU usage") && !screen.contains("\u{1b}"))
        if await recorded.completed["top"] == nil { try await session.sendInput("q") }
        for _ in 0..<300 {
            if await recorded.completed["top"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await recorded.completed["top"] == 0)
        await session.close()
    }
    @Test func terminalTypeHasWorkingCursorCapabilities() async throws {
        let engine = try WorkspaceEngine()
        let root = try #require(await engine.snapshot().primaryWorkspace?.id)
        let id = try #require(
            await engine.send(
                .shell(
                    parentID: root, command: "printf '%s\\n' \"$TERM\"; /usr/bin/tput clear",
                    directory: "/tmp")))
        let result = try await finished(engine, id)
        #expect(result.status == .complete)
        #expect(result.output.hasPrefix("xterm-256color\n"))
        #expect(result.output.contains("\u{1b}["))
        await engine.shutdown()
    }
    @Test func terminalHasATtyAndAcceptsInputWithoutEatingTheNextCommand() async throws {
        let session = BashSession(), recorded = RecordedShellEvents()
        let reader = Task { for await event in session.events { await recorded.record(event) } }
        defer {
            reader.cancel()
            Task { await session.close() }
        }
        try await session.start(host: nil, directory: "/tmp")
        try await session.enqueue(
            id: "interactive",
            command:
                "test -t 0 && test -t 1 && test -t 2 && printf 'TTY ready\\n'; read -r answer; printf 'answer:%s\\n' \"$answer\"; false"
        )
        for _ in 0..<300 {
            if await recorded.output.contains("TTY ready") { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await recorded.output.contains("TTY ready"))
        try await session.enqueue(id: "queued", command: "printf 'next:%s' \"$?\"")
        try await session.sendInput("hello terminal\n")
        for _ in 0..<300 {
            if await recorded.completed["queued"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await recorded.completed["interactive"] == 1)
        #expect(await recorded.completed["queued"] == 0)
        #expect(await recorded.output.contains("answer:hello terminal\nnext:1"))
        await session.close()
    }
    @Test func agentCanCreateAndSelectIndependentTerminalsAndChats() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let machine = try #require(await engine.snapshot().localMachine?.id)
        let chat = try #require(
            await engine.send(
                .create(parentID: workspace, title: "Terminals", content: .conversation)))
        let registry = try await engine.actionRegistry(authorize: { _, _, _ in true })
        let context = ActionContext(workspaceID: workspace, origin: .model, ownerID: chat)
        func open(_ id: String) async throws -> String {
            let result = await registry.invoke(
                .init(
                    id: id, name: "shell_start",
                    arguments: ["resourceID": .string(machine), "directory": .string("/tmp")]),
                context: context)
            guard case .object(let fields) = result.content else {
                throw WorkspaceError.invalid("Shell did not start: \(result)")
            }
            return try #require(fields["resourceID"]?.string)
        }
        let first = try await open("first"), second = try await open("second")
        #expect(first != second)
        let setup = try #require(
            await engine.send(
                .shell(parentID: first, command: "export STING_ISOLATED=first", directory: "/tmp")))
        _ = try await finished(engine, setup)
        for (id, expected) in [(first, "first"), (second, "unset")] {
            let result = await registry.invoke(
                .init(
                    id: "run-" + id, name: "command_run",
                    arguments: [
                        "resourceID": .string(id),
                        "command": .string("printf '%s' \"${STING_ISOLATED-unset}\""),
                        "directory": .string("/tmp"),
                    ]), context: context)
            guard case .object(let fields) = result.content else {
                throw WorkspaceError.invalid("Command did not start")
            }
            let operation = try #require(fields["operationID"]?.string)
            let output = try await finished(engine, operation)
            #expect(output.execution?.sessionID == id)
            #expect(output.output == expected)
        }
        let created = await registry.invoke(
            .init(
                id: "new-chat", name: "conversation_create",
                arguments: ["resourceID": .string(workspace), "title": .string("Separate work")]),
            context: context)
        #expect(!created.isError)
        #expect(
            await engine.snapshot().nodes.contains {
                $0.title == "Separate work" && $0.content.kind == .conversation
            })
        let interactive = try #require(
            await engine.send(
                .shell(
                    parentID: first,
                    command: "printf READY; read -r answer; printf ':%s' \"$answer\"",
                    directory: "/tmp")))
        for _ in 0..<300 {
            if await engine.snapshot().node(interactive)?.output.contains("READY") == true { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let input = await registry.invoke(
            .init(
                id: "input", name: "shell_input",
                arguments: ["resourceID": .string(first), "text": .string("received\n")]),
            context: context)
        #expect(!input.isError)
        let interactiveOutput = try await finished(engine, interactive).output
        #expect(interactiveOutput.hasPrefix("READY") && interactiveOutput.hasSuffix(":received"))
        // A real terminal echoes normal input; the program prints it a second time.
        #expect(interactiveOutput.components(separatedBy: "received").count == 3)
        let large = try #require(
            await engine.send(
                .shell(
                    parentID: first,
                    command: "STING_LONG='" + String(repeating: "x", count: 6000)
                        + "'; printf '%s' \"${#STING_LONG}\"", directory: "/tmp")))
        #expect(try await finished(engine, large).output == "6000")
        await engine.shutdown()
    }
    @Test func tabCompletionUsesLiveShellWithoutChangingHistoryOrExitStatus() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("project one"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("project two"), withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("project.txt"))
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let command =
            "cd " + SSHCommandProvider.quote(folder.path)
            + "; sting_completion_command() { :; }; false"
        let id = try #require(
            await engine.send(.shell(parentID: workspace, command: command, directory: "/")))
        _ = try await finished(engine, id)
        let before = await engine.snapshot()
        let directoryMatches = try await engine.completeShell(
            resourceID: id, directory: "/", text: "cd pro", cursor: 6)
        #expect(directoryMatches.candidates == ["project\\ one/", "project\\ two/"])
        #expect(directoryMatches.replacement == "project\\ ")
        let quoted = try await engine.completeShell(
            resourceID: id, directory: "/", text: "cd 'project o", cursor: 13)
        #expect(quoted.replacement == "project\\ one/")
        let commandMatches = try await engine.completeShell(
            resourceID: id, directory: "/", text: "sting_completion_c", cursor: 18)
        #expect(commandMatches.replacement == "sting_completion_command ")
        let after = await engine.snapshot()
        #expect(after.nodes == before.nodes)
        let check = try #require(
            await engine.send(.shell(parentID: id, command: "echo $?", directory: "/")))
        #expect(try await finished(engine, check).output == "1\n")
        await engine.shutdown()
    }
    @Test func tabCompletionWorksBeforeFirstCommandAndDoesNotEvaluateInput() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(
            at: folder.appendingPathComponent("target"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let before = await engine.snapshot()
        // With no shell yet, use the requested directory without adding history.
        let result = try await engine.completeShell(
            resourceID: workspace, directory: folder.path, text: "cd tar", cursor: 6)
        #expect(result.replacement == "target/")
        let marker = folder.appendingPathComponent("must-not-exist")
        let input = "echo '$(touch " + marker.path + ")"
        _ = try await engine.completeShell(
            resourceID: workspace, directory: folder.path, text: input, cursor: input.utf16.count)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(await engine.snapshot().nodes == before.nodes)
        let query = RuntimeOperation.completeShell(
            resourceID: workspace, directory: folder.path, text: "cd tar", cursor: 6)
        let reply = await DaemonSession(engine: engine).handle(
            .init(id: "completion", operation: query))
        #expect(reply.error == nil && reply.completions?.replacement == "target/")
        let decoded = try WireCodec.decoder().decode(
            WireReply.self, from: WireCodec.encoder().encode(reply))
        #expect(decoded.completions == reply.completions)
        await engine.shutdown()
    }
    @Test func completionIgnoresUnframedTerminalOutput() throws {
        let query = try #require(ShellCompletion(text: "cd D", cursor: 4))
        let notice = "Saving session...\n...saving history...truncating history files...\n...completed.\n"
        let data = Data((notice + "\0Desktop/\0" + notice).utf8)
        #expect(query.result(data).candidates == ["Desktop/"])
        #expect(query.result(data).replacement == "Desktop/")
        #expect(query.result(Data(notice.utf8)).candidates.isEmpty)
    }

    @Test func loginZshKeepsTerminalHistoryOutOfCommandsAndCompletions() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("Test Folder")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let startup = """
            export TERM_SESSION_ID=fixture
            source /etc/zshrc_Apple_Terminal
            alias lsl='printf alias-ok'
            """
        try startup.write(to: root.appendingPathComponent(".zshrc"),
            atomically: true, encoding: .utf8)
        let environment = ["HOME": root.path, "ZDOTDIR": root.path, "TERM_PROGRAM": "Apple_Terminal",
            "TERM_SESSION_ID": "fixture", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        let engine = try WorkspaceEngine(shellConfiguration: .init(executable: "/bin/zsh", environment: environment))
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let id = try #require(await engine.send(.shell(parentID: workspace, command: "touch prompt.md; false", directory: root.path)))
        let result = try await finished(engine, id)
        #expect(result.output.isEmpty && result.execution?.exitCode == 1)
        let paths = try await engine.completeShell(resourceID: id, directory: "/", text: "cd Tes", cursor: 6)
        #expect(paths.candidates == ["Test\\ Folder/"])
        let commands = try await engine.completeShell(resourceID: id, directory: "/", text: "lsl", cursor: 3)
        #expect(commands.candidates.contains("lsl "))
        let command = try #require(await engine.send(.shell(parentID: id, command: "printf '%s ' \"$?\"; lsl", directory: "/")))
        #expect(try await finished(engine, command).output == "1 alias-ok")
        await engine.shutdown()
    }

    @Test func commandOutputIsQuietAndPreviousExitStatusRemainsAvailable() async throws {
        let engine = try WorkspaceEngine()
        let workspace = try #require(await engine.snapshot().primaryWorkspace?.id)
        let quiet = try #require(
            await engine.send(.shell(parentID: workspace, command: "cd /tmp", directory: "/")))
        let changed = try await finished(engine, quiet)
        #expect(changed.status == .complete && changed.output.isEmpty)
        let shell = try #require(changed.execution?.sessionID)

        let failed = try #require(
            await engine.send(.shell(parentID: quiet, command: "false", directory: "/")))
        let failure = try await finished(engine, failed)
        #expect(failure.status == .failed && failure.output.isEmpty)
        #expect(failure.execution?.exitCode == 1)
        let check = try #require(
            await engine.send(.shell(parentID: failed, command: "echo $?", directory: "/")))
        let checked = try await finished(engine, check)
        #expect(checked.status == .complete && checked.output == "1\n")
        let success = try #require(
            await engine.send(.shell(parentID: check, command: "echo $?", directory: "/")))
        #expect(try await finished(engine, success).output == "0\n")
        let error = try #require(
            await engine.send(
                .shell(
                    parentID: success, command: "printf 'example error\\n' >&2; false",
                    directory: "/")))
        let reported = try await finished(engine, error)
        #expect(reported.status == .failed && reported.output == "example error\n")
        #expect(
            await engine.snapshot().node(shell)?.output
                == "$ cd /tmp\n$ false\n$ echo $?\n1\n$ echo $?\n0\n$ printf 'example error\\n' >&2; false\nexample error\n"
        )
        await engine.shutdown()
    }
    @Test func automaticFindCannotBeHijackedByThePersistentShell() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "find-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("nudge-project"), withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = try WorkspaceEngine()
        let snapshot = await engine.snapshot()
        let workspace = try #require(snapshot.primaryWorkspace?.id),
            machine = try #require(snapshot.localMachine?.id)
        let setup = try #require(
            await engine.send(
                .shell(
                    parentID: workspace,
                    command: "find() { printf HIJACKED; }; export PATH=/not-a-real-path",
                    directory: directory.path)))
        _ = try await finished(engine, setup)
        let registry = try await engine.actionRegistry(authorize: { _, _, _ in true })
        let result = await registry.invoke(
            .init(
                id: "safe-find", name: "command_run",
                arguments: [
                    "resourceID": .string(machine),
                    "command": .string("find . -type d -name '*nudge*' -print 2>/dev/null"),
                    "directory": .string(directory.path),
                ]), context: .init(workspaceID: workspace, origin: .model, ownerID: workspace))
        guard case .object(let receipt) = result.content,
            let operation = receipt["operationID"]?.string
        else {
            Issue.record("Find did not start")
            await engine.shutdown()
            return
        }
        let found = try await finished(engine, operation)
        #expect(found.status == .complete)
        #expect(found.output.contains("./nudge-project"))
        #expect(!found.output.contains("HIJACKED"))
        #expect(found.execution?.sessionID == nil)
        let shadow = try #require(
            await engine.send(
                .shell(parentID: workspace, command: "type -t find", directory: directory.path)))
        #expect(try await finished(engine, shadow).output.contains("function"))
        await engine.shutdown()
    }
    @Test func shellFrameTreatsCommandIdentityAsData() async throws {
        let session = BashSession(), recorded = RecordedShellEvents()
        let reader = Task {
            for await event in session.events { await recorded.record(event) }
        }
        defer {
            reader.cancel()
            Task { await session.close() }
        }
        try await session.start(host: nil, directory: "/tmp")
        for invalidID in ["", "ready", "has\tseparator", "has\nnewline", "has\u{1f}terminator"] {
            await #expect(throws: WorkspaceError.self) {
                try await session.enqueue(id: invalidID, command: "true")
            }
        }
        let id = "id'; printf STING_FRAME_CANARY; # %s"
        try await session.enqueue(id: id, command: "printf actual-output; false")
        try await session.enqueue(id: "next", command: "true")
        for _ in 0..<200 {
            if await recorded.completed["next"] != nil { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await recorded.completed[id] == 1)
        #expect(await recorded.completed["next"] == 0)
        #expect(await recorded.output == "actual-output")
        await session.close()
    }
    @Test func messageFirstNotebookKeepsOneRootAndBackendWhenReopened() async throws {
        let engine = try WorkspaceEngine(), requests = NotebookRequests()
        let machine = try #require(await engine.snapshot().localMachine?.id)
        await engine.configureModel(
            id: "notebook-fixture", provider: NotebookModel(requests: requests))
        let reply = try #require(
            await engine.send(
                .send(parentID: machine, text: "Help me work here", providerID: "notebook-fixture"))
        )
        _ = try await finished(engine, reply)
        let before = try #require(
            SessionSurface(submittedID: reply, snapshot: await engine.snapshot()))
        let first = try #require(
            await engine.send(
                .shell(
                    parentID: reply,
                    command: "cd /tmp; export STING_REOPEN=one-notebook; printf saved-value",
                    directory: "/")))
        let command = try await finished(engine, first)
        let after = try #require(
            SessionSurface(
                submittedID: first, snapshot: await engine.snapshot(), continuing: before))
        #expect(before.resourceID == after.resourceID)
        let shell = try #require(command.execution?.sessionID)
        // Reopen the original AI cell, rather than the latest command or shell.
        let reopened = try #require(
            SessionSurface(submittedID: reply, snapshot: await engine.snapshot()))
        #expect(reopened.shellID == shell)
        let second = try #require(
            await engine.send(
                .shell(
                    parentID: reply, command: "printf '%s:%s' \"$STING_REOPEN\" \"$PWD\"",
                    directory: "/")))
        let result = try await finished(engine, second)
        #expect(result.execution?.sessionID == shell && result.output.contains("one-notebook:/tmp"))
        // A plain daemon client also receives the session's shell context.
        let next = try #require(
            await engine.send(
                .send(parentID: second, text: "Explain the output", providerID: "notebook-fixture"))
        )
        _ = try await finished(engine, next)
        let history = await requests.turns
        #expect(
            history.last?.contains(where: {
                $0.content.contains("saved-value") && $0.content.contains("one-notebook:/tmp")
            }) == true)
        let snapshot = await engine.snapshot()
        #expect(SessionIdentity.shells(for: next, snapshot: snapshot).count == 1)
        let root = try #require(snapshot.node(before.resourceID))
        let cells = Notebook(root: root, snapshot: snapshot, includeRoot: true).cells
        #expect(cells.filter { if case .command = $0 { true } else { false } }.count == 2)
        #expect(cells.contains { $0.node.id == reply } && cells.contains { $0.node.id == next })
        let nested = try #require(
            await engine.send(
                .create(parentID: root.id, title: "Separate subchat", content: .conversation)))
        let isolated = try #require(
            await engine.send(
                .shell(
                    parentID: nested, command: "printf '%s' \"${STING_REOPEN-unset}\"",
                    directory: "/tmp")))
        let isolatedResult = try await finished(engine, isolated)
        #expect(
            isolatedResult.execution?.sessionID != shell && isolatedResult.output.contains("unset"))
        #expect(SessionIdentity.shells(for: next, snapshot: await engine.snapshot()).count == 1)
        await engine.shutdown()
    }
    private func finished(_ engine: WorkspaceEngine, _ id: String) async throws -> ResourceNode {
        for _ in 0..<300 {
            if let node = await engine.snapshot().node(id), node.status != .running { return node }
            try await Task.sleep(for: .milliseconds(10))
        }
        let state = await engine.snapshot()
        let node = state.node(id)
        throw WorkspaceError.invalid(
            "Shell command did not finish: \(node?.title ?? id); output=\(node?.output ?? ""); session=\(state.node(node?.execution?.sessionID)?.output ?? "")"
        )
    }
    @Test func chatOwnsLiveShellAndReopeningPreservesState() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        let initial = await engine.snapshot(), machine = try #require(initial.localMachine?.id)
        let chat = try #require(
            await engine.send(
                .create(
                    parentID: initial.primaryWorkspace?.id, title: "Work", content: .conversation)))
        let first = try #require(
            await engine.send(
                .shell(
                    parentID: chat,
                    command: "cd /tmp; export STING_SESSION_VALUE='remembered'; printf 'first'",
                    directory: "/", executionTargetID: machine)))
        let done = try await finished(engine, first)
        #expect(done.status == .complete && done.output.contains("first"))
        let sessionID = try #require(done.execution?.sessionID)
        let session = try #require(await engine.snapshot().node(sessionID))
        #expect(session.parentID == chat && session.status == .running)
        #expect(session.execution?.targetID == machine)
        let second = try #require(
            await engine.send(
                .shell(
                    parentID: first, command: "printf '%s:%s' \"$STING_SESSION_VALUE\" \"$PWD\"",
                    directory: "/", executionTargetID: machine)))
        let result = try await finished(engine, second)
        #expect(result.output.contains("remembered:/tmp"))
        #expect(result.parentID == sessionID)
        _ = try await engine.send(.cancel(id: sessionID))
        #expect(await engine.snapshot().node(sessionID)?.status == .cancelled)
        // A stopped shell starts fresh; it never pretends to restore its old environment.
        let fresh = try #require(
            await engine.send(
                .shell(
                    parentID: first, command: "printf '%s' \"${STING_SESSION_VALUE-unset}\"",
                    directory: "/", executionTargetID: machine)))
        let freshResult = try await finished(engine, fresh)
        #expect(
            freshResult.execution?.sessionID != sessionID && freshResult.output.contains("unset"))
        let exiting = try #require(
            await engine.send(
                .shell(
                    parentID: fresh, command: "exit 0", directory: "/", executionTargetID: machine))
        )
        #expect(try await finished(engine, exiting).status == .complete)
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: file)
        let history = await restored.snapshot()
        #expect(history.node(sessionID)?.output.contains("remembered:/tmp") == true)
        #expect(history.node(first)?.execution?.sessionID == sessionID)
        #expect(history.node(sessionID)?.status != .running)
        await restored.shutdown()
    }
    @Test func shellAndModelShareNotebookHistoryAndKeepShellState() async throws {
        let engine = try WorkspaceEngine(), initial = await engine.snapshot()
        let chat = try #require(
            await engine.send(
                .create(
                    parentID: initial.primaryWorkspace?.id, title: "Notebook",
                    content: .conversation)))
        let first = try #require(
            await engine.send(
                .shell(
                    parentID: chat,
                    command: "cd /tmp; export STING_NOTEBOOK_VALUE=retained; printf first-cell",
                    directory: "/")))
        let firstResult = try await finished(engine, first)
        let shell = try #require(firstResult.execution?.sessionID)
        let requests = NotebookRequests()
        await engine.configureModel(
            id: "notebook-fixture", provider: NotebookModel(requests: requests))
        let reply = try #require(
            await engine.send(
                .send(
                    parentID: shell, text: "ls please", providerID: "notebook-fixture",
                    contextIDs: [shell])))
        _ = try await finished(engine, reply)
        let second = try #require(
            await engine.send(
                .shell(
                    parentID: reply, command: "printf '%s:%s' \"$STING_NOTEBOOK_VALUE\" \"$PWD\"",
                    directory: "/")))
        let secondResult = try await finished(engine, second)
        #expect(secondResult.execution?.sessionID == shell)
        #expect(secondResult.output.contains("retained:/tmp"))
        let followup = try #require(
            await engine.send(
                .send(
                    parentID: shell, text: "Explain that result", providerID: "notebook-fixture",
                    contextIDs: [shell])))
        _ = try await finished(engine, followup)
        let history = await requests.turns
        #expect(history.count == 2)
        #expect(history[0].contains { $0.content.contains("first-cell") })
        #expect(
            history[1].contains { $0.role == .assistant && $0.content.contains("shell is ready") })
        let snapshot = await engine.snapshot(), root = try #require(snapshot.node(chat))
        let notebook = Notebook(root: root, snapshot: snapshot)
        #expect(notebook.cells.filter { if case .command = $0 { true } else { false } }.count == 2)
        #expect(notebook.cells.contains { $0.node.id == reply })
        let firstSurface = try #require(SessionSurface(submittedID: first, snapshot: snapshot))
        let replySurface = try #require(
            SessionSurface(submittedID: reply, snapshot: snapshot, continuing: firstSurface))
        #expect(firstSurface.resourceID == replySurface.resourceID && replySurface.shellID == shell)
        #expect(SessionSurface(submittedID: reply, snapshot: snapshot)?.shellID == shell)
        #expect(ConversationContinuation.parent(for: shell, snapshot: snapshot) == followup)
        await engine.shutdown()
    }
    @Test func toolCommandBelongsToCallingChatAndExecutionStaysSeparate() async throws {
        let engine = try WorkspaceEngine(), initial = await engine.snapshot()
        let workspace = try #require(initial.primaryWorkspace?.id),
            machine = try #require(initial.localMachine?.id)
        let chat = try #require(
            await engine.send(.create(parentID: workspace, title: "Caller", content: .conversation))
        )
        let registry = try await engine.actionRegistry(authorize: { _, _, _ in true })
        let result = await registry.invoke(
            .init(
                id: "call", name: "command_run",
                arguments: [
                    "resourceID": .string(machine), "command": .string("printf nested"),
                    "directory": .string("/tmp"),
                ]), context: .init(workspaceID: workspace, origin: .model, ownerID: chat))
        #expect(!result.isError)
        guard case .object(let fields) = result.content else {
            Issue.record("Missing operation")
            return
        }
        let id = try #require(fields["operationID"]?.string)
        let command = try await finished(engine, id), snapshot = await engine.snapshot()
        #expect(snapshot.ancestors(of: id).contains(where: { $0.id == chat }))
        #expect(command.execution?.targetID == machine)
        #expect(command.output.contains("nested"))
        // The next assistant turn shares this chat's shell while retaining its origin.
        let turn = try #require(
            await engine.send(
                .create(
                    parentID: chat, title: "Next reply",
                    content: .message(role: .assistant, body: "Continue"))))
        let next = await registry.invoke(
            .init(
                id: "call2", name: "command_run",
                arguments: [
                    "resourceID": .string(machine), "command": .string("pwd"),
                    "directory": .string("/"),
                ]), context: .init(workspaceID: workspace, origin: .model, ownerID: turn))
        guard case .object(let nextFields) = next.content else {
            Issue.record("Missing next operation")
            return
        }
        let nextID = try #require(nextFields["operationID"]?.string),
            nextCommand = try await finished(engine, nextID)
        #expect(nextCommand.execution?.sessionID == command.execution?.sessionID)
        #expect(nextCommand.execution?.originID == turn && nextCommand.output.contains("/tmp"))
        await engine.shutdown()
    }
    @Test func runningShellStreamsAndCancellationStopsItsChildren() async throws {
        let engine = try WorkspaceEngine(), initial = await engine.snapshot()
        let id = try #require(
            await engine.send(
                .shell(
                    parentID: initial.primaryWorkspace?.id,
                    command: "printf 'streamed\\n'; sleep 30 & printf '%s\\n' \"$!\"; wait",
                    directory: "/tmp")))
        var childPID: Int32?
        for _ in 0..<200 {
            let output = await engine.snapshot().node(id)?.output ?? ""
            let lines = output.split(separator: "\n")
            childPID = lines.compactMap { Int32($0) }.first
            if childPID != nil {
                #expect(output.contains("streamed"))
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let pid = try #require(childPID)
        _ = try await engine.send(.cancel(id: id))
        #expect(await engine.snapshot().node(id)?.status == .cancelled)
        for _ in 0..<100 {
            if kill(pid, 0) != 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(kill(pid, 0) != 0)
        await engine.shutdown()
    }
    @Test func continuationStopsCyclicExecutionLinksAndFollowsLongHistory() throws {
        var first = ResourceNode(id: "first", title: "First", content: .process(command: "pwd"))
        var second = ResourceNode(id: "second", title: "Second", content: .process(command: "ls"))
        first.execution = .init(targetID: nil, directory: ".", sessionID: second.id)
        second.execution = .init(targetID: nil, directory: ".", sessionID: first.id)
        let cycle = WorkspaceSnapshot(nodes: [first, second])
        try cycle.validate()
        #expect(ConversationContinuation.parent(for: first.id, snapshot: cycle) == first.id)

        var nodes = (0..<1_000).map { offset in
            var node = ResourceNode(
                id: "shell-\(offset)", title: "Shell", content: .process(command: "pwd"))
            node.execution = .init(targetID: nil, directory: ".", sessionID: "shell-\(offset + 1)")
            return node
        }
        nodes.append(.init(id: "shell-1000", title: "Chat", content: .conversation))
        nodes.append(
            .init(
                id: "answer", parentID: "shell-1000", title: "Reply",
                content: .message(role: .assistant, body: "Ready")))
        let history = WorkspaceSnapshot(nodes: nodes)
        #expect(ConversationContinuation.parent(for: "shell-0", snapshot: history) == "answer")
    }

    @Test func replyBranchAndExplicitDraftTargetAreIndependentOfNavigation() throws {
        let chat = ResourceNode(id: "chat", title: "Chat", content: .conversation)
        let user = ResourceNode(
            id: "u", parentID: "chat", title: "Question", content: .message(role: .user, body: "Hi")
        )
        let answer = ResourceNode(
            id: "a", parentID: "u", title: "Answer",
            content: .message(role: .assistant, body: "Hello"))
        let later = ResourceNode(
            id: "next", parentID: "a", title: "Later", content: .message(role: .user, body: "Next"))
        var state = WorkspaceSnapshot(nodes: [chat, user, answer, later])
        #expect(ConversationContinuation.parent(for: "u", snapshot: state) == "a")
        #expect(ConversationContinuation.parent(for: "a", snapshot: state) == "a")
        #expect(ConversationContinuation.parent(for: "chat", snapshot: state) == "next")
        state.nodes.append(
            .init(
                id: "alternative", parentID: "u", title: "Alternative",
                content: .message(role: .assistant, body: "Other")))
        #expect(ConversationContinuation.parent(for: "u", snapshot: state) == "u")
        var context = ComposerDraftContext()
        let draft = context.retarget(
            parentID: "a", reference: .init(id: "a", title: "Answer"),
            draft: NSAttributedString(string: "Existing draft"), hasAttachments: false)
        #expect(context.parentID == "a" && draft.string == "Existing draft")
        #expect(
            context.follow(parentID: "next", reference: nil, draft: draft, hasAttachments: false)
                == nil)
        #expect(context.parentID == "a")
    }
}
