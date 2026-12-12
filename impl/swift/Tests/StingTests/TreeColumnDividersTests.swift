import Foundation
import Testing
import StingProtocol
import StingRender

struct TreeColumnDividersTests {
    private func dividers(in list: DisplayList) -> [(Double, Double, Double)] {
        list.commands.compactMap {
            guard case .line(let x, let top, let endX, let bottom, _, let ink) = $0,
                x == endX, bottom - top > WorkspaceStyle.rowHeight, ink.role == .line
            else { return nil }
            return (x, top, bottom)
        }
    }

    @Test func dividersFollowMetricSlotsWithoutChangingContentOrHitTargets() throws {
        let root = ResourceNode(id: "root", title: "Workspace", content: .workspace)
        let children = (0..<24).map {
            ResourceNode(
                id: "n\($0)", parentID: root.id, title: "Resource \($0)", content: .note(body: ""))
        }
        let snapshot = WorkspaceSnapshot(nodes: [root] + children)
        var state = CanvasState()
        state.sidebar = false
        state.treeGuides = false
        // This check counts metric slots; row numbers have their own right-aligned column.
        state.workspaceLineNumbers = .off
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        state.selectedID = "n2"
        for node in snapshot.nodes {
            state.slots.overrides[node.id] = [.cpu, .ram, .tokens, .tps, .download, .upload]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for width in [160.0, 320, 720, 1200] {
            for scroll in [0.0, 95] {
                state.treeScroll = scroll
                state.treeColumnDividers = false
                let plain = WorkspaceLayout().draw(
                    snapshot: snapshot, state: state, width: width, height: 400, frames: [:])
                #expect(dividers(in: plain).isEmpty)
                state.treeColumnDividers = true
                let ruled = WorkspaceLayout().draw(
                    snapshot: snapshot, state: state, width: width, height: 400, frames: [:])
                let lines = dividers(in: ruled)
                let slots = Set(
                    ruled.commands.compactMap { command -> Double? in
                        guard case .rightText(let rect, _, _, _, _) = command else { return nil }
                        return rect.x
                    })
                #expect(lines.count == slots.count)
                if width <= 320 {
                    #expect(lines.isEmpty && slots.isEmpty)
                } else {
                    #expect(!lines.isEmpty)
                }
                for (x, top, bottom) in lines {
                    #expect(slots.contains(x + 4))
                    #expect(x > 0 && x < width && top >= 0 && bottom <= 400)
                }
                let withoutDividers = ruled.commands.filter {
                    if case .line(let x, let top, let endX, let bottom, _, let ink) = $0,
                        x == endX, bottom - top > WorkspaceStyle.rowHeight, ink.role == .line
                    {
                        return false
                    }
                    return true
                }
                #expect(try encoder.encode(withoutDividers) == encoder.encode(plain.commands))
                #expect(try encoder.encode(ruled.hits) == encoder.encode(plain.hits))
            }
        }
    }

    @Test func emptyTreeHasNoColumnDividers() {
        var state = CanvasState()
        state.sidebar = false
        state.treeColumnDividers = true
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        let list = WorkspaceLayout().draw(
            snapshot: .init(), state: state, width: 800, height: 400, frames: [:])
        #expect(dividers(in: list).isEmpty)
    }
}
