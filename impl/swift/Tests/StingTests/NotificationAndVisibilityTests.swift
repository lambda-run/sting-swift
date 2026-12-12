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
    @Test func replayingABurstKeepsTheNewestRowsRead() {
        let running = WorkspaceSnapshot(
            nodes: (0..<101).map {
                ResourceNode(
                    id: String($0), title: "Build", content: .process(command: "test"),
                    status: .running)
            })
        var done = running
        for i in done.nodes.indices { done.nodes[i].status = .complete }
        var inbox = NotificationInbox()
        inbox.recordTransitions(from: running, to: done)
        inbox.markAllRead()
        let retained = inbox.notices.map(\.id)
        #expect(retained.count == 100)
        #expect(inbox.notices.first?.resourceID == "100")
        #expect(inbox.notices.last?.resourceID == "1")
        inbox.recordTransitions(from: running, to: done)
        #expect(retained == inbox.notices.map(\.id))
        #expect(inbox.unreadCount == 0)
    }
    @Test func approvalsOutliveHistoryAndKeepTheirIdentity() throws {
        let spec = ActionSpec(
            name: "build", description: "Run tests", effect: .process, fields: [:])
        var snapshot = WorkspaceSnapshot()
        snapshot.hostRequests = (0..<101).map { id in
            HostRequest(
                id: String(id), operationID: "job-\(id)",
                kind: .approval(
                    spec: spec, call: ActionCall(id: "call-\(id)", name: "build", arguments: [:]),
                    workspaceID: "w"))
        }
        var inbox = NotificationInbox()
        inbox.recordTransitions(from: WorkspaceSnapshot(), to: snapshot)
        let original = inbox.notices.map(\.id)
        #expect(original.count == 101)
        inbox.recordTransitions(from: snapshot, to: snapshot)
        #expect(inbox.notices.map(\.id) == original)

        let local = inbox.record(key: .localApproval(), kind: .approval, title: "Local")
        for _ in 0..<150 { inbox.record(key: .unique(), kind: .finished, title: "Done") }
        inbox.markAllRead()
        inbox.dismiss(local)
        inbox.dismiss(Set(original))
        #expect(inbox.badge == .approvals(102))
        #expect(inbox.badge.text == "99+")
        #expect(inbox.notices.filter { $0.kind == .approval }.count == 102)
        #expect(inbox.notices.filter { $0.kind == .finished }.count == 100)
        #expect(inbox.unreadCount == 0)

        var restored = try JSONDecoder().decode(
            NotificationInbox.self, from: JSONEncoder().encode(inbox))
        restored.recordTransitions(from: WorkspaceSnapshot(), to: WorkspaceSnapshot())
        #expect(restored.notices.count == 100)
        #expect(restored.notices.allSatisfy { $0.kind != .approval || $0.resolved })
    }
    @Test func sameActionInTwoProjectsShowsWhichProjectIsWaiting() throws {
        let name = BuiltinAction.commandRun.rawValue
        let spec = ActionSpec(
            name: name, description: "Run a command", effect: .process, fields: [:])
        var snapshot = WorkspaceSnapshot()
        snapshot.hostRequests = ["Lake", "Hill"].map { project in
            let operation = project + "-job"
            snapshot.nodes.append(
                .init(id: project, title: project, content: .project(path: "/" + project)))
            snapshot.nodes.append(
                .init(id: operation, parentID: project, title: "Build", content: .conversation))
            return HostRequest(
                id: project, operationID: operation,
                kind: .approval(
                    spec: spec, call: .init(id: operation, name: name, arguments: [:]),
                    workspaceID: project))
        }
        var inbox = NotificationInbox()
        let index = WorkspaceIndex(snapshot)
        inbox.recordTransitions(from: WorkspaceSnapshot(), to: snapshot, index: index)
        #expect(
            inbox.orderedNotices.map { $0.heading(in: index) } == [
                "Run command? · Hill", "Run command? · Lake",
            ])
    }
    @Test func reviewCanOnlyAnswerTheVisibleLiveRequest() throws {
        let spec = ActionSpec(
            name: "build", description: "Run tests", effect: .process, fields: [:])
        var snapshot = WorkspaceSnapshot()
        snapshot.hostRequests = ["alpha", "beta"].map { project in
            let call = ActionCall(
                id: project, name: "build", arguments: ["folder": .string(project)])
            return HostRequest(
                id: project, operationID: project,
                kind: .approval(spec: spec, call: call, workspaceID: "w"))
        }
        var inbox = NotificationInbox()
        inbox.recordTransitions(from: WorkspaceSnapshot(), to: snapshot)
        let alpha = try #require(inbox.notices.first { $0.key == .approval("alpha") })
        let beta = try #require(inbox.notices.first { $0.key == .approval("beta") })
        let all: Set = [alpha.id, beta.id]
        #expect(inbox.decisionIDs(selected: all, reviewing: nil) == all)
        #expect(inbox.decisionIDs(selected: all, reviewing: alpha.id) == [alpha.id])
        let prompt = try #require(snapshot.approvalPrompt(for: alpha))
        #expect(prompt.message.contains("alpha") && !prompt.message.contains("beta"))
        #expect(!alpha.detail.contains("alpha"))

        let old = snapshot
        snapshot.hostRequests?.removeFirst()
        inbox.recordTransitions(from: old, to: snapshot)
        #expect(snapshot.approvalPrompt(for: alpha) == nil)
        #expect(inbox.decisionIDs(selected: all, reviewing: alpha.id).isEmpty)
        #expect(inbox.decisionIDs(selected: all, reviewing: nil) == [beta.id])
        #expect(inbox.badge == .approvals(1))
    }
    @Test func removalReviewListsOnlyTheSelectedTargets() throws {
        let files = ["alpha", "beta", "gamma"].map {
            ResourceNode(id: $0, title: $0, content: .artifact(path: "/tmp/" + $0))
        }
        let name = BuiltinAction.resourceRemove.rawValue
        let prompt = ApprovalPrompt(
            spec: ActionSpec(name: name, description: "Remove", effect: .process, fields: [:]),
            call: ActionCall(
                id: "call", name: name,
                arguments: [
                    ActionField.resourceIDs.rawValue: .array([.string("alpha"), .string("gamma")])
                ]),
            operationID: "op", snapshot: WorkspaceSnapshot(nodes: files))
        #expect(prompt.removal != nil)
        #expect(prompt.message.contains("/tmp/alpha"))
        #expect(prompt.message.contains("/tmp/gamma"))
        #expect(!prompt.message.contains("/tmp/beta"))
    }
    @Test func onlyPendingApprovalsRequestHumanAttention() {
        var inbox = NotificationInbox()
        let pending = inbox.record(key: "pending", kind: .approval, title: "Pending", read: true)
        inbox.record(key: "stale", kind: .approval, title: "Stale approval")
        inbox.record(key: "failure", kind: .failed, title: "Failed")
        let review = inbox.record(key: "review", kind: .review, title: "Review")
        inbox.record(key: "finished", kind: .finished, title: "Finished")
        inbox.record(key: "connection", kind: .connection, title: "Connected")

        inbox.recordTransitions(
            from: WorkspaceSnapshot(), to: WorkspaceSnapshot(), activeLocalApproval: "pending")
        #expect(inbox.orderedNotices.first?.id == pending)
        #expect(inbox.badge == .approvals(1))
        #expect(inbox.badge.label == "1 awaiting approval")

        inbox.markRead(review)
        inbox.resolve(key: "pending")
        #expect(inbox.badge == .unread(3))
        #expect(inbox.notices.count == 6 && inbox.unreadCount == 3)
        inbox.record(key: "old-error", kind: .error, title: "Needs attention", detail: "Disk full")
        #expect(inbox.notices.first?.displayTitle == "Workspace error")
        #expect(!inbox.badge.needsDecision)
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
    @Test func failedCommandNoticePreservesTheCauseAfterLongOutput() {
        let running = ResourceNode(
            id: "job", title: "python3\nimport csv", content: .process(command: "python3"),
            status: .running)
        var failed = running
        failed.status = .failed
        failed.output =
            String(repeating: "Reading row\n", count: 300) + "KeyError: 'name'\nCleanup complete"
        var inbox = NotificationInbox()
        inbox.recordTransitions(
            from: WorkspaceSnapshot(nodes: [running]), to: WorkspaceSnapshot(nodes: [failed]))
        #expect(inbox.notices.first?.detail == "KeyError: 'name'")
        #expect(inbox.notices.first?.title == "Failed: python3")
        #expect(inbox.unreadCount == 1 && !inbox.badge.needsDecision)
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
    @Test(arguments: [240.0, 320, 620, 1200, 1728])
    func badgeLeavesTheMarkVisible(width: Double) throws {
        var state = CanvasState()
        state.avatarNormalPath = "mark.png"
        state.notificationBadge = .approvals(101)
        var list = DisplayList(width: width, height: WorkspaceChrome.height)
        WorkspaceChrome.draw(width: width, state: state, into: &list)
        let logo = try #require(
            list.commands.compactMap { command -> Rect? in
                if case .tintedImage(let rect, _, _) = command { return rect }
                return nil
            }.first)
        let badge = try #require(
            list.commands.compactMap { command -> Rect? in
                if case .centerText(let rect, "99+", _, _, _) = command { return rect }
                return nil
            }.first)
        let target = try #require(list.hits.first { $0.action == .attention }?.rect)
        #expect(target.x <= logo.x && logo.x + logo.width <= badge.x)
        #expect(badge.x + badge.width <= target.x + target.width)
        #expect(target.x + target.width <= width)
    }
    @Test func attentionBrandKeepsWordmarkCleanAndCountOnLogo() throws {
        var state = CanvasState()
        state.notificationBadge = .approvals(3)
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
        #expect(mark.x + mark.width / 2 == 550)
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
        #expect(
            list.hits.contains {
                $0.action == .attention
                    && $0.accessibility.label == "Notifications, 3 awaiting approval"
            })
        #expect(!list.hits.contains { $0.action == .notifications || $0.action == .palette })
        state.notificationBadge = .unread(0)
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
