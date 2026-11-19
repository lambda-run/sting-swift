import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

struct LiveColumnsTests {
    @Test func columnsAcceptOpenUnitsAndRollUpWithoutCountingIntermediateSums() throws {
        let definition =
            #"{"id":"cost","title":"Cost","unit":"USD","source":{"sum":{"columnID":"cost"}}}"#
        let total = try JSONDecoder().decode(ComputedColumn.self, from: Data(definition.utf8))
        var root = ResourceNode(id: "root", title: "Work", content: .workspace)
        root.computedColumns = [total]
        var folder = ResourceNode(id: "folder", parentID: root.id, title: "Group", content: .folder)
        folder.computedColumns = [total]
        var nodes = [root, folder]
        for (id, unit, samples) in [
            ("a", "USD", [2.0]), ("b", "USD", [3.0]), ("other", "users", [500.0]),
        ] {
            var node = ResourceNode(
                id: id, parentID: folder.id, title: id, content: .note(body: ""))
            var cost = ComputedColumn(
                id: "cost", title: "Cost", unit: unit,
                source: .collector(machineID: "machine", script: "printf 2", intervalSeconds: 5))
            cost.samples = samples
            node.computedColumns = [cost]
            node.metrics.tokens = 10
            nodes.append(node)
        }
        let index = WorkspaceIndex(WorkspaceSnapshot(nodes: nodes))
        #expect(total.value(on: root, index: index) == 5)
        let tokens = ComputedColumn(
            id: "tokens", title: "Tokens", unit: "tokens",
            source: .metric(column: .tokens, scope: .subtree))
        #expect(tokens.value(on: root, index: index) == 30)
        let invalid = ComputedColumn(
            id: "gpu", title: "GPU", unit: "%",
            source: .collector(machineID: "m", script: "anything", intervalSeconds: 0))
        #expect(throws: WorkspaceError.self) { try invalid.validate() }
    }

    @Test func actionCreatesRealSamplesAndPersistsAPausedDefinition() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let engine = try WorkspaceEngine(file: file)
        let snapshot = await engine.snapshot()
        let workspace = try #require(snapshot.primaryWorkspace?.id)
        let machine = try #require(snapshot.localMachine?.id)
        let column = ComputedColumn(
            id: "users", title: "Users", unit: "users",
            source: .collector(machineID: machine, script: "printf 42", intervalSeconds: 1),
            display: .sparkline)
        let encoded = String(decoding: try JSONEncoder().encode(column), as: UTF8.self)
        let call = ActionCall(
            id: "watch-users", name: BuiltinAction.columnSet.rawValue,
            arguments: [
                ActionField.resourceID.rawValue: .string(machine),
                ActionField.definitionJSON.rawValue: .string(encoded),
            ])
        let context = ActionContext(workspaceID: workspace, origin: .model)
        let denied = try await engine.actionRegistry()
        #expect(await denied.invoke(call, context: context).isError)
        #expect(await engine.snapshot().node(machine)?.computedColumns == nil)
        let registry = try await engine.actionRegistry(authorize: { _, _, _ in true })
        #expect(await registry.invoke(call, context: context).isError == false)
        for _ in 0..<100 {
            if await engine.snapshot().node(machine)?.computedColumns?.first?.samples.last == 42 {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await engine.snapshot().node(machine)?.computedColumns?.first?.samples.last == 42)
        let read = await registry.invoke(
            .init(
                id: "read", name: BuiltinAction.resourceRead.rawValue,
                arguments: [ActionField.resourceID.rawValue: .string(machine)]), context: context)
        #expect(!read.isError)
        let restored = try WorkspaceEngine(file: file)
        let paused = try #require(await restored.snapshot().node(machine)?.computedColumns?.first)
        #expect(paused.id == "users" && paused.error != nil)
        try await engine.removeColumn(column.id, resourceID: machine)
        #expect(await engine.snapshot().node(machine)?.computedColumns?.isEmpty == true)
        await engine.shutdown()
        await restored.shutdown()
        let sampler = NumericCollector(provider: LocalProcessProvider())
        await #expect(throws: WorkspaceError.self) {
            try await sampler.sample(script: "printf '42 users'", directory: "/tmp")
        }
    }

    @Test func sparklineUsesMeasuredHistoryWithinItsSlot() {
        let node = ResourceNode(id: "m", title: "Mac", content: .machine(host: .local))
        var column = ComputedColumn(
            id: "gpu", title: "GPU", unit: "%",
            source: .collector(machineID: node.id, script: "measure", intervalSeconds: 5),
            display: .sparkline)
        column.samples = [5, 20, 10]
        let rect = Rect(40, 30, 100, 26)
        var display = DisplayList(width: 200, height: 100)
        ComputedColumnRenderer().draw(
            column, node: node, index: WorkspaceIndex(.init(nodes: [node])), in: rect,
            into: &display)
        let lines = display.commands.compactMap { command -> Bool? in
            guard case .line(let x1, let y1, let x2, let y2, _, _) = command else { return nil }
            return rect.contains(x1, y1) && rect.contains(x2, y2)
        }
        #expect(lines == [true, true])
    }
}
