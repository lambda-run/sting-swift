import Foundation
import Testing
import StingProtocol
import StingProviders

struct CommandLocationTests {
    @Test func machineLessToolArgumentsInheritTheChatHost() throws {
        let index = WorkspaceIndex(
            .init(nodes: [
                .init(id: "workspace", title: "Workspace", content: .workspace),
                .init(
                    id: "mac", parentID: "workspace", title: "Mac",
                    content: .machine(host: "localhost")),
                .init(
                    id: "ssh", parentID: "workspace", title: "Server",
                    content: .machine(host: "server")),
                .init(id: "chat", parentID: "ssh", title: "Chat", content: .conversation),
            ]))
        let context = ActionContext(
            workspaceID: "workspace", origin: .model, ownerID: "chat", executionTargetID: "ssh")
        #expect(
            try CommandLocation.actionTarget(
                resourceID: "workspace", context: context, index: index,
                localFallback: "/Users/local") == "ssh")
        #expect(
            try CommandLocation.actionTarget(
                resourceID: "mac", context: context, index: index, localFallback: "/Users/local")
                == "mac")
        let inferred = ActionContext(workspaceID: "workspace", origin: .model, ownerID: "chat")
        #expect(
            try CommandLocation.actionTarget(
                resourceID: "workspace", context: inferred, index: index,
                localFallback: "/Users/local") == "ssh")
    }

    @Test func removedExecutionMachineCannotFallBackToLocal() {
        var command = ResourceNode(
            id: "command", title: "Old remote command", content: .process(command: "pwd"))
        command.execution = ProcessExecution(targetID: "removed-server", directory: "/srv/app")
        let index = WorkspaceIndex(.init(nodes: [command]))
        #expect(throws: WorkspaceError.self) {
            try CommandLocation.validated(
                resourceID: "command", index: index, localFallback: "/Users/local")
        }
        let context = ActionContext(
            workspaceID: "command", origin: .model, executionTargetID: "removed-server")
        #expect(throws: WorkspaceError.self) {
            try CommandLocation.actionTarget(
                resourceID: "command", context: context, index: index, localFallback: "/Users/local"
            )
        }
    }

    @Test func workingDirectoryStopsAtTheCorrectMachine() {
        let nodes: [ResourceNode] = [
            .init(id: "mac", title: "Mac", content: .machine(host: "localhost")),
            .init(
                id: "project", parentID: "mac", title: "Project",
                content: .project(path: "/Users/local/code")),
            .init(
                id: "ssh", parentID: "project", title: "Server", content: .machine(host: "server")),
            .init(id: "chat", parentID: "ssh", title: "Chat", content: .conversation),
            .init(
                id: "remote-folder", parentID: "ssh", title: "Folder",
                content: .directory(path: "/srv/app")),
            .init(
                id: "remote-file", parentID: "remote-folder", title: "File",
                content: .textFile(path: "/srv/app/config.json", body: "{}")),
            .init(
                id: "local-file", parentID: "project", title: "File",
                content: .textFile(path: "/Users/local/code/main.swift", body: "")),
        ]
        let index = WorkspaceIndex(.init(nodes: nodes))
        let remote = CommandLocation.resolve(
            resourceID: "chat", index: index, localFallback: "/Users/local")
        #expect(remote.isRemote && remote.host == "server" && remote.directory == ".")
        #expect(
            CommandLocation.resolve(
                resourceID: "remote-file", index: index, localFallback: "/Users/local"
            ).directory == "/srv/app")
        #expect(
            CommandLocation.resolve(
                resourceID: "local-file", index: index, localFallback: "/Users/local"
            ).directory == "/Users/local/code")
        let global = CommandLocation.resolve(
            resourceID: nil, index: index, localFallback: "/Users/local")
        #expect(!global.isRemote && global.directory == "/Users/local")
    }
    @Test func remoteHomeIsExpandedByTheRemoteShellAndQuotedPathsStayLiteral() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-shell-" + UUID().uuidString)
        let nested = directory.appendingPathComponent("space ' and $literal")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func run(_ path: String) throws -> String {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = [
                "-c", SSHCommandProvider.remoteScript(command: "pwd", directory: path),
            ]
            process.environment = ["HOME": directory.path, "PATH": "/usr/bin:/bin"]
            process.currentDirectoryURL = URL(fileURLWithPath: "/")
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
            return String(decoding: data, as: UTF8.self).trimmingCharacters(
                in: .whitespacesAndNewlines)
        }
        #expect(try run(".") == directory.path)
        #expect(try run("~") == directory.path)
        #expect(try run("~/space ' and $literal") == nested.path)
        #expect(try run(nested.path) == nested.path)
    }
}
