import Foundation
import Testing
import StingRuntime
import StingProviders

struct InputDetectionTests {
    @Test func realCommandsRunAndUnrecognizedTextGoesToModel() {
        for command in [
            "ls -la", "pwd", "cd /", "export VALUE=test", "echo what can I do here",
        ] {
            #expect(InputRouter.route(command, path: "/usr/bin:/bin") == .shell, "Command: \(command)")
        }
        for request in [
            "hi what model are you", "hhi", "hello", "hey, what model are you",
            "not_a_real_command_98765 arg", "./missing-script-98765 arg",
            "what can i do here", "what is the capital of rfrance",
            "what is the capital of rfrance $ what can i do here", "i want to add line numbers",
            "show me the failing tests", "fix this bug", "ls please", "how do I build this",
        ] {
            #expect(InputRouter.route(request, path: "/usr/bin") == .model)
        }
    }

    @Test func automaticTabRecognizesIncompleteCommandNamesAndPaths() {
        for input in ["gi", "lsl", "./bui", "../bui", "~/bin/bui", "/usr/bi"] {
            #expect(InputRouter.isPartialCommand(input))
        }
        for input in ["", "hello", "tell me more", "ls please"] {
            #expect(!InputRouter.isPartialCommand(input))
        }
        #expect(InputRouter.shellLookupName("lsl -a") == "lsl")
        #expect(InputRouter.shellLookupName("help me") == nil)
    }

    @Test func shellKeywordsAndLiteralOperandsRemainCommands() {
        for command in [
            "if true; then echo yes; fi", "for f in *; do echo \"$f\"; done",
            "while false; do echo done; done", "case x in x) echo yes;; esac",
            "time printf hello", "function hello() { printf hello; }", "hello() { printf hello; }", "(echo hello)",
            "where git", "which ls", "type echo", "help", "read answer", "trap ':' EXIT",
            "echo please", "printf 'what is this'", "ls 'please'", "ls -- please",
            "command echo please", "VALUE=test echo hello",
        ] {
            #expect(InputRouter.route(command, path: "/usr/bin:/bin") == .shell, "Command: \(command)")
        }
        for request in ["help me", "where is my project", "ls please", "pwd and explain the result"] {
            #expect(InputRouter.route(request, path: "/usr/bin:/bin") == .model, "Request: \(request)")
        }
    }

    @Test func commandLookupHandlesPathsWithoutRunningAnything() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("executed")
        let script = directory.appendingPathComponent("custom tool")
        try "#!/bin/sh\ntouch '\(marker.path)'\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        for command in ["'./custom tool'", "./custom\\ tool", "'custom tool'"] {
            #expect(InputRouter.route(command, path: directory.path, directory: directory.path) == .shell)
            #expect(try await InputRouter.resolvedRoute(command, configuration: .cleanBash,
                path: directory.path, directory: directory.path) == .shell)
        }
        #expect(InputRouter.route(directory.path, path: "") == .model)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func automaticRoutingValidatesSyntaxBeforeChoosingExecution() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker) }
        for command in ["echo 'unfinished", "if true; then", "echo hello |"] {
            #expect(try await InputRouter.resolvedRoute(command, configuration: .cleanBash) == .model)
        }
        #expect(try await InputRouter.resolvedRoute("hi what model are you", configuration: .cleanBash) == .model)
        #expect(try await InputRouter.resolvedRoute("echo $(touch '\(marker.path)')", configuration: .cleanBash) == .shell)
        #expect(try await InputRouter.resolvedRoute("if true; then echo yes; fi", configuration: .cleanBash) == .shell)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func questionWordsStayMessagesEvenWhenAnExecutableHasThatName() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let command = directory.appendingPathComponent("what")
        try "#!/bin/sh\nexit 0\n".write(to: command, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: command.path)
        for question in ["what is this", "what iw this", "what model are you"] {
            #expect(try await InputRouter.resolvedRoute(question, configuration: .cleanBash,
                path: directory.path, directory: directory.path) == .model)
        }
        #expect(InputRouter.route("\(command.path) file", path: directory.path) == .shell)
    }

    @Test func liveTerminalCannotBypassAutomaticRouting() {
        #expect(!InputRouter.acceptsTerminalInput(overrideRoute: nil))
        #expect(!InputRouter.acceptsTerminalInput(overrideRoute: .model))
        #expect(InputRouter.acceptsTerminalInput(overrideRoute: .shell))
    }

    @Test func syntaxChecksRejectBrokenShellWithoutExecutingValidCommands() async throws {
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker) }
        for shell in [
            ShellConfiguration.cleanBash,
            ShellConfiguration(executable: "/bin/zsh", startupFiles: false),
        ] {
            guard FileManager.default.isExecutableFile(atPath: shell.executable) else { continue }
            try await ShellSyntax.validate(
                "echo $(touch '\(marker.path)'); touch '\(marker.path)'", configuration: shell)
            #expect(!FileManager.default.fileExists(atPath: marker.path))
            await #expect(throws: (any Error).self) {
                try await ShellSyntax.validate("echo 'unfinished", configuration: shell)
            }
            // Valid shell grammar is not proof of command intent.
            try await ShellSyntax.validate("what can i do here", configuration: shell)
        }
    }
}
