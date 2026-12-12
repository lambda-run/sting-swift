import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime

struct TextColumnTests {
    @Test func textValuesRoundTripWithoutNumericCoercion() throws {
        let json =
            #"{"id":"greeting","title":"Greeting","unit":"","display":"text","source":{"text":{"value":"hello"}}}"#
        let column = try JSONDecoder().decode(ComputedColumn.self, from: Data(json.utf8))
        let node = ResourceNode(id: "home", title: "home", content: .folder)
        let index = WorkspaceIndex(WorkspaceSnapshot(nodes: [node]))
        #expect(column.textValue == "hello")
        #expect(column.value(on: node, index: index) == nil)
        #expect(column.report(on: node, index: index) == nil)
        #expect(
            try JSONDecoder().decode(ComputedColumn.self, from: JSONEncoder().encode(column))
                == column)
        let oversized = ComputedColumn(
            id: "large", title: "Large", unit: "",
            source: .text(value: String(repeating: "a", count: 4097)))
        #expect(throws: WorkspaceError.self) { try oversized.validate() }
    }

    @Test func agentCanSetReadReplaceAndRemoveTextColumn() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        let snapshot = await engine.snapshot()
        let workspace = try #require(snapshot.primaryWorkspace?.id)
        let resource = try #require(snapshot.localMachine?.id)
        let context = ActionContext(workspaceID: workspace, origin: .model)
        let registry = try await engine.actionRegistry(authorize: { _, _, _ in true })
        for text in ["hello", "updated"] {
            let column = ComputedColumn(
                id: "greeting", title: "Greeting", unit: "", source: .text(value: text),
                display: .text)
            let call = ActionCall(
                id: "set-" + text, name: BuiltinAction.columnSet.rawValue,
                arguments: [
                    "resourceID": .string(resource),
                    "definitionJSON": .string(
                        String(decoding: try JSONEncoder().encode(column), as: UTF8.self)),
                ])
            #expect(await registry.invoke(call, context: context).isError == false)
            let stored = try #require(await engine.snapshot().node(resource)?.computedColumns)
            #expect(stored.count == 1 && stored.first?.textValue == text)
        }
        let read = await registry.invoke(
            .init(
                id: "read", name: BuiltinAction.resourceRead.rawValue,
                arguments: ["resourceID": .string(resource)]), context: context)
        #expect(!read.isError)
        guard case .object(let fields) = read.content,
            case .array(let columns) = fields["columns"],
            case .object(let column) = columns.first
        else {
            Issue.record("Missing column in resource_read")
            await engine.shutdown()
            return
        }
        #expect(column["value"] == .string("updated"))
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: file)
        #expect(
            await restored.snapshot().node(resource)?.computedColumns?.first?.textValue == "updated"
        )
        try await restored.removeColumn("greeting", resourceID: resource)
        #expect(await restored.snapshot().node(resource)?.computedColumns?.isEmpty == true)
        await restored.shutdown()
    }

    @Test func scriptsCanReturnTextWhileNumericSamplingStaysStrict() async throws {
        let collector = NumericCollector(provider: LocalProcessProvider())
        #expect(
            try await collector.sampleText(script: "printf 'hello world'", directory: "/tmp")
                == "hello world")
        await #expect(throws: WorkspaceError.self) {
            try await collector.sample(script: "printf 'hello world'", directory: "/tmp")
        }
        await #expect(throws: WorkspaceError.self) {
            try await collector.sampleText(script: "exit 7", directory: "/tmp")
        }
    }

    @Test func textCollectorPublishesItsReadingAndPausesOnRestart() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        let resource = try #require(await engine.snapshot().localMachine?.id)
        try await engine.configureColumn(
            ComputedColumn(
                id: "greeting", title: "Greeting", unit: "",
                source: .collector(machineID: resource, script: "printf hello", intervalSeconds: 1),
                display: .text), resourceID: resource)
        for _ in 0..<100 {
            if await engine.snapshot().node(resource)?.computedColumns?.first?.textValue == "hello"
            {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(
            await engine.snapshot().node(resource)?.computedColumns?.first?.textValue == "hello")
        // Persist the sampled value through the normal workspace save path.
        _ = try await engine.send(.rename(id: resource, title: "Test machine"))
        await engine.shutdown()
        let restored = try WorkspaceEngine(file: file)
        let column = try #require(await restored.snapshot().node(resource)?.computedColumns?.first)
        #expect(column.textSample == "hello")
        #expect(column.error != nil && column.textValue == nil)
        await restored.shutdown()
    }
}
