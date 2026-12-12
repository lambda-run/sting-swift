import Testing
import StingProtocol
import StingRuntime

struct ActionIdentityTests {
    @Test func replayCannotCrossAuthorizationOrigins() async throws {
        let registry = ActionRegistry(authorize: { _, _, context in
            if case .keyboard = context.origin { return true }
            return false
        })
        try await registry.register(
            ActionSpec(name: "change", description: "Fixture", effect: .workspaceWrite, fields: [:])
        ) { _, _ in
            .string("changed")
        }
        let call = ActionCall(id: "same-id", name: "change", arguments: [:])
        let original = await registry.invoke(
            call, context: ActionContext(workspaceID: "workspace", origin: .keyboard))
        let replay = await registry.invoke(
            call, context: ActionContext(workspaceID: "workspace", origin: .model))
        #expect(!original.isError)
        #expect(replay.isError)
    }

    @Test func contextIdentityPreservesFieldBoundariesAndOptionalValues() async throws {
        let contexts: [(ActionContext, ActionContext)] = [
            (
                .init(workspaceID: "a\0b", origin: .model, ownerID: "c"),
                .init(workspaceID: "a", origin: .model, ownerID: "b\0c")
            ),
            (
                .init(workspaceID: "a", origin: .model),
                .init(workspaceID: "a", origin: .model, ownerID: "")
            ),
            (
                .init(workspaceID: "a", origin: .model),
                .init(workspaceID: "a", origin: .model, executionTargetID: "")
            ),
        ]
        for (index, pair) in contexts.enumerated() {
            let registry = ActionRegistry()
            try await registry.register(
                ActionSpec(name: "read", description: "Fixture", effect: .read, fields: [:])
            ) { _, _ in
                .string("result")
            }
            let call = ActionCall(id: "case-\(index)", name: "read", arguments: [:])
            let first = await registry.invoke(call, context: pair.0)
            let replay = await registry.invoke(call, context: pair.1)
            #expect(!first.isError)
            #expect(replay.isError)
            #expect(await registry.invoke(call, context: pair.0) == first)
        }
    }
}
