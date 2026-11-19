import Foundation
import Testing
import StingProtocol
import StingRender

struct NotificationAndVisibilityTests {
    @Test func composerHidesOnLeaveUnlessRecentlyEdited() {
        var state = ComposerVisibility()
        #expect(state.hideDelay(afterLeavingAt: 100) == 0)
        state.edited(at: 100)
        #expect(state.hideDelay(afterLeavingAt: 102) == 6)
        #expect(state.hideDelay(afterLeavingAt: 108) == 0)
        state.edited(at: 107)
        #expect(state.hideDelay(afterLeavingAt: 109) == 6)
        #expect(state.hideDelay(afterLeavingAt: 120) == 0)
    }
    @Test func inboxKeepsDistinctEventsAndDeduplicatesReplay() throws {
        var inbox = NotificationInbox()
        let first = inbox.record(key: "a", kind: .finished, title: "A")
        let second = inbox.record(key: "b", kind: .failed, title: "B")
        #expect(inbox.record(key: "a", kind: .finished, title: "Replay") == first)
        #expect(inbox.notices.map(\.id) == [second, first] && inbox.unreadCount == 2)
        inbox.markRead(first)
        let restored = try JSONDecoder().decode(
            NotificationInbox.self, from: JSONEncoder().encode(inbox))
        #expect(restored.unreadCount == 1 && restored == inbox)
        inbox.dismiss(second)
        #expect(inbox.unreadCount == 0 && inbox.notices.count == 1)
    }
    @Test func inboxBoundsHistoryAndPreservesNewest() {
        var inbox = NotificationInbox()
        for i in 0..<150 {
            inbox.record(
                key: NoticeKey(rawValue: String(i)), kind: .error,
                title: String(repeating: "x", count: 200),
                detail: String(repeating: "a", count: 3000))
        }
        #expect(inbox.notices.count == 100 && inbox.notices.first?.key == "149")
        #expect(inbox.notices.last?.key == "50")
        #expect(
            inbox.notices.first?.title.count == 160 && inbox.notices.first?.detail.count == 2048)
        inbox.markAllRead()
        #expect(inbox.unreadCount == 0)
    }
    @Test func transitionsTrackBackgroundCompletionAndResolveApprovals() {
        let running = ResourceNode(
            id: "job", title: "Build", content: .process(command: "test"), status: .running)
        var finished = running
        finished.status = .complete
        var inbox = NotificationInbox()
        inbox.recordTransitions(
            from: WorkspaceSnapshot(nodes: [running]), to: WorkspaceSnapshot(nodes: [finished]))
        #expect(inbox.unreadCount == 1 && inbox.notices.first?.resourceID == "job")
        inbox.recordTransitions(
            from: WorkspaceSnapshot(nodes: [finished]), to: WorkspaceSnapshot(nodes: [finished]))
        #expect(inbox.notices.count == 1)
        inbox.markResourceRead("job")
        #expect(inbox.unreadCount == 0)
        let spec = ActionSpec(
            name: "test", description: "Run a test", effect: .process, fields: [:])
        var pending = WorkspaceSnapshot(nodes: [running])
        pending.hostRequests = [
            HostRequest(
                id: "request", operationID: "job",
                kind: .approval(
                    spec: spec, call: ActionCall(id: "c", name: "test", arguments: [:]),
                    workspaceID: "w"))
        ]
        inbox.recordTransitions(from: WorkspaceSnapshot(), to: pending)
        #expect(inbox.unreadCount == 1)
        inbox.recordTransitions(from: pending, to: WorkspaceSnapshot(nodes: [running]))
        #expect(inbox.unreadCount == 0)
        #expect(inbox.notices.first?.resolved == true)
    }
    @Test func observedCompletionAndToolAuditsDoNotCreateUnreadNoise() {
        let parent = ResourceNode(
            id: "answer", title: "Model", content: .message(role: .assistant, body: ""),
            status: .running)
        var tool = ResourceNode(
            id: "tool", parentID: "answer", title: "Read", content: .message(role: .tool, body: ""),
            status: .running)
        tool.actionCall = ActionCall(id: "t", name: "resource_read", arguments: [:])
        var complete = parent
        complete.status = .complete
        var completeTool = tool
        completeTool.status = .complete
        var inbox = NotificationInbox()
        inbox.recordTransitions(
            from: WorkspaceSnapshot(nodes: [parent, tool]),
            to: WorkspaceSnapshot(nodes: [complete, completeTool]), viewedResourceID: "answer")
        #expect(inbox.unreadCount == 0 && inbox.notices.count == 1)
    }
    @Test func attentionBrandKeepsWordmarkCleanAndCountOnLogo() throws {
        var state = CanvasState()
        state.avatarState = .attention
        state.unreadCount = 3
        let list = WorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(), state: state, width: 1100, height: 700, frames: [:])
        let brand = try #require(
            list.commands.compactMap { command -> (String, Ink)? in
                if case .wordmark(_, let text, let ink) = command { return (text, ink) }
                return nil
            }.first)
        #expect(brand.0 == "STING" && brand.1 == .accent)
        let marks = list.commands.compactMap { command -> Rect? in
            if case .wordmark(let rect, _, _) = command { return rect }
            return nil
        }
        #expect(marks.count == 1)
        let mark = try #require(marks.first)
        #expect(mark.x == 505.0)
        #expect(marks.allSatisfy { $0.y >= 0 && $0.y + $0.height <= WorkspaceChrome.height })
        #expect(
            list.hits.filter { $0.action == .attention }.allSatisfy {
                $0.rect.y + $0.rect.height <= WorkspaceChrome.height
            })
        #expect(
            list.commands.contains {
                if case .centerText(_, let text, _, _, _) = $0 { return text == "3" }
                return false
            })
        #expect(list.hits.contains { $0.action == .attention })
        #expect(!list.hits.contains { $0.action == .notifications || $0.action == .palette })
        state.unreadCount = 0
        state.avatarState = .normal
        let normal = WorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(), state: state, width: 1100, height: 700, frames: [:])
        #expect(
            normal.commands.contains {
                if case .wordmark(_, let text, let ink) = $0 {
                    return text == "STING" && ink == .accent
                }
                return false
            })
    }
}
