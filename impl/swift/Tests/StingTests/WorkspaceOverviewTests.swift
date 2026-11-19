import Foundation
import Testing
import StingProtocol
import StingRender

struct WorkspaceOverviewTests {
    @Test func countsRecordedUsageWithoutAggregatesOrToolCalls() {
        var reply = ResourceNode(
            title: "Reply", content: .message(role: .assistant, body: "Done"), status: .complete,
            metrics: Metrics(tokens: 240))
        let now = Date(timeIntervalSince1970: 100_000)
        reply.updatedAt = now.addingTimeInterval(-3_600)
        var demo = reply
        demo.isDemo = true
        let parent = ResourceNode(
            title: "Agent", content: .agent(provider: "test"), metrics: Metrics(tokens: 900))
        let user = ResourceNode(
            title: "User", content: .message(role: .user, body: "Hello"),
            metrics: Metrics(tokens: 50))
        let overview = WorkspaceOverview(
            snapshot: WorkspaceSnapshot(nodes: [reply, demo, parent, user]), now: now)
        #expect(overview.tokens == 240)
        #expect(overview.repliesByHour[22] == 1)
        #expect(overview.repliesByHour.reduce(0, +) == 1)
        #expect(WorkspaceOverview(snapshot: WorkspaceSnapshot()).tokens == nil)
    }

    @Test func distinguishesKnownHostsFromActiveRemoteSessions() {
        let local = ResourceNode(
            id: "local", title: "Mac", content: .machine(host: .local),
            metrics: Metrics(cpuPercent: 15, memoryBytes: 1_024))
        let remote = ResourceNode(id: "remote", title: "Server", content: .machine(host: "dev"))
        let duplicate = ResourceNode(title: "Same server", content: .machine(host: "dev"))
        var shell = ResourceNode(
            title: "Shell", content: .process(command: "bash"), status: .running)
        shell.execution = ProcessExecution(targetID: remote.id, directory: "/", isSession: true)
        var closed = shell
        closed.status = .complete
        var localShell = shell
        localShell.execution?.targetID = local.id
        let command = ResourceNode(
            title: "Build", content: .process(command: "make"), status: .running)
        let overview = WorkspaceOverview(
            snapshot: WorkspaceSnapshot(nodes: [
                local, remote, duplicate, shell, closed, localShell, command,
            ]))
        #expect(overview.knownHosts == 2)
        #expect(overview.sshSessions == 1)
        #expect(overview.runningCommands == 1)
        #expect(overview.cpuPercent == 15)
        #expect(overview.memoryBytes == 1_024)
    }

    @Test func excludesOldAndFutureCompletionsAndPreservesUnknownMetrics() {
        let now = Date(timeIntervalSince1970: 100_000)
        var old = ResourceNode(
            title: "Old", content: .message(role: .assistant, body: ""), status: .complete)
        old.updatedAt = now.addingTimeInterval(-86_400)
        var future = old
        future.updatedAt = now.addingTimeInterval(1)
        var running = old
        running.status = .running
        running.updatedAt = now
        let overview = WorkspaceOverview(
            snapshot: WorkspaceSnapshot(nodes: [old, future, running]), now: now)
        #expect(overview.repliesByHour == Array(repeating: 0, count: 24))
        #expect(overview.respondingModels == 1)
        #expect(overview.cpuPercent == nil && overview.memoryBytes == nil)
    }
}
