import Foundation

/// Remember a hidden pane's split, not a whole old layout that would discard later edits.
public struct PaneAttachment:Sendable {
    public let pane:Pane
    private let axis:Axis
    private let ratio:Double
    private let before:Bool
    private let siblings:Set<String>

    public static func detach(_ id:String,from tree:PaneTree)->(PaneTree,Self)? {
        switch tree {
        case .empty:return nil
        case .leaf(let pane):
            return pane.id==id ? (.empty,Self(pane:pane,axis:.horizontal,ratio:0.82,before:false,siblings:[])):nil
        case .split(let axis,let ratio,let a,let b):
            if case .leaf(let pane)=a,pane.id==id { return (b,Self(pane:pane,axis:axis,ratio:ratio,before:true,siblings:Set(b.leaves.map(\.id)))) }
            if case .leaf(let pane)=b,pane.id==id { return (a,Self(pane:pane,axis:axis,ratio:ratio,before:false,siblings:Set(a.leaves.map(\.id)))) }
            if let (remaining,attachment)=detach(id,from:a) { return (.split(axis,ratio,remaining,b),attachment) }
            if let (remaining,attachment)=detach(id,from:b) { return (.split(axis,ratio,a,remaining),attachment) }
            return nil
        }
    }
    public func restore(in tree:PaneTree)->PaneTree {
        guard !tree.leaves.contains(where:{$0.id==pane.id}) else { return tree }
        if tree.leaves.isEmpty { return .leaf(pane) }
        let anchors=siblings.intersection(tree.leaves.map(\.id))
        func insert(_ subtree:PaneTree)->PaneTree {
            if case .split(let axis,let ratio,let a,let b)=subtree {
                if !anchors.isEmpty,anchors.isSubset(of:Set(a.leaves.map(\.id))) { return .split(axis,ratio,insert(a),b) }
                if !anchors.isEmpty,anchors.isSubset(of:Set(b.leaves.map(\.id))) { return .split(axis,ratio,a,insert(b)) }
            }
            return before ? .split(axis,ratio,.leaf(pane),subtree):.split(axis,ratio,subtree,.leaf(pane))
        }
        return insert(tree)
    }
}

public extension CanvasState {
    mutating func setInspectorVisible(_ visible:Bool) {
        let inspectors=panes.leaves.filter{$0.content == .inspector}
        if !visible {
            for pane in inspectors {
                if let (remaining,attachment)=PaneAttachment.detach(pane.id,from:panes) {
                    panes=remaining; hiddenInspectors.append(attachment)
                }
            }
        } else if inspectors.isEmpty {
            if hiddenInspectors.isEmpty {
                let panel=Pane(content:.inspector)
                panes=panes.leaves.isEmpty ? .leaf(panel):.split(.horizontal,0.82,panes,.leaf(panel))
            } else {
                for attachment in hiddenInspectors.reversed() { panes=attachment.restore(in:panes) }
                hiddenInspectors=[]
            }
        }
    }
}
