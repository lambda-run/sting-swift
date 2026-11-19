import Foundation

/// Remember a hidden pane's split, not a whole old layout that would discard later edits.
public struct PaneAttachment: Codable, Equatable, Sendable {
    public let pane: Pane
    private let axis: Axis
    private let ratio: Double
    private let before: Bool
    private let siblings: Set<String>
    private var tabHostID: String? = nil

    public static func detach(_ id: String, from tree: PaneTree) -> (PaneTree, Self)? {
        switch tree {
        case .empty: return nil
        case .leaf(let pane):
            return pane.id == id
                ? (
                    .empty,
                    Self(pane: pane, axis: .horizontal, ratio: 0.82, before: false, siblings: [])
                ) : nil
        case .split(let axis, let ratio, let a, let b):
            if case .leaf(let pane) = a, pane.id == id {
                return (
                    b,
                    Self(
                        pane: pane, axis: axis, ratio: ratio, before: true,
                        siblings: Set(b.leaves.map(\.id)))
                )
            }
            if case .leaf(let pane) = b, pane.id == id {
                return (
                    a,
                    Self(
                        pane: pane, axis: axis, ratio: ratio, before: false,
                        siblings: Set(a.leaves.map(\.id)))
                )
            }
            if let (remaining, attachment) = detach(id, from: a) {
                return (.split(axis, ratio, remaining, b), attachment)
            }
            if let (remaining, attachment) = detach(id, from: b) {
                return (.split(axis, ratio, a, remaining), attachment)
            }
            return nil
        }
    }
    public static func detachTab(_ id: String, from tree: PaneTree) -> (PaneTree, Self)? {
        guard let group = tree.leaves.first(where: { $0.tabs.contains(where: { $0.id == id }) }),
            let tab = group.tabs.first(where: { $0.id == id })
        else { return nil }
        if group.tabs.count == 1 { return detach(group.id, from: tree) }
        let remaining = tree.updating(group.id) { $0.closeTab(id) }
        var attachment = Self(
            pane: Pane(tab: tab), axis: .horizontal, ratio: 0.5, before: false, siblings: [group.id]
        )
        attachment.tabHostID = group.id
        return (remaining, attachment)
    }
    public func restore(in tree: PaneTree) -> PaneTree {
        if let host = tabHostID, tree.leaves.contains(where: { $0.id == host }) {
            return tree.updating(host) { group in
                for tab in pane.tabs where !group.tabs.contains(where: { $0.id == tab.id }) {
                    group.tabs.append(tab)
                }
                group.activeTabID = pane.activeTabID
            }
        }
        guard !tree.leaves.contains(where: { $0.id == pane.id }) else { return tree }
        if tree.leaves.isEmpty { return .leaf(pane) }
        let anchors = siblings.intersection(tree.leaves.map(\.id))
        func insert(_ subtree: PaneTree) -> PaneTree {
            if case .split(let axis, let ratio, let a, let b) = subtree {
                if !anchors.isEmpty, anchors.isSubset(of: Set(a.leaves.map(\.id))) {
                    return .split(axis, ratio, insert(a), b)
                }
                if !anchors.isEmpty, anchors.isSubset(of: Set(b.leaves.map(\.id))) {
                    return .split(axis, ratio, a, insert(b))
                }
            }
            return before
                ? .split(axis, ratio, .leaf(pane), subtree)
                : .split(axis, ratio, subtree, .leaf(pane))
        }
        return insert(tree)
    }
}

public extension CanvasState {
    mutating func setInspectorVisible(_ visible: Bool) {
        let inspectors = panes.leaves.flatMap(\.tabs).filter { $0.content == .inspector }
        if !visible {
            for pane in inspectors {
                guard
                    let owner = panes.leaves.first(where: {
                        $0.tabs.contains(where: { $0.id == pane.id })
                    })
                else { continue }
                _ = prepareTabTransfer(PaneControlTarget(owner.id, pane.id))
                if let (remaining, attachment) = PaneAttachment.detachTab(pane.id, from: panes) {
                    panes = remaining
                    hiddenInspectors.append(attachment)
                    restoreActiveTabScroll(in: owner.id)
                }
            }
        } else if inspectors.isEmpty {
            if hiddenInspectors.isEmpty {
                let panel = Pane(content: .inspector)
                panes =
                    panes.leaves.isEmpty
                    ? .leaf(panel) : .split(.horizontal, 0.82, panes, .leaf(panel))
            } else {
                for attachment in hiddenInspectors.reversed() {
                    restoreAttachmentPreservingTabScroll(attachment)
                }
                hiddenInspectors = []
            }
        }
    }
}

public extension CanvasState {
    /// Navigation uses the same split tree and remembered attachment as every other pane.
    mutating func setNavigationVisible(_ visible: Bool) {
        let navigation = panes.leaves.flatMap(\.tabs).filter { $0.content == .navigation }
        if !visible {
            for pane in navigation {
                guard
                    let owner = panes.leaves.first(where: {
                        $0.tabs.contains(where: { $0.id == pane.id })
                    })
                else { continue }
                _ = prepareTabTransfer(PaneControlTarget(owner.id, pane.id))
                if let (remaining, attachment) = PaneAttachment.detachTab(pane.id, from: panes) {
                    panes = remaining
                    hiddenNavigation.append(attachment)
                    restoreActiveTabScroll(in: owner.id)
                }
            }
        } else if navigation.isEmpty {
            if hiddenNavigation.isEmpty {
                let pane = Pane(id: "navigation", content: .navigation)
                panes =
                    panes.leaves.isEmpty
                    ? .leaf(pane) : .split(.horizontal, 0.2, .leaf(pane), panes)
            } else {
                for attachment in hiddenNavigation.reversed() {
                    restoreAttachmentPreservingTabScroll(attachment)
                }
                hiddenNavigation = []
            }
        }
    }
}

private extension CanvasState {
    mutating func restoreAttachmentPreservingTabScroll(_ attachment: PaneAttachment) {
        let activeTabs = Dictionary(
            uniqueKeysWithValues: panes.leaves.map { ($0.id, $0.activeTabID) })
        for pane in panes.leaves {
            if let tab = pane.activeTabID {
                _ = prepareTabTransfer(PaneControlTarget(pane.id, tab))
            }
        }
        panes = attachment.restore(in: panes)
        for pane in panes.leaves where activeTabs[pane.id] != .some(pane.activeTabID) {
            restoreActiveTabScroll(in: pane.id)
        }
    }
}
