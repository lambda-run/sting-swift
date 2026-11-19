import Foundation
import OneShotUI
import StingProtocol

public typealias Rect = OneShotUI.Rect

public typealias ColorRole = OneShotUI.ColorRole
public typealias Ink = OneShotUI.Ink
public typealias StyledTextRun = OneShotUI.StyledTextRun
public typealias DrawCommand = OneShotUI.DrawCommand

public typealias HitRegion = OneShotUI.ControlRegion<HitAction>

public struct DisplayList: Codable, Sendable, UISelectableDrawing {
    public typealias Action = HitAction
    public var terminalViewports: [TerminalViewport]?
    public var width, height: Double
    public var commands: [DrawCommand] = []
    public var hits: [HitRegion] = []
    public var textDocuments: [SelectableDocument] = []
    public var inlineMedia: [InlineMediaRegion]?
    public var responseStatuses: [ResponseStatusRegion]?
    public var messageContextRegions: [MessageContextRegion]?
    public var chartRegions: [ChartRegion]?
    public var documentPreparations: [DocumentPreparationRegion]?
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
    public func hit(x: Double, y: Double) -> HitRegion? {
        hits.last {
            $0.acceptsInput && $0.action != .feedbackStatus && $0.action != .executionStatus
                && $0.rect.contains(x, y)
        }
    }
}
public enum PaneContent: String, Codable, Sendable { case resource, tree, inspector, navigation }
public enum Axis: String, Codable, Sendable { case horizontal, vertical }
public indirect enum PaneTree: Codable, Equatable, Sendable {
    case empty
    case leaf(Pane)
    case split(Axis, Double, PaneTree, PaneTree)
    public var leaves: [Pane] {
        switch self {
        case .empty: []
        case .leaf(let p): [p]
        case .split(_, _, let a, let b): a.leaves + b.leaves
        }
    }
    /// A display constraint, never written back into the saved split ratio.
    private var readableWidth: Double {
        switch self {
        case .empty: return 0
        case .leaf(let pane):
            switch pane.content {
            case .navigation: return 160
            case .tree: return 200
            case .inspector: return 220
            case .resource: return 240
            }
        case .split(let axis, _, let a, let b):
            return axis == .horizontal
                ? a.readableWidth + b.readableWidth + WorkspaceStyle.dividerWidth
                : max(a.readableWidth, b.readableWidth)
        }
    }
    func displaySplitFraction(in rect: Rect) -> Double {
        guard case .split(let axis, let raw, let a, let b) = self else { return 0.5 }
        let preferred = min(0.8, max(0.2, raw.isFinite ? raw : 0.5))
        guard axis == .horizontal else { return preferred }
        let available = max(0, rect.width - WorkspaceStyle.dividerWidth), first = a.readableWidth,
            second = b.readableWidth, total = first + second
        guard available > 0, total > 0 else { return preferred }
        // When both minima cannot fit, share the shortage instead of crushing one side.
        if available < total { return first / total }
        let lower = max(0.2, first / available), upper = min(0.8, 1 - second / available)
        return lower <= upper ? min(upper, max(lower, preferred)) : first / total
    }
    public func frames(in rect: Rect) -> [String: Rect] {
        switch self {
        case .empty: return [:]
        case .leaf(let pane): return [pane.id: rect]
        case .split(let axis, _, let a, let b):
            let ratio = displaySplitFraction(in: rect)
            let gap = WorkspaceStyle.dividerWidth
            if axis == .horizontal {
                let width = max(0, rect.width - gap) * ratio
                return a.frames(in: Rect(rect.x, rect.y, width, rect.height)).merging(
                    b.frames(
                        in: Rect(
                            rect.x + width + gap, rect.y, max(0, rect.width - width - gap),
                            rect.height))
                ) { $1 }
            }
            let height = max(0, rect.height - gap) * ratio
            return a.frames(in: Rect(rect.x, rect.y, rect.width, height)).merging(
                b.frames(
                    in: Rect(
                        rect.x, rect.y + height + gap, rect.width,
                        max(0, rect.height - height - gap)))
            ) { $1 }
        }
    }
    public func splitting(_ id: String, axis: Axis, new: Pane) -> PaneTree {
        switch self {
        case .empty: .leaf(new)
        case .leaf(let pane): pane.id == id ? .split(axis, 0.5, self, .leaf(new)) : self
        case .split(let a, let r, let left, let right):
            .split(
                a, r, left.splitting(id, axis: axis, new: new),
                right.splitting(id, axis: axis, new: new))
        }
    }
    public func displaying(_ id: String, as view: ResourceViewKind) -> PaneTree {
        switch self {
        case .empty: return self
        case .leaf(var pane):
            if pane.id == id { pane.view = view }
            return .leaf(pane)
        case .split(let axis, let ratio, let a, let b):
            return .split(axis, ratio, a.displaying(id, as: view), b.displaying(id, as: view))
        }
    }
    public func binding(_ id: String, to resource: String?) -> PaneTree {
        switch self {
        case .empty: return .empty
        case .leaf(var pane):
            pane.resourceID =
                pane.id == id && pane.content == .resource ? resource : pane.resourceID
            return .leaf(pane)
        case .split(let a, let r, let left, let right):
            return .split(a, r, left.binding(id, to: resource), right.binding(id, to: resource))
        }
    }
    public func removing(_ id: String) -> PaneTree? {
        switch self {
        case .empty: return nil
        case .leaf(let pane): return pane.id == id ? nil : self
        case .split(let a, let r, let left, let right):
            let l = left.removing(id), rr = right.removing(id)
            if let l, let rr { return .split(a, r, l, rr) }
            return l ?? rr
        }
    }
}

/// Interruption-safe: start the next animation from what is visible now.
public struct PaneMotion: Sendable {
    public var current: [String: Rect] = [:]
    private var starts: [String: Rect] = [:]
    private var targets: [String: Rect] = [:]
    private var began: Double = 0
    public init() {}
    public mutating func retarget(
        _ frames: [String: Rect], time: Double, reducedMotion: Bool = false
    ) {
        _ = update(time: time)
        starts = current
        targets = frames
        began = time
        for (id, frame) in frames where starts[id] == nil {
            starts[id] = Rect(
                frame.x + frame.width * 0.04, frame.y, frame.width * 0.92, frame.height)
        }
        if reducedMotion || current.isEmpty {
            current = frames
            starts = frames
        }
    }
    @discardableResult public mutating func update(time: Double) -> Bool {
        let t = min(1, max(0, (time - began) / 0.24))
        let eased = 1 - pow(1 - t, 3)
        current = targets.mapValues { $0 }
        for (id, target) in targets { current[id] = .mix(starts[id] ?? target, target, eased) }
        return t < 1
    }
}
