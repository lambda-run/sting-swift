import Foundation

/// Selection is separate from focus: one row drives the inspector, many may be highlighted.
public struct RowSelection: Equatable, Sendable {
    public enum Gesture { case replace, toggle, extend }
    public private(set) var ids: Set<String> = []
    public private(set) var focus: String?
    public private(set) var visualRows = false
    public private(set) var anchor: String?
    public init() {}
    public mutating func replace(_ id: String?) {
        visualRows = false
        ids = id.map { [$0] } ?? []
        focus = id
        anchor = id
    }
    public mutating func toggleVisualRows() {
        if visualRows {
            replace(focus)
        } else if let focus {
            replace(focus)
            visualRows = true
        }
    }
    public mutating func select(_ id: String, gesture: Gesture, visible: [String]) {
        switch gesture {
        case .replace: replace(id)
        case .toggle:
            if ids.remove(id) == nil {
                ids.insert(id)
                focus = id
            } else if focus == id {
                focus = visible.last(where: ids.contains)
            }
            anchor = focus
        case .extend:
            guard let start = visible.firstIndex(of: anchor ?? focus ?? id),
                let end = visible.firstIndex(of: id)
            else {
                replace(id)
                return
            }
            ids = Set(visible[min(start, end)...max(start, end)])
            focus = id
            if anchor == nil { anchor = visible[start] }
        }
    }
    public mutating func selectAll(_ visible: [String]) {
        ids = Set(visible)
        focus = focus.flatMap { ids.contains($0) ? $0 : nil } ?? visible.first
        anchor = focus
    }
    public mutating func retain(_ existing: Set<String>) {
        ids.formIntersection(existing)
        if let focus, !ids.contains(focus) { self.focus = ids.sorted().first }
        if let anchor, !existing.contains(anchor) { self.anchor = focus }
        if focus == nil { visualRows = false }
    }
}

/// Compatibility name for existing tree clients; all list surfaces share RowSelection.
public typealias TreeSelection = RowSelection
