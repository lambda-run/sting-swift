import OneShotUI
import Foundation
import StingProtocol

/// A divider is addressed by its path through the split tree, never by a pane title.
public struct PaneDivider: Sendable {
    public let path: [Bool]
    public let axis: Axis
    public let bounds: Rect
    public let hitRect: Rect
    public let fraction: Double
    public func fraction(atX x: Double, y: Double) -> Double {
        let length = axis == .horizontal ? bounds.width : bounds.height
        let position = axis == .horizontal ? x - bounds.x : y - bounds.y
        return position / max(1, length - WorkspaceStyle.dividerWidth)
    }
}

/// All splits touching one geometric intersection, including a sidebar edge.
public struct PaneJunction: Equatable, Sendable {
    private static let maximumMarkerWidth = 16.0
    private static let markerHeight = 28.0
    private static let hitSide = 28.0
    public let paths: [[Bool]]
    public let sidebar: Bool
    public let x, y: Double
    public var hitRect: Rect {
        Rect(x - Self.hitSide / 2, y - Self.hitSide / 2, Self.hitSide, Self.hitSide)
    }
    public func centerX(paneGap: Double, sidebarPlacement: SidebarPlacement = .left) -> Double {
        x + (sidebar ? (sidebarPlacement == .left ? paneGap / 2 : -paneGap / 2) : 0)
    }
    public func hitRect(paneGap: Double, sidebarPlacement: SidebarPlacement = .left) -> Rect {
        Rect(
            centerX(paneGap: paneGap, sidebarPlacement: sidebarPlacement) - Self.hitSide / 2,
            y - Self.hitSide / 2, Self.hitSide, Self.hitSide)
    }
    /// The visible marker occupies only half the gutter. The pointer target is
    /// deliberately larger, so narrow spacing does not make resizing difficult.
    public func markerRect(paneGap: Double, sidebarPlacement: SidebarPlacement = .left) -> Rect {
        let gap = max(WorkspaceStyle.dividerWidth, min(Appearance.paneGapRange.upperBound, paneGap))
        let width = min(Self.maximumMarkerWidth, gap / 2)
        return Rect(
            centerX(paneGap: paneGap, sidebarPlacement: sidebarPlacement) - width / 2,
            y - Self.markerHeight / 2, width, Self.markerHeight)
    }
}

/// A drag keeps the original tree and pointer offsets. Recompute descendants
/// after their ancestors so resizing both axes cannot move the grabbed point.
public struct PaneJunctionDrag: Sendable {
    private let original: PaneTree
    private let junction: PaneJunction
    private let startX, startY: Double
    public init(tree: PaneTree, junction: PaneJunction, x: Double, y: Double) {
        original = tree
        self.junction = junction
        startX = x
        startY = y
    }
    public func tree(atX x: Double, y: Double, in workspace: Rect) -> PaneTree {
        var result = original
        for path in junction.paths.sorted(by: { $0.count < $1.count }) {
            guard let divider = result.dividers(in: workspace).first(where: { $0.path == path })
            else { continue }
            let targetX = junction.x + x - startX - WorkspaceStyle.dividerWidth / 2
            let targetY = junction.y + y - startY - WorkspaceStyle.dividerWidth / 2
            result = result.resizing(
                path: path, fraction: divider.fraction(atX: targetX, y: targetY))
        }
        return result
    }
}

