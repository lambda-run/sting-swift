import Foundation
import StingProtocol

/// One ordered session, projected from the resource graph. Shell containers keep
/// execution alive; command cells show their individual results exactly once.
public struct Notebook:Sendable {
    public enum Cell:Sendable {
        case markdown(ResourceNode,String)
        case command(ResourceNode,SourceTextLayout)
        case action(ResourceNode,ActionPresentation)
        public var node:ResourceNode {
            switch self { case .markdown(let node,_),.command(let node,_),.action(let node,_):node }
        }
        func height(width:Double)->Double {
            switch self {
            case .markdown(let node,let text):MarkdownRenderer.height(markdown:text,width:width)+(node.content.kind == .message ? 22:0)
            case .command(_,let layout):layout.height
            case .action(_,let value):ActionRenderer().height(value,width:width-24)+24
            }
        }
    }
    public let cells:[Cell]
    public init(root:ResourceNode,snapshot:WorkspaceSnapshot,includeRoot:Bool=false,index suppliedIndex:WorkspaceIndex?=nil,previous:Notebook?=nil) {
        let index=suppliedIndex ?? WorkspaceIndex(snapshot)
        var pending=includeRoot ? [root]:index.children(of:root.id)
        var visited=Set<String>(),records:[ResourceNode]=[]
        while let node=pending.popLast(),visited.insert(node.id).inserted {
            pending.append(contentsOf:index.children(of:node.id))
            if node.content.kind == .message || node.content.kind == .note ||
                (node.content.kind == .process && node.execution?.isSession != true) { records.append(node) }
        }
        // Timestamp order interleaves shell and model events; structural tree order
        // would put every command before every reply merely because it owns a shell.
        records.sort { a,b in a.createdAt==b.createdAt ? a.id<b.id:a.createdAt<b.createdAt }
        let previousCells=Dictionary(uniqueKeysWithValues:(previous?.cells ?? []).map { ($0.node.id,$0) })
        cells=records.suffix(1000).map { node in
            if node.actionCall != nil || node.actionResult != nil { return .action(node,ActionPresentation(node:node,snapshot:snapshot)) }
            if case .process(let command)=node.content {
                if case .command(let old,let layout)=previousCells[node.id],old.content==node.content,old.output==node.output { return .command(node,layout) }
                return .command(node,SourceTextLayout("$ "+command+"\n"+node.output))
            }
            if case .message(_,let body)=node.content {
                let pending=body.isEmpty && node.status == .running ? "Thinking…":body
                return .markdown(node,pending+(node.output.isEmpty ? "":"\n\n"+node.output))
            }
            return .markdown(node,node.content.text)
        }
    }
    public func height(width:Double)->Double { cells.reduce(0) { $0+$1.height(width:width)+12 } }
    public func draw(snapshot:WorkspaceSnapshot,in rect:Rect,scroll:Double,into list:inout DisplayList) {
        var y=rect.y-scroll
        let firstHit=list.hits.count
        list.commands.append(.clip(rect)); defer {
            list.commands.append(.unclip)
            for i in firstHit..<list.hits.count { list.hits[i].rect=list.hits[i].rect.clipped(to:rect) }
        }
        for cell in cells {
            let height=cell.height(width:rect.width)
            defer { y+=height+12 }
            guard y+height>=rect.y,y<rect.y+rect.height else { continue }
            let viewport=Rect(rect.x,y,rect.width,height),visible=viewport.clipped(to:rect),firstDocument=list.textDocuments.count
            switch cell {
            case .markdown(let node,let text):
                if case .message(let role,_)=node.content {
                    list.text(role.capitalized,rect.x+18,y+7,rect.width-36,size:10,ink:.muted)
                    let body=Rect(rect.x,y+22,rect.width,height-22),clipped=body.clipped(to:rect)
                    MarkdownRenderer().draw(markdown:text,in:clipped,scroll:clipped.y-body.y,into:&list)
                } else { MarkdownRenderer().draw(markdown:text,in:visible,scroll:visible.y-y,into:&list) }
            case .command(_,let layout):SourceTextRenderer().draw(layout:layout,path:nil,in:visible,scroll:visible.y-y,lineNumbers:false,into:&list)
            case .action(let node,_):ActionRenderer().draw(node:node,snapshot:snapshot,in:visible,scroll:visible.y-y,into:&list)
            }
            for i in firstDocument..<list.textDocuments.count {
                list.textDocuments[i].id=cell.node.id+":"+String(i-firstDocument)
                list.textDocuments[i].viewport=list.textDocuments[i].viewport.clipped(to:rect)
            }
        }
        if cells.isEmpty { list.text("Start a session",rect.x+18,rect.y+18,rect.width-36,ink:.muted) }
    }
}
