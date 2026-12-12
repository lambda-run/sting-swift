import OneShotUI

struct PaneGroupLayout {
    static let sidePadding = 10.0
    let surface: Rect
    let header: Rect
    let content: Rect

    init(in frame: Rect) {
        surface = frame.inset(min(3, frame.width / 6, frame.height / 6))
        let inset = min(Self.sidePadding - 3, surface.width / 6, surface.height / 8)
        let titleHeight = min(28, surface.height / 3)
        let edge = min(1, surface.height / 8)
        header = Rect(surface.x + inset, surface.y + edge, max(0, surface.width - 2 * inset), titleHeight)
        content = Rect(header.x, header.y + header.height + edge, header.width,
            max(0, surface.height - header.height - inset - 2 * edge))
    }

    func draw(id: String, state: CanvasState, into list: inout DisplayList) {
        WorkspaceSurface.panel(surface, rounded: state.roundedPanes, glass: state.glass, into: &list)
        guard header.height >= 20, header.width >= 110 else { return }
        let action = Rect(header.x + header.width - 76, header.y, 76, header.height)
        list.text("Pane group", header.x + 4, header.y + (header.height - 15) / 2,
            max(0, header.width - 84), size: 11, ink: .muted)
        UIControls.button("Ungroup", in: action, variant: .ghost, action: .ungroupPane,
            value: id, accessibilityLabel: "Ungroup panes", into: &list)
    }
}

public extension PaneTree {
    func nesting(_ paneID: String, groupID: String) -> PaneTree {
        switch self {
        case .empty: self
        case .leaf(let pane):
            pane.id == paneID ? .group(id: groupID, children: self) : self
        case .split(let axis, let ratio, let leading, let trailing):
            .split(axis, ratio, leading.nesting(paneID, groupID: groupID), trailing.nesting(paneID, groupID: groupID))
        case .group(let id, let children):
            .group(id: id, children: children.nesting(paneID, groupID: groupID))
        }
    }

    func ungrouping(_ groupID: String) -> PaneTree {
        switch self {
        case .empty, .leaf: self
        case .split(let axis, let ratio, let leading, let trailing):
            .split(axis, ratio, leading.ungrouping(groupID), trailing.ungrouping(groupID))
        case .group(let id, let children):
            id == groupID ? children : .group(id: id, children: children.ungrouping(groupID))
        }
    }

    func outerGroup(containing paneID: String) -> String? {
        switch self {
        case .empty, .leaf: nil
        case .split(_, _, let leading, let trailing):
            leading.outerGroup(containing: paneID) ?? trailing.outerGroup(containing: paneID)
        case .group(let id, let children):
            children.leaves.contains(where: { $0.id == paneID }) ? id : nil
        }
    }

    func innerGroup(containing paneID: String) -> String? {
        switch self {
        case .empty, .leaf: nil
        case .split(_, _, let leading, let trailing):
            leading.innerGroup(containing: paneID) ?? trailing.innerGroup(containing: paneID)
        case .group(let id, let children):
            children.innerGroup(containing: paneID) ?? (children.leaves.contains(where: { $0.id == paneID }) ? id : nil)
        }
    }
}
