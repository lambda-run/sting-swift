import Foundation
import Testing
import StingProtocol
import StingRender

struct ComposerQueueTests {
    @Test func runningAndFinishedMessagesDoNotOccupyThePendingStrip() {
        let statuses: [QueuedMessage.Status] = [.deciding, .waiting, .updating, .interrupting,
            .running, .applied, .complete, .failed, .cancelled]
        let entries = statuses.map { status in
            var entry = QueuedMessage(parentID: "chat", text: status.rawValue, providerID: "test")
            entry.status = status
            return entry
        }
        #expect(ComposerQueue.pending(entries).map(\.status) == [.deciding, .waiting, .updating, .interrupting])
        let onlyRunning = entries.filter { $0.status == .running }
        #expect(ComposerQueue.height(count: ComposerQueue.pending(onlyRunning).count) == 0)
    }

    @Test func fileDiscussionCanBePresentedBeforeTheModelHasAReply() {
        let file = ResourceNode(id: "file", title: "Package.swift", content: .artifact(path: "/tmp/Package.swift"))
        let chat = ResourceNode(id: "chat", parentID: file.id, title: "Review", content: .conversation)
        let snapshot = WorkspaceSnapshot(nodes: [file, chat])
        let queued = QueuedMessage(parentID: chat.id, text: "Review", providerID: "test")
        #expect(queued.resultID == nil)
        #expect(ConversationDestination.existing(for: file.id, snapshot: snapshot) == chat.id)
        #expect(ConversationDestination.presentation(for: queued, snapshot: snapshot) == chat.id)
        #expect(ConversationDestination.queueRoot(for: queued, snapshot: snapshot) == chat.id)
    }

    @Test func legacyFileQueueAndItsReplyUseTheSameDiscussionIdentity() {
        let file = ResourceNode(id: "file", title: "File", content: .note(body: "Source"))
        let user = ResourceNode(id: "question", parentID: file.id, title: "Question", content: .message(role: .user, body: "Question"))
        let reply = ResourceNode(id: "reply", parentID: user.id, title: "Reply", content: .message(role: .assistant, body: "Working"), status: .running)
        let snapshot = WorkspaceSnapshot(nodes: [file, user, reply])
        var queued = QueuedMessage(parentID: file.id, text: "Question", providerID: "test")
        queued.resultID = reply.id
        #expect(ConversationDestination.queueRoot(for: queued, snapshot: snapshot) == user.id)
        #expect(ConversationDestination.presentation(for: queued, snapshot: snapshot) == user.id)
        queued.action = .subtask
        #expect(ConversationDestination.presentation(for: queued, snapshot: snapshot) == nil)
    }

    @Test func rowsSitAboveTheEditorAndRemainBounded() {
        for width in [280.0, 500, 1000] {
            for count in [0, 1, 3, 20] {
                let height = ComposerContentLayout.preferredHeight(width: width, docked: true,
                    attachmentWidths: [100], suggestionCount: 0, hasStatus: false, queueCount: count)
                let layout = ComposerContentLayout(width: width, height: height, docked: true,
                    attachmentWidths: [100], suggestionCount: 0, hasStatus: false, queueCount: count)
                #expect(layout.queue.y + layout.queue.height <= layout.attachments[0].y)
                #expect(layout.editor.height >= 30)
                var list = DisplayList(width: width, height: height)
                let entries = (0..<count).map {
                    QueuedMessage(id: String($0), parentID: "chat", text: "Message \($0)", providerID: "model")
                }
                ComposerQueue.draw(entries, in: layout.queue, into: &list)
                #expect(list.hits.filter { $0.action == .queueMessage }.count == min(3, count))
                #expect(list.hits.allSatisfy { $0.rect.y + $0.rect.height <= layout.editor.y })
            }
        }
    }
    @Test func autoQueueIsOptInAndPersists() throws {
        var settings = UserSettings()
        #expect(!settings.autoQueue)
        settings.autoQueue = true
        #expect(try JSONDecoder().decode(UserSettings.self, from: JSONEncoder().encode(settings)).autoQueue)
        #expect(try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8)).autoQueue == false)
        #expect(MessageQueueAction.allCases.map(\.title) == ["Update", "Wait", "Interrupt", "Subtask"])
    }
}
