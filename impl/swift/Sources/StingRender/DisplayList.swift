import Foundation
import StingProtocol

public struct Rect: Codable, Equatable, Sendable {
    public var x, y, width, height: Double
    public init(_ x: Double, _ y: Double, _ width: Double, _ height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    public func contains(_ x: Double, _ y: Double) -> Bool { x >= self.x && x <= self.x + width && y >= self.y && y <= self.y + height }
    public func clipped(to other:Rect)->Rect {
        let left=max(x,other.x),top=max(y,other.y)
        return Rect(left,top,max(0,min(x+width,other.x+other.width)-left),max(0,min(y+height,other.y+other.height)-top))
    }
    public func inset(_ value: Double) -> Rect { Rect(x + value, y + value, max(0, width - value * 2), max(0, height - value * 2)) }
    public func fitting(aspectRatio:Double)->Rect {
        guard aspectRatio.isFinite,aspectRatio>0,width>0,height>0 else { return Rect(x,y,0,0) }
        let w=min(width,height*aspectRatio),h=min(height,width/aspectRatio)
        return Rect(x+(width-w)/2,y+(height-h)/2,w,h)
    }
    public static func mix(_ a: Rect, _ b: Rect, _ t: Double) -> Rect {
        Rect(a.x + (b.x-a.x)*t, a.y + (b.y-a.y)*t, a.width + (b.width-a.width)*t, a.height + (b.height-a.height)*t)
    }
}
public enum ColorRole:String,Codable,CaseIterable,Sendable { case background,panel,raised,line,text,muted,accent,selected,syntaxString,syntaxNumber }
public struct Ink: Codable, Equatable, Sendable {
    public var r, g, b, a: Double
    public var role:ColorRole?
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1, role:ColorRole?=nil) { self.r=r; self.g=g; self.b=b; self.a=a; self.role=role }
    public static let background = Ink(0.085,0.09,0.105,role:.background)
    public static let panel = Ink(0.105,0.112,0.128,role:.panel)
    public static let raised = Ink(0.14,0.15,0.17,role:.raised)
    public static let line = Ink(0.22,0.235,0.26,role:.line)
    public static let text = Ink(0.9,0.92,0.94,role:.text)
    public static let muted = Ink(0.52,0.57,0.63,role:.muted)
    public static let accent = Ink(0.32,0.81,0.76,role:.accent)
    public static let selected = Ink(0.13,0.26,0.29,role:.selected)
    public static let syntaxString = Ink(0.82,0.68,0.48,role:.syntaxString)
    public static let syntaxNumber = Ink(0.70,0.76,0.95,role:.syntaxNumber)
}
public struct StyledTextRun:Codable,Sendable,Equatable {
    public var text:String
    public var ink:Ink
    public init(_ text:String,_ ink:Ink) { self.text=text; self.ink=ink }
}
public enum DrawCommand: Codable, Sendable {
    case fill(Rect, Ink)
    case ellipse(Rect, Ink)
    case rounded(Rect, Double, Ink)
    case roundedStroke(Rect, Double, Double, Ink)
    case text(Rect, String, Double, Ink, Bool)
    case wordmark(Rect, String, Ink)
    case rightText(Rect, String, Double, Ink, Bool)
    case centerText(Rect, String, Double, Ink, Bool)
    case styledText(Rect,[StyledTextRun],Double,Bool)
    case line(Double, Double, Double, Double, Double, Ink)
    case image(Rect, String)
    case tintedImage(Rect,String,Ink)
    case imageGlow(Rect,String,Double,Ink)
    case icon(Rect, IconName, Ink)
    case clip(Rect)
    case clipRounded(Rect, Double)
    case unclip
}
public struct HitRegion: Codable, Sendable {
    public var rect: Rect
    public var action: HitAction
    public var value: String
    public init(_ rect: Rect, _ action: HitAction, _ value: String = "") { self.rect=rect; self.action=action; self.value=value }
}
public struct DisplayList: Codable, Sendable {
    public var width, height: Double
    public var commands: [DrawCommand] = []
    public var hits: [HitRegion] = []
    public var textDocuments: [SelectableDocument] = []
    public init(width: Double, height: Double) { self.width=width; self.height=height }
    public mutating func fill(_ rect: Rect, _ ink: Ink) { commands.append(.fill(rect,ink)) }
    public mutating func text(_ text: String, _ x: Double, _ y: Double, _ width: Double, size: Double = 12, ink: Ink = .text, mono: Bool = false) {
        guard width > 0 else { return }; commands.append(.text(Rect(x,y,width,size*1.6),text,size,ink,mono))
    }
    public func hit(x: Double, y: Double) -> HitRegion? { hits.last { $0.rect.contains(x,y) } }
}
public enum PaneContent:String,Codable,Sendable { case resource,tree,inspector }
public struct Pane: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var resourceID: String?
    public var view:ResourceViewKind = .automatic
    public var content:PaneContent
    public init(id: String = UUID().uuidString, resourceID: String? = nil,content:PaneContent = .resource) { self.id=id; self.resourceID=resourceID; self.content=content }
}
public enum Axis: String, Codable, Sendable { case horizontal, vertical }
public indirect enum PaneTree: Codable, Equatable, Sendable {
    case empty
    case leaf(Pane)
    case split(Axis, Double, PaneTree, PaneTree)
    public var leaves: [Pane] {
        switch self { case .empty: []; case .leaf(let p): [p]; case .split(_,_,let a,let b): a.leaves + b.leaves }
    }
    public func frames(in rect: Rect) -> [String: Rect] {
        switch self {
        case .empty: return [:]
        case .leaf(let pane): return [pane.id:rect]
        case .split(let axis,let fraction,let a,let b):
            let ratio = min(0.8,max(0.2,fraction)); let gap = 2.0
            if axis == .horizontal {
                let width = max(0,rect.width-gap)*ratio
                return a.frames(in: Rect(rect.x,rect.y,width,rect.height)).merging(b.frames(in: Rect(rect.x+width+gap,rect.y,max(0,rect.width-width-gap),rect.height))) { $1 }
            }
            let height = max(0,rect.height-gap)*ratio
            return a.frames(in: Rect(rect.x,rect.y,rect.width,height)).merging(b.frames(in: Rect(rect.x,rect.y+height+gap,rect.width,max(0,rect.height-height-gap)))) { $1 }
        }
    }
    public func splitting(_ id: String, axis: Axis, new: Pane) -> PaneTree {
        switch self {
        case .empty: .leaf(new)
        case .leaf(let pane): pane.id == id ? .split(axis,0.5,self,.leaf(new)) : self
        case .split(let a,let r,let left,let right): .split(a,r,left.splitting(id,axis:axis,new:new),right.splitting(id,axis:axis,new:new))
        }
    }
    public func displaying(_ id:String,as view:ResourceViewKind)->PaneTree {
        switch self {
        case .empty:return self
        case .leaf(var pane): if pane.id==id { pane.view=view }; return .leaf(pane)
        case .split(let axis,let ratio,let a,let b):return .split(axis,ratio,a.displaying(id,as:view),b.displaying(id,as:view))
        }
    }
    public func binding(_ id: String, to resource: String?) -> PaneTree {
        switch self {
        case .empty: return .empty
        case .leaf(var pane): pane.resourceID = pane.id == id && pane.content == .resource ? resource : pane.resourceID; return .leaf(pane)
        case .split(let a,let r,let left,let right): return .split(a,r,left.binding(id,to:resource),right.binding(id,to:resource))
        }
    }
    public func removing(_ id: String) -> PaneTree? {
        switch self {
        case .empty: return nil
        case .leaf(let pane): return pane.id == id ? nil : self
        case .split(let a,let r,let left,let right):
            let l=left.removing(id), rr=right.removing(id)
            if let l, let rr { return .split(a,r,l,rr) }; return l ?? rr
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
    public mutating func retarget(_ frames: [String: Rect], time: Double, reducedMotion: Bool = false) {
        _ = update(time: time)
        starts = current; targets = frames; began = time
        for (id, frame) in frames where starts[id] == nil { starts[id] = Rect(frame.x+frame.width*0.04, frame.y, frame.width*0.92, frame.height) }
        if reducedMotion || current.isEmpty { current = frames; starts = frames }
    }
    @discardableResult public mutating func update(time: Double) -> Bool {
        let t=min(1,max(0,(time-began)/0.24)); let eased=1-pow(1-t,3)
        current = targets.mapValues { $0 }
        for (id,target) in targets { current[id] = .mix(starts[id] ?? target,target,eased) }
        return t < 1
    }
}
