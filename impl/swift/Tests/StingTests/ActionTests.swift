import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingProviders
import StingRender

struct ActionTests {
    @Test func optionalActionFieldsSupportStrictSchemasAndLegacyCallers() throws {
        let spec = ActionSpec(
            name: "create", description: "Create", effect: .workspaceWrite,
            fields: ["title": .string], optionalFields: ["text": .string])
        try spec.validate(["title": .string("Thread")])
        try spec.validate(["title": .string("Thread"), "text": .null])
        try spec.validate(["title": .string("Thread"), "text": .string("Work")])
        #expect(throws: WorkspaceError.self) {
            try spec.validate(["title": .string("Thread"), "text": .number(3)])
        }
        #expect(throws: WorkspaceError.self) {
            try spec.validate(["title": .string("Thread"), "unknown": .null])
        }
        guard case .object(let schema) = spec.inputSchema,
            case .object(let properties) = schema["properties"],
            case .object(let text) = properties["text"]
        else {
            Issue.record("Missing schema")
            return
        }
        #expect(schema["required"] == .array([.string("text"), .string("title")]))
        #expect(text["type"] == .array([.string("string"), .string("null")]))
        let encoded = try JSONEncoder().encode(spec)
        #expect(
            try JSONDecoder().decode(ActionSpec.self, from: encoded).inputSchema == spec.inputSchema
        )
        let legacy = Data(
            #"{"name":"read","description":"Read","effect":"read","fields":{"id":"string"}}"#.utf8)
        #expect(try JSONDecoder().decode(ActionSpec.self, from: legacy).optionalFields == nil)
    }
    @Test func bulkHistoryRemovalIsAtomicUndoableAndHasAReadableReceipt() async throws {
        let engine = try WorkspaceEngine(), snapshot = await engine.snapshot()
        let workspace = try #require(snapshot.primaryWorkspace?.id)
        let machine = try #require(
            await engine.send(
                .create(parentID: workspace, title: "SSH", content: .machine(host: "test-host"))))
        var ids: [String] = []
        for i in 0..<8 {
            ids.append(
                try #require(
                    await engine.send(
                        .create(
                            parentID: machine, title: "printf Connected \(i)",
                            content: .process(command: "printf Connected")))))
        }
        let original = await engine.snapshot()
        let registry = try await engine.actionRegistry(authorize: { _, _, _ in true })
        let call = ActionCall(
            id: "remove-eight", name: "resource_remove",
            arguments: ["resourceIDs": .array(ids.map(ActionValue.string))])
        let context = ActionContext(workspaceID: workspace, origin: .model)
        let result = await registry.invoke(call, context: context)
        #expect(!result.isError)
        let removed = await engine.snapshot()
        #expect(removed.node(machine) != nil && ids.allSatisfy { removed.node($0) == nil })
        var activity = ResourceNode(title: "Removed", content: .message(role: .tool, body: ""))
        activity.actionCall = call
        activity.actionResult = result
        let receipt = ActionPresentation(node: activity, snapshot: removed)
        #expect(receipt.summary == "8 saved items removed" && receipt.rows.count == 8)
        #expect(receipt.rows.allSatisfy { $0.resourceID == nil } && receipt.text.contains("⌘Z"))
        // A repeated provider call must not create a second mutation/undo entry.
        #expect(await registry.invoke(call, context: context) == result)
        _ = try await engine.send(.undo)
        #expect(await engine.snapshot().nodes.map(\.id) == original.nodes.map(\.id))
        await engine.shutdown()
    }
    @Test func bulkRemovalRejectsProtectedSelectionsAndMalformedArraysBeforeApproval() async throws
    {
        actor Approvals {
            var count = 0
            func approve() -> Bool {
                count += 1
                return true
            }
        }
        let engine = try WorkspaceEngine(), initial = await engine.snapshot(),
            approvals = Approvals()
        let workspace = try #require(initial.primaryWorkspace?.id),
            machine = try #require(initial.localMachine?.id)
        let safe = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Saved",
                    content: .note(body: "Keep until valid removal"))))
        let group = try #require(
            await engine.send(.create(parentID: workspace, title: "Files inside", content: .folder))
        )
        _ = try await engine.send(
            .create(
                parentID: group, title: "Disk file", content: .artifact(path: "/tmp/do-not-touch")))
        let outside = try #require(
            await engine.send(.create(parentID: nil, title: "Other workspace", content: .workspace))
        )
        let owner = try #require(
            await engine.send(
                .create(
                    parentID: workspace, title: "Current request",
                    content: .message(role: .assistant, body: ""))))
        let running = try #require(
            await engine.send(.shell(parentID: workspace, command: nil, directory: "/tmp")))
        let registry = try await engine.actionRegistry(authorize: { _, _, _ in
            await approvals.approve()
        })
        let context = ActionContext(workspaceID: workspace, origin: .model, ownerID: owner)
        for (index, value) in [
            ActionValue.array([.string(safe), .string(machine)]), .array([.string(group)]),
            .array([.string(outside)]), .array([.string(owner)]),
            .array([.string(safe), .string(running)]), .array([]), .array([.number(1)]),
        ].enumerated() {
            let result = await registry.invoke(
                .init(
                    id: "invalid-\(index)", name: "resource_remove",
                    arguments: ["resourceIDs": value]), context: context)
            #expect(result.isError)
            #expect(await engine.snapshot().node(safe) != nil)
        }
        #expect(await approvals.count == 0)
        let spec = try #require(await registry.catalog().first { $0.name == "resource_remove" })
        guard case .object(let schema) = spec.inputSchema,
            case .object(let properties) = schema["properties"],
            case .object(let field) = properties["resourceIDs"]
        else {
            Issue.record("Missing array schema")
            return
        }
        #expect(
            field["type"] == .string("array")
                && field["items"] == .object(["type": .string("string")]))
        guard case .object(let openAI) = ToolWireFormat.openAI(spec),
            case .object(let claude) = ToolWireFormat.claude(spec),
            case .object(let mcp) = ToolWireFormat.mcp(spec)
        else {
            Issue.record("Missing schemas")
            return
        }
        #expect(
            openAI["parameters"] == spec.inputSchema && claude["input_schema"] == spec.inputSchema
                && mcp["inputSchema"] == spec.inputSchema)
        await engine.shutdown()
    }
    @Test func registryEnforcesSchemaScopeAndApproval() async throws {
        let engine = try WorkspaceEngine(), registry = try await engine.actionRegistry()
        let snapshot = await engine.snapshot()
        let localID = try #require(snapshot.localMachine?.id)
        let workspaceID = try #require(snapshot.primaryWorkspace?.id)
        let context = ActionContext(workspaceID: workspaceID, origin: .model)
        let read = await registry.invoke(
            ActionCall(id: "1", name: "resource_read", arguments: ["resourceID": .string(localID)]),
            context: context)
        #expect(!read.isError)
        let bad = await registry.invoke(
            ActionCall(
                id: "2", name: "resource_read",
                arguments: ["resourceID": .string(localID), "injected": .bool(true)]),
            context: context)
        #expect(bad.isError)
        let write = await registry.invoke(
            ActionCall(
                id: "3", name: "resource_rename",
                arguments: ["resourceID": .string(localID), "title": .string("Injected")]),
            context: context)
        #expect(write.isError)
        #expect(await engine.snapshot().node(localID)?.title != "Injected")
        let outside = await registry.invoke(
            ActionCall(
                id: "4", name: "resource_read", arguments: ["resourceID": .string(workspaceID)]),
            context: ActionContext(workspaceID: localID, origin: .model))
        #expect(outside.isError)
    }
    @Test func registeredActionsUseSameUndoableEngineAndDeduplicateCallIDs() async throws {
        let engine = try WorkspaceEngine(),
            registry = try await engine.actionRegistry(authorize: { _, _, _ in true })
        let snapshot = await engine.snapshot()
        let localID = try #require(snapshot.localMachine?.id)
        let workspaceID = try #require(snapshot.primaryWorkspace?.id)
        let context = ActionContext(workspaceID: workspaceID, origin: .model)
        let call = ActionCall(
            id: "rename", name: "resource_rename",
            arguments: ["resourceID": .string(localID), "title": .string("Renamed")])
        async let a = registry.invoke(call, context: context)
        async let b = registry.invoke(call, context: context)
        let results = await [a, b]
        #expect(results.allSatisfy { !$0.isError })
        _ = try await engine.send(.undo)
        #expect(await engine.snapshot().node(localID)?.title != "Renamed")
    }
    @Test func sameSchemaProducesProviderSpecificEnvelopes() throws {
        let spec = ActionSpec(
            name: "read", description: "Read", effect: .read, fields: ["id": .string])
        guard case .object(let openAI) = ToolWireFormat.openAI(spec),
            case .object(let claude) = ToolWireFormat.claude(spec),
            case .object(let mcp) = ToolWireFormat.mcp(spec)
        else {
            Issue.record("Expected objects")
            return
        }
        #expect(openAI["parameters"] == spec.inputSchema)
        #expect(claude["input_schema"] == spec.inputSchema)
        #expect(mcp["inputSchema"] == spec.inputSchema)
    }
}
