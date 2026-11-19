import OneShotUI
import Foundation
import StingProtocol

public enum TaskFlowLayout {
    public static func traceRect(_ rect: Rect, expanded: Bool = true) -> Rect {
        let height = expanded ? min(360, max(180, rect.height * 0.40)) : 30
        return Rect(
            rect.x, rect.y + max(72, rect.height - height), rect.width,
            min(height, max(0, rect.height - 72)))
    }
    public static func mapRect(_ rect: Rect, traceExpanded: Bool = true) -> Rect {
        let trace = traceRect(rect, expanded: traceExpanded)
        return Rect(rect.x, rect.y + 72, rect.width, max(0, trace.y - rect.y - 72))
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
            list.hits.append(HitRegion(box, action, value, accessibilityLabel: title))
        }
        guard let id = state.selectedTaskID, let root = index.node(id), let task = root.task else {
            list.text("Tasks", rect.x + 18, rect.y + 16, max(0, rect.width - 160), size: 18)
            button("Start a task…", Rect(rect.x + rect.width - 142, rect.y + 10, 124, 30), .taskNew)
            let tasks = snapshot.nodes.filter { $0.task != nil }.sorted {
                $0.createdAt > $1.createdAt
            }
            if tasks.isEmpty {
                list.text(
                    "Give your team a task", rect.x + 24, rect.y + 97, max(0, rect.width - 48),
                    size: 20)
                list.text(
                    "Follow the Coordinator, Builder, and Reviewer as they work.", rect.x + 24,
                    rect.y + 134, max(0, rect.width - 48), size: 12, ink: .muted)
                list.text(
                    "Select any agent, message, or tool result to see the details.", rect.x + 24,
                    rect.y + 160, max(0, rect.width - 48), size: 12, ink: .muted)
            }
            let viewport = Rect(
                rect.x + 12, rect.y + 60, max(0, rect.width - 24), max(0, rect.height - 60))
            for (i, node) in tasks.enumerated() {
                let y = viewport.y + Double(i) * 82 - state.tasksScroll
                guard y + 76 > viewport.y, y < viewport.y + viewport.height else { continue }
                let hit = Rect(viewport.x, y, viewport.width, 76).clipped(to: viewport)
                list.commands.append(.rounded(hit, 8, .raised))
                list.text(
                    node.title, viewport.x + 14, y + 12, max(0, viewport.width - 28), size: 14)
                list.text(
                    AgentTask.status(of: node, snapshot: snapshot, index: index)
                        + " · \(node.task?.agents.count ?? 0) agents", viewport.x + 14, y + 40,
                    max(0, viewport.width - 28), size: 11,
                    ink: node.status == .failed ? .syntaxString : .muted)
                list.hits.append(
                    HitRegion(
                        hit, .taskSelect, node.id,
                        accessibilityLabel:
                            "Open task: \(node.title), \(AgentTask.status(of:node,snapshot:snapshot,index:index))"
                    ))
            }
            return
        }
        button("All tasks", Rect(rect.x + 12, rect.y + 8, 84, 28), .taskList)
        button(
            root.status == .running ? "Stop task" : "Continue…",
            Rect(rect.x + rect.width - 122, rect.y + 8, 110, 28),
            root.status == .running ? .taskStop : .taskContinue, id)
        list.text(root.title, rect.x + 110, rect.y + 12, max(0, rect.width - 244), size: 14)
        list.text(
            AgentTask.status(of: root, snapshot: snapshot, index: index)
                + " · \(task.agents.count) agents · inspect task", rect.x + 18, rect.y + 46,
            max(0, rect.width - 36), size: 11, ink: .muted)
        list.hits.append(
            HitRegion(
                Rect(rect.x + 12, rect.y + 40, max(0, rect.width - 24), 28), .taskOverview, id,
                accessibilityLabel: "Inspect task objective and outcome"))
        let graph = state.tubeGraphs[id] ?? AgentTubeGraph(taskID: id)
        AgentTubeLayout.draw(
            graph, state: state.tubeMap, now: state.animationTime, reduceMotion: state.reduceMotion,
            in: mapRect(rect, traceExpanded: state.taskTraceVisible), into: &list)
        TaskTraceLayout.draw(
            graph: graph, index: index, state: state,
            in: traceRect(rect, expanded: state.taskTraceVisible), now: Date(), into: &list)
    }
}
