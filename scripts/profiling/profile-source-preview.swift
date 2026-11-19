import Foundation
import StingProtocol
import StingRender
// CPU-only fixture. --scroll optionally reads a fixture file and uses an in-memory workspace.
// Link against the Release OneShotUI, StingProtocol and StingRender SwiftPM objects.
@main enum ProfileSourcePreview {
    static func main() throws {
        let arguments = CommandLine.arguments.dropFirst()
        if arguments.first == "--scroll" {
            let source = try arguments.dropFirst().first.map { path in
                try String(contentsOfFile: path, encoding: .utf8)
            } ?? (0..<600).map { "    rule\($0): ($) => seq('keyword', $.identifier),\n" }.joined()
            for siblings in [6, 5000] { profileScroll(source: source, siblings: siblings) }
            return
        }
        for (name, text) in [
            ("short lines", String(repeating: "let item = 1\n", count: 5000)),
            ("long line", String(repeating: "a", count: 65000)),
        ] {
            for width in [300.0, 500, 840] {
                let start = Date()
                let layout = SourcePreviewLayout(text, path: "a.swift", width: width)
                print(
                    "\(name) width=\(width) rows=\(layout.rows.count) cold_ms=\(Date().timeIntervalSince(start)*1000)"
                )
            }
            var frame = DisplayList(width: 500, height: 500)
            UISourcePreview.draw(text, path: "a.swift", in: Rect(0, 0, 500, 500), into: &frame)
            let start = Date()
            for _ in 0..<100 {
                frame = DisplayList(width: 500, height: 500)
                UISourcePreview.draw(text, path: "a.swift", in: Rect(0, 0, 500, 500), into: &frame)
            }
            print("\(name) cached_ms=\(Date().timeIntervalSince(start)*10)")
            let resizing = Date()
            for index in 0..<60 {
                let width = 300.0 + Double(index % 30) * 16
                frame = DisplayList(width: width, height: 500)
                UISourcePreview.draw(
                    text, path: "a.swift", in: Rect(0, 0, width, 500), into: &frame)
            }
            print("\(name) resized_frame_ms=\(Date().timeIntervalSince(resizing)*1000/60)")
        }
    }

    private static func profileScroll(source: String, siblings: Int) {
        let path = "grammar.js"
        let width = 1984.0, height = 1210.0
        let root = ResourceNode(id: "folder", title: "Project", content: .folder)
        let file = ResourceNode(id: "source", parentID: root.id, title: path,
            content: .textFile(path: path, body: source))
        let children = (0..<siblings).map { index in
            ResourceNode(id: "child-\(index)", parentID: root.id, title: "Folder \(index)",
                content: .folder)
        }
        let snapshot = WorkspaceSnapshot(nodes: [root, file] + children)
        let index = WorkspaceIndex(snapshot)
        let layout = WorkspaceLayout()
        var state = CanvasState()
        state.sidebar = false
        state.activePane = "source"
        state.selectedID = file.id
        state.editorLineNumbers = .relative
        state.panes = .split(.horizontal, 0.48,
            .leaf(Pane(id: "folder", resourceID: root.id)),
            .leaf(Pane(id: "source", resourceID: file.id)))
        let projection = TreeProjection(rows: layout.rows(
            snapshot: snapshot, state: state, index: index, rootID: root.id))
        let sourceRect = Rect(0, 0, width * 0.52, height)
        var sourceSamples: [Double] = [], rebuildSamples: [Double] = [], cachedSamples: [Double] = []
        for frame in 0..<240 {
            let scroll = Double(frame) * 32
            var list = DisplayList(width: sourceRect.width, height: height)
            var start = ContinuousClock.now
            UISourcePreview.draw(source, path: path, in: sourceRect, scroll: scroll,
                lineNumbers: .relative, into: &list)
            let sourceTime = milliseconds(since: start)
            state.paneScroll["source"] = scroll
            start = .now
            _ = layout.draw(snapshot: snapshot, state: state, width: width, height: height,
                frames: [:], index: index)
            let rebuildTime = milliseconds(since: start)
            start = .now
            _ = layout.draw(snapshot: snapshot, state: state, width: width, height: height,
                frames: [:], index: index, scopedProjections: [root.id: projection])
            let cachedTime = milliseconds(since: start)
            guard frame >= 20 else { continue }
            sourceSamples.append(sourceTime)
            rebuildSamples.append(rebuildTime)
            cachedSamples.append(cachedTime)
        }
        print("Source scroll with \(siblings) sibling resources, 220 warmed frames")
        report("Source only", sourceSamples)
        report("Two panes, rebuilding the folder tree", rebuildSamples)
        report("Two panes, reusing the folder tree", cachedSamples)
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let elapsed = start.duration(to: .now).components
        return Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15
    }

    private static func report(_ label: String, _ samples: [Double]) {
        let sorted = samples.sorted()
        print(String(format: "%@: p50 %.3f ms, p95 %.3f ms", label,
            sorted[sorted.count / 2], sorted[sorted.count * 95 / 100]))
    }
}
