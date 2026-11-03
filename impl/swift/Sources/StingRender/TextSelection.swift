import Foundation

/// Logical UTF-16 offsets are separate from display geometry (tabs, wrapping and clipping).
public struct SelectableLine: Codable, Sendable {
    public var rect:Rect
    public var text:String
    public var start:Int
    public var size:Double
    public var mono:Bool
    public var offsets:[Int]?
    public init(rect:Rect,text:String,start:Int,size:Double,mono:Bool,offsets:[Int]?=nil) {
        self.rect=rect; self.text=text; self.start=start; self.size=size; self.mono=mono; self.offsets=offsets
    }
    public func documentOffset(at displayed:Int)->Int {
        let index=max(0,min(text.utf16.count,displayed))
        return start+(offsets?[index] ?? index)
    }
    public func displayOffset(at document:Int)->Int {
        let offset=max(0,document-start)
        return offsets?.firstIndex(where:{$0>=offset}) ?? min(text.utf16.count,offset)
    }
}
public struct SelectableDocument:Codable,Sendable {
    public var id:String=""
    public var text:String
    public var viewport:Rect
    public var lines:[SelectableLine]
    public init(text:String,viewport:Rect,lines:[SelectableLine]) { self.text=text; self.viewport=viewport; self.lines=lines }
}
public struct TextSelection:Sendable {
    public var documentID:String
    public var text:String
    public var anchor:Int
    public var focus:Int
    public init(document:SelectableDocument,offset:Int) {
        documentID=document.id; text=document.text; anchor=offset; focus=offset
    }
    public var range:NSRange { NSRange(location:min(anchor,focus),length:abs(focus-anchor)) }
    public var selectedText:String {
        let value=text as NSString
        guard range.location+range.length<=value.length else { return "" }
        return value.substring(with:range)
    }
}