extension PaneJunction {
    public static func all(
        in workspace: Rect, sidebar: Bool, dividers: [PaneDivider],
        sidebarPlacement: SidebarPlacement = .left
    ) -> [PaneJunction] {
        let vertical = dividers.filter { $0.axis == .horizontal }
        let horizontal = dividers.filter { $0.axis == .vertical }
        let tolerance = WorkspaceStyle.dividerWidth + 0.5
        let sidebarEdge = sidebarPlacement == .left ? workspace.x : workspace.x + workspace.width
        var points: [(Double, Double)] = []
        for row in horizontal {
            let y = row.hitRect.y + row.hitRect.height / 2
            for column in vertical {
                let x = column.hitRect.x + column.hitRect.width / 2
                if x >= row.bounds.x - tolerance && x <= row.bounds.x + row.bounds.width + tolerance
                    && y >= column.bounds.y - tolerance
                    && y <= column.bounds.y + column.bounds.height + tolerance
                {
                    points.append((x, y))
                }
            }
            let rowEdge = sidebarPlacement == .left ? row.bounds.x : row.bounds.x + row.bounds.width
            if sidebar && abs(rowEdge - sidebarEdge) <= tolerance {
                points.append((sidebarEdge, y))
            }
        }
        var result: [PaneJunction] = []
        for (x, y) in points {
            guard
                !result.contains(where: { abs($0.x - x) < tolerance && abs($0.y - y) < tolerance })
            else { continue }
            let paths = dividers.filter { divider in
                if divider.axis == .horizontal {
                    return abs(divider.hitRect.x + divider.hitRect.width / 2 - x) < tolerance
                        && y >= divider.bounds.y - tolerance
                        && y <= divider.bounds.y + divider.bounds.height + tolerance
                }
                return abs(divider.hitRect.y + divider.hitRect.height / 2 - y) < tolerance
                    && x >= divider.bounds.x - tolerance
                    && x <= divider.bounds.x + divider.bounds.width + tolerance
            }.map(\.path)
            result.append(
                PaneJunction(
                    paths: paths, sidebar: sidebar && abs(x - sidebarEdge) < tolerance, x: x, y: y))
        }
        return result
    }
}

extension PaneTree {
    public func dividers(in rect: Rect, path: [Bool] = []) -> [PaneDivider] {
        guard case .split(let axis, _, let a, let b) = self else { return [] }
        let ratio = displaySplitFraction(in: rect), gap = WorkspaceStyle.dividerWidth
        let first: Rect, second: Rect, hit: Rect
        if axis == .horizontal {
            let width = max(0, rect.width - gap) * ratio
            first = Rect(rect.x, rect.y, width, rect.height)
            second = Rect(
                rect.x + width + gap, rect.y, max(0, rect.width - width - gap), rect.height)
            hit = Rect(rect.x + width - 4, rect.y, 10, rect.height)
        } else {
            let height = max(0, rect.height - gap) * ratio
            first = Rect(rect.x, rect.y, rect.width, height)
            second = Rect(
                rect.x, rect.y + height + gap, rect.width, max(0, rect.height - height - gap))
            hit = Rect(rect.x, rect.y + height - 4, rect.width, 10)
        }
        return [PaneDivider(path: path, axis: axis, bounds: rect, hitRect: hit, fraction: ratio)]
            + a.dividers(in: first, path: path + [false])
            + b.dividers(in: second, path: path + [true])
    }
    public func resizing(path: [Bool], fraction: Double) -> PaneTree {
        guard case .split(let axis, let previous, let a, let b) = self, fraction.isFinite else {
            return self
        }
        guard let next = path.first else { return .split(axis, min(0.8, max(0.2, fraction)), a, b) }
        let tail = Array(path.dropFirst())
        return next
            ? .split(axis, previous, a, b.resizing(path: tail, fraction: fraction))
            : .split(axis, previous, a.resizing(path: tail, fraction: fraction), b)
    }
    private func contains(_ id: String, under path: [Bool]) -> Bool {
        guard let next = path.first else { return leaves.contains { $0.id == id } }
        guard case .split(_, _, let a, let b) = self else { return false }
        return (next ? b : a).contains(id, under: Array(path.dropFirst()))
    }
    public func resizing(paneID: String, axis: Axis, by points: Double, in rect: Rect) -> PaneTree {
        guard
            let divider = dividers(in: rect).last(where: {
                $0.axis == axis && contains(paneID, under: $0.path)
            })
        else { return self }
        let length = axis == .horizontal ? divider.bounds.width : divider.bounds.height
        return resizing(
            path: divider.path,
            fraction: divider.fraction + points / max(1, length - WorkspaceStyle.dividerWidth))
    }
}
