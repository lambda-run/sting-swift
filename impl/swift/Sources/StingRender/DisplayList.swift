import Foundation
@_exported import OneShotUI
import StingProtocol

public typealias MobileTrayGeometry = OneShotUI.UIFloatingSheetLayout
public typealias SelectableDocument = OneShotUI.UISelectableDocument
public typealias SelectableLine = OneShotUI.UISelectableLine
public typealias TextSelection = OneShotUI.UITextSelection
typealias MathMarkup = OneShotUI.UIInlineMathMarkup
public typealias HitRegion = OneShotUI.ControlRegion<HitAction>

public struct DisplayList: Codable, Sendable, UISelectableDrawing {
    public typealias Action = HitAction
    public var terminalViewports: [TerminalViewport]?
    public var width, height: Double
    public var commands: [DrawCommand] = []
    public var hits: [HitRegion] = []
    public var textDocuments: [SelectableDocument] = []
    public var inlineMedia: [InlineMediaRegion]?
    public var previewViewports: [PreviewViewport]?
    public var responseStatuses: [ResponseStatusRegion]?
    public var messageContextRegions: [MessageContextRegion]?
    public var chartRegions: [ChartRegion]?
    public var csvViewports: [CSVViewport]?
    public var documentPreparations: [DocumentPreparationRegion]?
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
    public static func statusRegion(_ rect: Rect, _ value: String, accessibilityLabel: String) -> HitRegion {
        HitRegion(rect, .feedbackStatus, value, accessibility: .init(label: accessibilityLabel))
    }
    public func hit(x: Double, y: Double) -> HitRegion? {
        hits.last {
            $0.acceptsInput && $0.action != .feedbackStatus && $0.action != .executionStatus
                && $0.rect.contains(x, y)
        }
    }
}
/// A shared clock also covers loading buttons and activity rows. Only visible
/// indicators request another frame; completed states contain no spinner.
public enum LoadingIndicatorPainter {
    @discardableResult public static func apply(
        to list: inout DisplayList, at time: Double, reduceMotion: Bool = false
    ) -> Bool {
        UILoadingIndicator.animate(
            &list.commands, in: Rect(0, 0, list.width, list.height), at: time, reduceMotion: reduceMotion)
    }
}

public enum PaneContent: String, Codable, Sendable { case resource, tree, inspector, navigation }
public enum Axis: String, Codable, Sendable { case horizontal, vertical }
public indirect enum PaneTree: Codable, Equatable, Sendable {
    case empty
    case leaf(Pane)
    case split(Axis, Double, PaneTree, PaneTree)
    case group(id: String, children: PaneTree)
    public var leaves: [Pane] {
        switch self {
        case .empty: []
        case .leaf(let p): [p]
        case .split(_, _, let a, let b): a.leaves + b.leaves
        case .group(_, let children): children.leaves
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
        case .group(_, let children):
            return children.readableWidth + PaneGroupLayout.sidePadding * 2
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
        var result: [String: Rect] = [:]
        visitFrames(in: rect, pane: { result[$0] = $1 }, group: { _, _ in })
        return result
    }
    func groupFrames(in rect: Rect) -> [(id: String, frame: Rect)] {
        var result: [(String, Rect)] = []
        visitFrames(in: rect, pane: { _, _ in }, group: { result.append(($0, $1)) })
        return result
    }
    private func visitFrames(in rect: Rect, pane: (String, Rect) -> Void, group: (String, Rect) -> Void) {
        switch self {
        case .empty: break
        case .leaf(let content): pane(content.id, rect)
        case .group(let id, let children):
            group(id, rect)
            children.visitFrames(in: PaneGroupLayout(in: rect).content, pane: pane, group: group)
        case .split(let axis, _, let leading, let trailing):
            let (first, second) = splitFrames(axis: axis, in: rect)
            leading.visitFrames(in: first, pane: pane, group: group)
            trailing.visitFrames(in: second, pane: pane, group: group)
        }
    }
    func splitFrames(axis: Axis, in rect: Rect) -> (Rect, Rect) {
        let ratio = displaySplitFraction(in: rect)
        let gap = WorkspaceStyle.dividerWidth
        if axis == .horizontal {
            let width = max(0, rect.width - gap) * ratio
            return (Rect(rect.x, rect.y, width, rect.height),
                Rect(rect.x + width + gap, rect.y, max(0, rect.width - width - gap), rect.height))
        }
        let height = max(0, rect.height - gap) * ratio
        return (Rect(rect.x, rect.y, rect.width, height),
            Rect(rect.x, rect.y + height + gap, rect.width, max(0, rect.height - height - gap)))
    }
    public func splitting(_ id: String, axis: Axis, new: Pane) -> PaneTree {
        switch self {
        case .empty: .leaf(new)
        case .leaf(let pane): pane.id == id ? .split(axis, 0.5, self, .leaf(new)) : self
        case .group(let group, let children):
            group == id ? .split(axis, 0.5, self, .leaf(new))
                : .group(id: group, children: children.splitting(id, axis: axis, new: new))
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
        case .group(let group, let children):
            return .group(id: group, children: children.displaying(id, as: view))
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
        case .group(let group, let children):
            return .group(id: group, children: children.binding(id, to: resource))
        }
    }
    public func removing(_ id: String) -> PaneTree? {
        switch self {
        case .empty: return nil
        case .leaf(let pane): return pane.id == id ? nil : self
        case .group(let group, let children):
            return children.removing(id).map { .group(id: group, children: $0) }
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
