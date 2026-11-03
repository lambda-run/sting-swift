import Foundation
import StingProtocol

/// A divider is addressed by its path through the split tree, never by a pane title.
public struct PaneDivider:Sendable {
    public let path:[Bool]
    public let axis:Axis
    public let bounds:Rect
    public let hitRect:Rect
    public let fraction:Double
    public func fraction(atX x:Double,y:Double)->Double {
        let length=axis == .horizontal ? bounds.width:bounds.height
        let position=axis == .horizontal ? x-bounds.x:y-bounds.y
        return position/max(1,length-2)
    }
}

extension PaneTree {
    public func dividers(in rect:Rect,path:[Bool]=[])->[PaneDivider] {
        guard case .split(let axis,let raw,let a,let b)=self else { return [] }
        let ratio=min(0.8,max(0.2,raw)),gap=2.0
        let first:Rect,second:Rect,hit:Rect
        if axis == .horizontal {
            let width=max(0,rect.width-gap)*ratio
            first=Rect(rect.x,rect.y,width,rect.height)
            second=Rect(rect.x+width+gap,rect.y,max(0,rect.width-width-gap),rect.height)
            hit=Rect(rect.x+width-4,rect.y,10,rect.height)
        } else {
            let height=max(0,rect.height-gap)*ratio
            first=Rect(rect.x,rect.y,rect.width,height)
            second=Rect(rect.x,rect.y+height+gap,rect.width,max(0,rect.height-height-gap))
            hit=Rect(rect.x,rect.y+height-4,rect.width,10)
        }
        return [PaneDivider(path:path,axis:axis,bounds:rect,hitRect:hit,fraction:ratio)]
            + a.dividers(in:first,path:path+[false]) + b.dividers(in:second,path:path+[true])
    }
    public func resizing(path:[Bool],fraction:Double)->PaneTree {
        guard case .split(let axis,let previous,let a,let b)=self,fraction.isFinite else { return self }
        guard let next=path.first else { return .split(axis,min(0.8,max(0.2,fraction)),a,b) }
        let tail=Array(path.dropFirst())
        return next ? .split(axis,previous,a,b.resizing(path:tail,fraction:fraction))
            : .split(axis,previous,a.resizing(path:tail,fraction:fraction),b)
    }
    private func contains(_ id:String,under path:[Bool])->Bool {
        guard let next=path.first else { return leaves.contains { $0.id==id } }
        guard case .split(_,_,let a,let b)=self else { return false }
        return (next ? b:a).contains(id,under:Array(path.dropFirst()))
    }
    public func resizing(paneID:String,axis:Axis,by points:Double,in rect:Rect)->PaneTree {
        guard let divider=dividers(in:rect).last(where:{$0.axis==axis && contains(paneID,under:$0.path)}) else { return self }
        let length=axis == .horizontal ? divider.bounds.width:divider.bounds.height
        return resizing(path:divider.path,fraction:divider.fraction+points/max(1,length-2))
    }
}
