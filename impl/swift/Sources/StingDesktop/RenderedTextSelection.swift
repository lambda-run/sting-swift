import AppKit
import CoreText
import StingRender

/// OS clipboard/font metrics at the adapter boundary; selection state stays portable.
@MainActor
final class RenderedTextSelection {
    private(set) var selection:TextSelection?
    private var dragging=false
    var hasSelection:Bool { (selection?.range.length ?? 0)>0 }
    func clear() { selection=nil; dragging=false }
    private func line(_ row:SelectableLine)->CTLine {
        let font=CTFontCreateWithName((row.mono ? "Menlo":"HelveticaNeue") as CFString,row.size,nil)
        return CTLineCreateWithAttributedString(NSAttributedString(string:row.text,attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font]))
    }
    private func offset(_ point:CGPoint,in document:SelectableDocument)->Int? {
        guard let row=document.lines.min(by:{ abs(($0.rect.y+$0.rect.height/2)-point.y)<abs(($1.rect.y+$1.rect.height/2)-point.y) }) else { return nil }
        let value=CTLineGetStringIndexForPosition(line(row),CGPoint(x:max(0,point.x-row.rect.x),y:0))
        return row.documentOffset(at:value==kCFNotFound ? row.text.utf16.count:value)
    }
    @discardableResult func begin(at point:CGPoint,in frame:DisplayList,clicks:Int,extend:Bool)->Bool {
        guard let document=frame.textDocuments.last(where:{$0.viewport.contains(point.x,point.y)}),
              let offset=offset(point,in:document) else { clear(); return false }
        if extend,var current=selection,current.documentID==document.id,current.text==document.text { current.focus=offset; selection=current }
        else { selection=TextSelection(document:document,offset:offset) }
        if clicks>=2 {
            let value=document.text as NSString
            var range=NSRange(location:min(offset,value.length),length:0)
            if clicks>=3 { range=value.lineRange(for:range) }
            else if value.length>0 {
                let position=min(offset,value.length-1)
                (document.text as NSString).enumerateSubstrings(in:NSRange(location:0,length:value.length),options:.byWords) { _,word,_,stop in
                    if NSLocationInRange(position,word) { range=word; stop.pointee=true }
                }
                if range.length==0 { range=value.rangeOfComposedCharacterSequence(at:position) }
            }
            selection?.anchor=range.location; selection?.focus=range.location+range.length
        }
        dragging=true; return true
    }
    func drag(to point:CGPoint,in frame:DisplayList) {
        guard dragging,var current=selection,let document=frame.textDocuments.first(where:{$0.id==current.documentID}),
              let offset=offset(point,in:document) else { return }
        current.focus=offset; selection=current
    }
    func end() { dragging=false }
    func selectAll(in frame:DisplayList,at point:CGPoint?=nil) {
        let document=frame.textDocuments.first { $0.id==selection?.documentID }
            ?? frame.textDocuments.last(where:{ point == nil || $0.viewport.contains(point!.x,point!.y) })
        guard let document else { return }
        selection=TextSelection(document:document,offset:0); selection?.focus=document.text.utf16.count
    }
    func copy() {
        guard let text=selection?.selectedText,!text.isEmpty else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text,forType:.string)
    }
    func decorate(_ frame:inout DisplayList) {
        guard let current=selection else { return }
        guard let document=frame.textDocuments.first(where:{$0.id==current.documentID}),document.text==current.text else { clear(); return }
        guard current.range.length>0 else { return }
        var highlights:[Rect]=[]
        for row in document.lines {
            let lower=max(current.range.location,row.start),upper=min(NSMaxRange(current.range),row.documentOffset(at:row.text.utf16.count))
            guard upper>lower else { continue }
            let textLine=line(row)
            let x1=CTLineGetOffsetForStringIndex(textLine,row.displayOffset(at:lower),nil)
            let x2=CTLineGetOffsetForStringIndex(textLine,row.displayOffset(at:upper),nil)
            let left=max(row.rect.x+x1,document.viewport.x),top=max(row.rect.y,document.viewport.y)
            let right=min(row.rect.x+x2,document.viewport.x+document.viewport.width)
            let bottom=min(row.rect.y+row.rect.height,document.viewport.y+document.viewport.height)
            if right>left,bottom>top { highlights.append(Rect(left,top,right-left,bottom-top)) }
        }
        // Insert directly before the matching text, retaining all existing rounded clips.
        var commands:[DrawCommand]=[]
        for command in frame.commands {
            let textRect:Rect?
            switch command { case .text(let rect,_,_,_,_),.styledText(let rect,_,_,_):textRect=rect; default:textRect=nil }
            if let textRect {
                for highlight in highlights where abs(highlight.y-textRect.y)<0.1 && highlight.x>=textRect.x && highlight.x<textRect.x+textRect.width {
                    var ink=Ink.accent; ink.a=0.28; commands.append(.fill(highlight,ink))
                }
            }
            commands.append(command)
        }
        frame.commands=commands
    }
}
