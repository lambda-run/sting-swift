import Testing
import StingProtocol
@testable import StingRuntime

struct ChatContextCompactionTests {
    @Test func compactsOnlyInferenceAndPreservesPairsAndCurrentIntent() {
        let system = ModelTurn(role: .system, content: "system")
        let developer = ModelTurn(role: .developer, content: "workspace rules")
        let user = ModelTurn(role: .user, content: "current goal")
        let call = ModelTurn(role: .assistant, toolCalls: [.init(id: "recent", name: "read", arguments: [:])])
        let reply = ModelTurn(role: .tool, toolResults: [.init(callID: "recent", content: .string("evidence"))])
        let short = [system, user, call, reply]
        #expect(ChatContextCompaction.messages(short) == short)
        let oldCall = ModelTurn(role: .assistant, toolCalls: [.init(id: "old", name: "old", arguments: [:])])
        let oldReply = ModelTurn(role: .tool, toolResults: [.init(callID: "old", content: .string(String(repeating: "•", count: 40_000)))])
        for history in [[system, oldCall, oldReply, developer, user, call, reply],
            [system, developer, user, oldCall, oldReply, call, reply]] {
            let request = ChatContextCompaction.messages(history)
            #expect(request.contains(system) && request.contains(developer))
            #expect(request.last { $0.role == .user } == user)
            #expect(request.suffix(2).elementsEqual([call, reply]))
            #expect(!request.contains(oldCall) && !request.contains(oldReply))
            #expect(request.contains { $0.content.contains("compacted") })
            #expect(history.contains(oldReply))
        }
    }
}
