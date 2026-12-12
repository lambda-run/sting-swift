import OneShotUI
import Foundation
import StingProtocol

public enum TaskFlowLayout {
    public static func bodyRect(_ rect: Rect) -> Rect {
        Rect(rect.x, rect.y + 108, rect.width, max(0, rect.height - 108))
    }
    public static func scopes(snapshot: WorkspaceSnapshot, graphs: [String: AgentTubeGraph]) -> [ResourceNode] {
        snapshot.nodes.filter { $0.task != nil || ($0.content.kind == .workspace && graphs[$0.id] != nil) }
            .sorted {
                if ($0.task == nil) != ($1.task == nil) { return $0.task != nil }
                return $0.createdAt > $1.createdAt
            }
    }

    public static func draw(
        snapshot: WorkspaceSnapshot, index: WorkspaceIndex, state: CanvasState, in rect: Rect,
        into list: inout DisplayList
    ) {
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        func button(_ title: String, _ target: Rect, _ action: HitAction, _ value: String = "") {
            let box = target.clipped(to: rect)
            guard box.width > 0, box.height > 0 else { return }
            list.commands.append(.rounded(box, 6, .raised))
            list.commands.append(.centerText(box, title, 11, .text, false))
            list.hits.append(HitRegion(box, action, value, accessibility: .init(label: title)))
        }
        guard let id = state.selectedTaskID, let root = index.node(id), root.task != nil || state.tubeGraphs[id] != nil else {
            list.text("Tasks", rect.x + 18, rect.y + 16, max(0, rect.width - 36), size: 18)
            let tasks = scopes(snapshot: snapshot, graphs: state.tubeGraphs)
            if tasks.isEmpty {
                list.text(
                    "No tasks yet", rect.x + 24, rect.y + 97, max(0, rect.width - 48),
                    size: 20)
                list.text(
                    "Use /task in chat to start a task.", rect.x + 24,
                    rect.y + 134, max(0, rect.width - 48), size: 12, ink: .muted)
            }
            let viewport = Rect(
                rect.x + 12, rect.y + 60, max(0, rect.width - 24), max(0, rect.height - 60))
            for (i, node) in tasks.enumerated() {
                let y = viewport.y + Double(i) * 82 - state.tasksScroll
                guard y + 76 > viewport.y, y < viewport.y + viewport.height else { continue }
                let hit = Rect(viewport.x, y, viewport.width, 76).clipped(to: viewport)
                list.commands.append(.rounded(hit, 8, .raised))
                let title = node.task == nil ? node.title + " · Agent activity" : node.title
                let detail: String
                if let task = node.task {
                    detail = AgentTask.status(of: node, snapshot: snapshot, index: index)
                        + " · \(task.agents.count) agents"
                } else {
                    detail = "\(state.tubeGraphs[node.id]?.totalCount ?? 0) recorded events"
                }
                list.text(title, viewport.x + 14, y + 12, max(0, viewport.width - 28), size: 14)
                list.text(detail, viewport.x + 14, y + 40, max(0, viewport.width - 28), size: 11,
                          ink: node.status == .failed ? .syntaxString : .muted)
                list.hits.append(HitRegion(hit, .taskSelect, node.id, accessibility: .init(label: "Open \(title), \(detail)")))
            }
            return
        }
        button("All tasks", Rect(rect.x + 12, rect.y + 8, 84, 28), .taskList)
        let graph = state.tubeGraphs[id] ?? AgentTubeGraph(taskID: id)
        if let task = root.task {
            list.text(root.title, rect.x + 110, rect.y + 12, max(0, rect.width - 122), size: 14)
            list.text(AgentTask.status(of: root, snapshot: snapshot, index: index)
                        + " · \(task.agents.count) agents · inspect task", rect.x + 18, rect.y + 46,
                      max(0, rect.width - 36), size: 11, ink: .muted)
            list.hits.append(HitRegion(Rect(rect.x + 12, rect.y + 40, max(0, rect.width - 24), 28),
                                       .taskOverview, id, accessibility: .init(label: "Inspect task objective and outcome")))
        } else {
            list.text(root.title, rect.x + 110, rect.y + 12, max(0, rect.width - 122), size: 14)
            list.text("Workspace agent activity · \(graph.totalCount) recorded events", rect.x + 18,
                      rect.y + 46, max(0, rect.width - 36), size: 11, ink: .muted)
        }
        UIControls.segments(
            ["Trace", "Transit map"], selected: state.taskTraceVisible ? 0 : 1,
            in: Rect(rect.x + 12, rect.y + 68, max(0, min(218, rect.width - 24)), 32),
            action: .taskTracePanel, values: ["trace", "transit"], into: &list)
        let body = bodyRect(rect)
        guard body.width > 0, body.height > 0 else { return }
        if state.taskTraceVisible {
            TaskTraceLayout.draw(graph: graph, state: state, in: body, now: Date(), into: &list)
        } else {
            AgentTubeLayout.draw(
                graph, state: state.tubeMap, now: state.animationTime, reduceMotion: state.reduceMotion,
                in: body, into: &list)
        }
    }
}
