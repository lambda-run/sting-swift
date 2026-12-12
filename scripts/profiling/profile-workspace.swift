import Foundation
import StingProtocol
import StingRender
import Darwin

@main enum ProfileWorkspace {
    static func physicalMiB() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.stride)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return "unavailable" }
        return String(format: "%.2f", Double(info.phys_footprint) / 1_048_576)
    }
    static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--workspace" {
            guard args.count == 2 else { throw WorkspaceError.invalid("Usage: --workspace PATH") }
            let data = try Data(contentsOf: URL(fileURLWithPath: args[1]))
            let snapshot = try WireCodec.decoder().decode(WorkspaceSnapshot.self, from: data)
            try profile(snapshot)
            return
        }
        let counts = args.compactMap(Int.init)
        for count in counts.isEmpty ? [1_000, 10_000, 100_000] : counts {
            var nodes = [ResourceNode(id: "root", title: "Workspace", content: .workspace)]
            for i in 0..<count {
                nodes.append(
                    ResourceNode(
                        id: "n\(i)", parentID: "root", title: "Resource \(i)",
                        content: .message(role: .assistant, body: "Measured content"),
                        metrics: Metrics(tokens: i % 100, memoryBytes: 1024)))
            }
            try profile(WorkspaceSnapshot(nodes: nodes))
        }
    }
    static func profile(_ snapshot: WorkspaceSnapshot) throws {
        let loaded = physicalMiB()
        var state = CanvasState()
        state.sidebar = false
        state.selectedID = "n0"
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        func measure(_ body: () -> Void) -> Double {
            let start = ContinuousClock.now
            body()
            let parts = start.duration(to: .now).components
            return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
        }
        var index = WorkspaceIndex(WorkspaceSnapshot()), projection = TreeProjection(rows: [])
        let indexMS = measure { index = WorkspaceIndex(snapshot) }
        let indexed = physicalMiB()
        let projectionMS = measure {
            projection = WorkspaceLayout().projection(snapshot: snapshot, state: state, index: index)
        }
        let projected = physicalMiB()
        var list = DisplayList(width: 1200, height: 800), samples: [Double] = []
        for frame in 0..<120 {
            state.treeScroll = Double(frame % 60) * 32
            samples.append(
                measure {
                    list = WorkspaceLayout().draw(
                        snapshot: snapshot, state: state, width: 1200, height: 800, frames: [:],
                        index: index, projection: projection)
                })
        }
        samples.sort()
        let rendered = physicalMiB()
        let validationMS = measure { try! snapshot.validate() }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        print("Physical footprint (MiB): loaded \(loaded), indexed \(indexed), projected \(projected), rendered \(rendered)")
        print(
            "\(snapshot.nodes.count) nodes, \(projection.rows.count) rows: index \(String(format:"%.2f",indexMS)) ms, projection \(String(format:"%.2f",projectionMS)) ms, cached frame p50 \(String(format:"%.3f",samples[60])) / p95 \(String(format:"%.3f",samples[114])) ms, validate \(String(format:"%.2f",validationMS)) ms, peak RSS \(usage.ru_maxrss/1_048_576) MiB, \(list.commands.count) commands, \(list.hits.count) hit regions"
        )
        fflush(stdout)
    }
}
