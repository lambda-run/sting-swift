import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRuntime

struct MetricQuantityTests {
    @Test func powerEnergyAndDimensionlessGroupsNormalize() throws {
        let watts = try MetricQuantity(10, unit: "W")
        #expect(watts == (try MetricQuantity(10, unit: "J/s")))
        let energy = try watts.multiplied(by: MetricQuantity(2, unit: "s"))
        #expect(energy == (try MetricQuantity(20, unit: "Ws")))
        #expect(energy == (try MetricQuantity(20, unit: "W*s")))
        #expect(energy.canonicalUnit == "J")
        #expect(try energy.value(in: "kJ") == 0.02)
        let group = try energy.divided(by: MetricQuantity(20, unit: "J"))
        #expect(group.dimension == .scalar && group.canonicalValue == 1)
        #expect(try MetricQuantity(1, unit: "kg*m^2/s^3") == MetricQuantity(1, unit: "W"))
    }
    @Test func incompatibleDimensionsAndNonFiniteArithmeticAreRejected() throws {
        let bytes = try MetricQuantity(1, unit: "B"),
            tokens = try MetricQuantity(1, unit: "tokens"),
            count = try MetricQuantity(1, unit: "count")
        #expect(throws: MetricQuantityError.incompatibleDimensions) { try bytes.adding(tokens) }
        #expect(throws: MetricQuantityError.incompatibleDimensions) { try tokens.adding(count) }
        #expect(throws: MetricQuantityError.incompatibleDimensions) { try bytes.value(in: "J") }
        #expect(throws: MetricQuantityError.divisionByZero) {
            try bytes.divided(by: MetricQuantity(0, unit: "s"))
        }
        #expect(throws: MetricQuantityError.nonFiniteValue) {
            try MetricQuantity(.infinity, unit: "W")
        }
        for invalid in ["W/", "W**s", "m^99999999999999999999", "unknown", "°C"] {
            #expect(throws: (any Error).self) { try MetricUnit.parse(invalid) }
        }
    }
    @Test func scalesRespectSIBytesBitsBinaryPrefixesAndPercent() throws {
        #expect(try MetricQuantity(1, unit: "MB").value(in: "B") == 1_000_000)
        #expect(try MetricQuantity(1, unit: "MiB").value(in: "B") == 1_048_576)
        #expect(try MetricQuantity(8, unit: "Mb/s").value(in: "MB/s") == 1)
        #expect(try MetricQuantity(25, unit: "%").value(in: "1") == 0.25)
        #expect(try MetricQuantity(0.25, unit: "1").value(in: "percent") == 25)
        #expect(try MetricQuantity(1, unit: "GHz").value(in: "Hz") == 1e9)
    }
    @Test func reportHasCanonicalUnitsAndLegacyMetricsWireShapeSurvives() throws {
        let metrics = Metrics(
            tokens: 42, tokensPerSecond: 10, cpuPercent: 25, memoryBytes: 1024, cpuFrequencyHz: 2e9)
        let reports = metrics.reports
        let cpu = try #require(reports.first { $0.id == "cpuPercent" })
        #expect(cpu.value == 25 && cpu.unit == "%" && cpu.quantity.canonicalValue == 0.25)
        #expect(cpu.canonicalUnit == "1" && cpu.quantity.dimension == .scalar)
        let json = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(cpu)) as? [String: Any])
        #expect(json["canonicalUnit"] as? String == "1")
        let quantity = try #require(json["quantity"] as? [String: Any])
        #expect(quantity["canonicalValue"] as? Double == 0.25)
        #expect(quantity["dimension"] as? [String: Int] == [:])
        let stored = try JSONEncoder().encode(metrics)
        #expect(try JSONDecoder().decode(Metrics.self, from: stored) == metrics)
        #expect(!String(decoding: stored, as: UTF8.self).contains("reports"))
        #expect(Metrics(cpuPercent: .nan).reports.isEmpty)
        #expect(
            try JSONDecoder().decode(MetricQuantity.self, from: JSONEncoder().encode(cpu.quantity))
                == cpu.quantity)
    }
    @Test func computedColumnsConvertKnownUnitsAndKeepOpaqueLabels() throws {
        let total = ComputedColumn(
            id: "energy", title: "Energy", unit: "J", source: .sum(columnID: "energy"))
        var root = ResourceNode(id: "root", title: "Root", content: .workspace)
        root.computedColumns = [total]
        var nodes = [root]
        for (id, unit, value) in [("a", "kJ", 2.0), ("b", "Ws", 500.0), ("c", "W", 100.0)] {
            var child = ResourceNode(id: id, parentID: root.id, title: id, content: .note(body: ""))
            var column = ComputedColumn(
                id: "energy", title: "Energy", unit: unit,
                source: .collector(machineID: "machine", script: "measure", intervalSeconds: 5))
            column.samples = [value]
            child.computedColumns = [column]
            nodes.append(child)
        }
        let index = WorkspaceIndex(WorkspaceSnapshot(nodes: nodes))
        #expect(total.value(on: root, index: index) == 2500)
        #expect(total.report(on: root, index: index)?.canonicalUnit == "J")
        let ram = ComputedColumn(
            id: "ram", title: "Memory", unit: "KiB", source: .metric(column: .ram, scope: .resource)
        )
        root.metrics.memoryBytes = 2048
        #expect(ram.value(on: root, index: index) == 2)
        let wrong = ComputedColumn(
            id: "wrong", title: "Bad units", unit: "W",
            source: .metric(column: .ram, scope: .resource))
        #expect(throws: WorkspaceError.self) { try wrong.validate() }
    }
    @Test func legacyBlankUnitInheritsBuiltInMetricWithoutChangingStoredLabel() throws {
        let legacy = Data(
            #"{"id":"memory","title":"Memory","unit":"","source":{"metric":{"column":"ram","scope":"resource"}}}"#
                .utf8)
        let column = try JSONDecoder().decode(ComputedColumn.self, from: legacy)
        let node = ResourceNode(
            id: "node", title: "Memory", content: .workspace, metrics: Metrics(memoryBytes: 2048))
        let index = WorkspaceIndex(WorkspaceSnapshot(nodes: [node]))
        #expect(column.unit.isEmpty)
        #expect(column.value(on: node, index: index) == 2048)
        let report = try #require(column.report(on: node, index: index))
        #expect(report.unit == "B" && report.canonicalUnit == "B")
        #expect(
            report.quantity.dimension == .base(.information)
                && report.quantity.canonicalValue == 2048)
        let restored = try JSONDecoder().decode(
            ComputedColumn.self, from: JSONEncoder().encode(column))
        #expect(restored.unit.isEmpty)
        let sum = ComputedColumn(
            id: "memory", title: "Memory", unit: "", source: .sum(columnID: "memory"))
        var parent = ResourceNode(id: "parent", title: "Parent", content: .workspace)
        parent.computedColumns = [sum]
        var child = node
        child.parentID = parent.id
        child.computedColumns = [column]
        let tree = WorkspaceIndex(WorkspaceSnapshot(nodes: [parent, child]))
        #expect(sum.value(on: parent, index: tree) == 2048)
        #expect(sum.report(on: parent, index: tree) == nil)
    }
    @Test func resourceReadExposesTypedReportsToTheAgent() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        let root = ResourceNode(id: "work", title: "Work", content: .workspace)
        let note = ResourceNode(
            id: "note", parentID: root.id, title: "Measurement", content: .note(body: "Measured"),
            metrics: Metrics(tokens: 42, cpuPercent: 25))
        try PrivateStorage.write(
            WireCodec.encoder().encode(WorkspaceSnapshot(nodes: [root, note])), to: file)
        let engine = try WorkspaceEngine(file: file)
        defer { Task { await engine.shutdown() } }
        let registry = try await engine.actionRegistry()
        let result = await registry.invoke(
            ActionCall(
                id: "read", name: BuiltinAction.resourceRead.rawValue,
                arguments: ["resourceID": .string(note.id)]),
            context: ActionContext(workspaceID: root.id, origin: .model))
        #expect(!result.isError)
        guard case .object(let fields) = result.content,
            case .object(let scopes) = fields["metricReports"],
            case .array(let reports) = scopes["resource"]
        else {
            Issue.record("Agent resource reading has no dimensional reports")
            return
        }
        let encoded = String(decoding: try JSONEncoder().encode(reports), as: UTF8.self)
        #expect(
            encoded.contains("canonicalValue") && encoded.contains("canonicalUnit")
                && encoded.contains("dimension"))
        #expect(encoded.contains("cpuPercent") && encoded.contains("0.25"))
    }
}
