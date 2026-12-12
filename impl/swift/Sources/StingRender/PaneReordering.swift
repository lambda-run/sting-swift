import OneShotUI
import StingProtocol

extension PaneTree {
    public func swapping(_ first: String, with second: String) -> PaneTree {
        guard first != second,
            let a = leaves.first(where: { $0.id == first }),
            let b = leaves.first(where: { $0.id == second })
        else { return self }
        func replace(_ tree: PaneTree) -> PaneTree {
            switch tree {
            case .empty: return tree
            case .leaf(let pane): return .leaf(pane.id == first ? b : pane.id == second ? a : pane)
            case .split(let axis, let ratio, let left, let right):
                return .split(axis, ratio, replace(left), replace(right))
            case .group(let id, let children):
                return .group(id: id, children: replace(children))
            }
        }
        return replace(self)
    }

    public func moving(_ pane: String, toward direction: PaneMoveCommand, in rect: Rect) -> PaneTree
    {
        guard let neighbor = neighbor(of: pane, toward: direction, in: rect) else { return self }
        return swapping(pane, with: neighbor)
    }

    public func neighbor(of pane: String, toward direction: PaneMoveCommand, in rect: Rect) -> String? {
        let frames = frames(in: rect)
        guard let origin = frames[pane] else { return nil }
        let x = origin.x + origin.width / 2, y = origin.y + origin.height / 2
        let candidates = leaves.compactMap { item -> (String, Double)? in
            guard item.id != pane, let frame = frames[item.id] else { return nil }
            let dx = frame.x + frame.width / 2 - x, dy = frame.y + frame.height / 2 - y
            let along = direction.horizontal ? dx : dy
            guard direction.positive ? along > 0 : along < 0 else { return nil }
            let across = direction.horizontal ? dy : dx
            return (item.id, abs(along) + abs(across) * 2)
        }
        return candidates.min(by: { $0.1 < $1.1 })?.0
    }
}

/// Center drops swap panes; edge drops create a split at the destination.
public enum PaneDropPosition: String, Sendable {
    case center, left, right, top, bottom

    public static func at(x: Double, y: Double, in frame: Rect) -> Self {
        guard frame.width > 0, frame.height > 0 else { return .center }
        let edges: [(Self, Double)] = [
            (.left, (x - frame.x) / frame.width),
            (.right, (frame.x + frame.width - x) / frame.width),
            (.top, (y - frame.y) / frame.height),
            (.bottom, (frame.y + frame.height - y) / frame.height),
        ]
        guard let nearest = edges.min(by: { $0.1 < $1.1 }), nearest.1 < 0.25 else { return .center }
        return nearest.0
    }

    public func preview(in frame: Rect) -> Rect {
        switch self {
        case .center: return frame
        case .left: return Rect(frame.x, frame.y, frame.width / 2, frame.height)
        case .right: return Rect(frame.x + frame.width / 2, frame.y, frame.width / 2, frame.height)
        case .top: return Rect(frame.x, frame.y, frame.width, frame.height / 2)
        case .bottom:
            return Rect(frame.x, frame.y + frame.height / 2, frame.width, frame.height / 2)
        }
    }
}

extension PaneTree {
    /// Insert a new pane on the selected edge without disturbing existing tab identities.
    public func inserting(_ pane: Pane, beside target: String, at position: PaneDropPosition)
        -> PaneTree
    {
        guard position != .center, !leaves.contains(where: { $0.id == pane.id }) else {
            return self
        }
        switch self {
        case .empty: return self
        case .leaf(let destination):
            guard destination.id == target else { return self }
            let axis: Axis = position == .left || position == .right ? .horizontal : .vertical
            return position == .left || position == .top
                ? .split(axis, 0.5, .leaf(pane), self) : .split(axis, 0.5, self, .leaf(pane))
        case .split(let axis, let ratio, let a, let b):
            return .split(
                axis, ratio, a.inserting(pane, beside: target, at: position),
                b.inserting(pane, beside: target, at: position))
        case .group(let id, let children):
            return .group(id: id, children: children.inserting(pane, beside: target, at: position))
        }
    }

    public func docking(
        _ id: String, beside target: String, at position: PaneDropPosition, share: Double = 0.5
    ) -> PaneTree {
        guard id != target, let pane = leaves.first(where: { $0.id == id }),
            leaves.contains(where: { $0.id == target })
        else { return self }
        if position == .center { return swapping(id, with: target) }
        guard let remaining = removing(id) else { return self }
        func insert(_ tree: PaneTree) -> PaneTree {
            switch tree {
            case .empty: return tree
            case .leaf(let destination):
                guard destination.id == target else { return tree }
                let axis: Axis = position == .left || position == .right ? .horizontal : .vertical
                return position == .left || position == .top
                    ? .split(axis, min(0.8, max(0.2, share)), .leaf(pane), tree)
                    : .split(axis, 1 - min(0.8, max(0.2, share)), tree, .leaf(pane))
            case .split(let axis, let ratio, let a, let b):
                return .split(axis, ratio, insert(a), insert(b))
            case .group(let id, let children):
                return .group(id: id, children: insert(children))
            }
        }
        return insert(remaining)
    }
}
