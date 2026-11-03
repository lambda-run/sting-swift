import Foundation
import StingProtocol

public protocol ContentRenderer: Sendable {
    func draw(node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double, into list: inout DisplayList)
}

public struct MarkdownRenderer: ContentRenderer {
    public init() {}
    public func draw(node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double, into list: inout DisplayList) {
        draw(markdown: node.content.text, in: rect, scroll: scroll, into: &list)
    }
    public func draw(markdown: String, in rect: Rect, scroll: Double = 0, into list: inout DisplayList) {
        list.commands.append(.clip(rect)); defer { list.commands.append(.unclip) }
        var y=rect.y+18-scroll; var code=false
        var selectable="",selections:[SelectableLine]=[]
        for source in markdown.components(separatedBy: "\n") {
            if source.hasPrefix("```") { code.toggle(); y += 10; continue }
            var line=source, size=12.5, ink=Ink.text
            if code { ink = .accent }
            else if line.hasPrefix("# ") { line=String(line.dropFirst(2)); size=22 }
            else if line.hasPrefix("## ") { line=String(line.dropFirst(3)); size=17 }
            else if line.hasPrefix("### ") { line=String(line.dropFirst(4)); size=14 }
            else if line.hasPrefix("- ") { line="• " + line.dropFirst(2) }
            else if line.hasPrefix("> ") { line=String(line.dropFirst(2)); ink = .muted }
            if line.isEmpty { selectable+="\n"; y += 12; continue }
            let lines=Self.wrap(line, width: rect.width-36, size:size)
            for wrapped in lines {
                if code { list.fill(Rect(rect.x+12,y-2,rect.width-24,size*1.6),.raised) }
                if y+size*1.6 >= rect.y && y < rect.y+rect.height {
                    list.text(wrapped,rect.x+18,y,rect.width-36,size:size,ink:ink,mono:code)
                    selections.append(SelectableLine(rect:Rect(rect.x+18,y,rect.width-36,size*1.6),text:wrapped,start:selectable.utf16.count,size:size,mono:code))
                }
                selectable+=wrapped+"\n"
                y += size*1.65
            }
            y += code ? 0 : 5
        }
        list.textDocuments.append(SelectableDocument(text:selectable,viewport:rect,lines:selections))
    }
    public static func height(markdown:String,width:Double)->Double {
        var height=18.0,code=false
        for source in markdown.components(separatedBy:"\n") {
            if source.hasPrefix("```") { code.toggle(); height+=10; continue }
            if source.isEmpty { height+=12; continue }
            var line=source,size=12.5
            if !code {
                if line.hasPrefix("# ") { line=String(line.dropFirst(2)); size=22 }
                else if line.hasPrefix("## ") { line=String(line.dropFirst(3)); size=17 }
                else if line.hasPrefix("### ") { line=String(line.dropFirst(4)); size=14 }
                else if line.hasPrefix("- ") { line="• "+line.dropFirst(2) }
                else if line.hasPrefix("> ") { line=String(line.dropFirst(2)) }
            }
            height+=Double(wrap(line,width:width-36,size:size).count)*size*1.65+(code ? 0:5)
        }
        return height+10
    }
    public static func wrap(_ text: String, width: Double, size: Double) -> [String] {
        let columns=max(5,Int(width/(size*0.55)))
        var lines: [String]=[], current=""
        for word in text.split(separator:" ",omittingEmptySubsequences:false) {
            if current.count+word.count+1 > columns && !current.isEmpty { lines.append(current); current="" }
            if word.count > columns {
                var remaining=String(word)
                if !current.isEmpty { lines.append(current); current="" }
                while remaining.count > columns { lines.append(String(remaining.prefix(columns))); remaining=String(remaining.dropFirst(columns)) }
                current=remaining
            } else { current += (current.isEmpty ? "" : " ") + word }
        }
        if !current.isEmpty { lines.append(current) }; return lines.isEmpty ? [""] : lines
    }
}

public struct ChartRenderer {
    public init() {}
    public func draw(samples: [(String, Double)], in rect: Rect, into list: inout DisplayList) {
        list.commands.append(.clip(rect)); defer { list.commands.append(.unclip) }
        guard !samples.isEmpty else { list.text("No measurements yet",rect.x+18,rect.y+48,rect.width-36,ink:.muted); return }
        let plot=Rect(rect.x+48,rect.y+50,max(0,rect.width-70),max(0,rect.height-90))
        let maximum=max(1,samples.map(\.1).max() ?? 1)
        for i in 0...4 {
            let y=plot.y+plot.height*Double(i)/4
            list.commands.append(.line(plot.x,y,plot.x+plot.width,y,1,.line))
            list.text(String(Int(maximum*(1-Double(i)/4))),rect.x+4,y-6,40,size:9,ink:.muted,mono:true)
        }
        let step=plot.width/Double(samples.count)
        for (i,sample) in samples.enumerated() {
            let h=plot.height*max(0,sample.1)/maximum
            list.fill(Rect(plot.x+Double(i)*step+5,plot.y+plot.height-h,max(1,step-10),h),.accent)
            list.text(sample.0,plot.x+Double(i)*step+4,plot.y+plot.height+8,step-8,size:9,ink:.muted)
        }
    }
}

public struct RendererRegistry: Sendable {
    public init() {}
    public func draw(_ node:ResourceNode,snapshot:WorkspaceSnapshot,in rect:Rect,scroll:Double,view:ResourceViewKind = .automatic,binary:BinaryDocument?=nil,bytes:Data?=nil,selection:Int?=nil,into list:inout DisplayList) {
        let firstDocument=list.textDocuments.count
        defer {
            for index in firstDocument..<list.textDocuments.count where list.textDocuments[index].id.isEmpty { list.textDocuments[index].id=node.id+":"+view.rawValue+":"+String(index-firstDocument) }
        }
        let kind=view == .automatic ? ResourceViewKind.preferred(for:node):view
        if kind == .hex {
            if let binary { HexRenderer().draw(bytes ?? binary.bytes,totalBytes:binary.totalBytes,selection:selection,in:rect,scroll:scroll,into:&list) }
            else { list.text("Loading bytes…",rect.x+16,rect.y+16,rect.width-32,ink:.muted) }
            return
        }
        if kind == .image,let path=node.filePath { list.commands.append(.clip(rect)); list.commands.append(.image(rect.inset(16),path)); list.commands.append(.unclip); return }
        if kind == .chart {
            do { let plot=try JSONDecoder().decode(Plot.self,from:Data(node.content.text.utf8)); try plot.validate(); plot.draw(in:rect,into:&list) }
            catch { list.text("Invalid chart: \(error.localizedDescription)",rect.x+16,rect.y+16,rect.width-32,ink:.muted) }
            return
        }
        if kind == .text {
            if node.actionCall != nil || node.actionResult != nil { SourceTextRenderer().draw(text:ActionPresentation.raw(node),path:"action.json",in:rect,scroll:scroll,into:&list) }
            else { SourceTextRenderer().draw(node:node,snapshot:snapshot,in:rect,scroll:scroll,into:&list) }
            return
        }
        drawNatural(node,snapshot:snapshot,in:rect,scroll:scroll,into:&list)
    }
    private func drawNatural(_ node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double, into list: inout DisplayList) {
        if node.actionCall != nil || node.actionResult != nil { ActionRenderer().draw(node:node,snapshot:snapshot,in:rect,scroll:scroll,into:&list); return }
        switch node.content {
        case .process(let command):
            if node.execution?.isSession==true,!snapshot.children(of:node.id).isEmpty { Notebook(root:node,snapshot:snapshot).draw(snapshot:snapshot,in:rect,scroll:scroll,into:&list) }
            else { SourceTextRenderer().draw(text:node.execution?.isSession == true ? node.output:"$ \(command)\n\(node.output)",path:nil,in:rect,scroll:scroll,lineNumbers:false,into:&list) }
        case .artifact(let path):
            list.commands.append(.clip(rect)); list.commands.append(.image(rect.inset(16),path)); list.commands.append(.unclip)
        case .textFile(let path,let body):
            if path.hasSuffix(".md") { MarkdownRenderer().draw(markdown:body,in:rect,scroll:scroll,into:&list) }
            else { SourceTextRenderer().draw(text:body,path:path,in:rect,scroll:scroll,into:&list) }
        case .message(let role,let body):
            if !snapshot.children(of:node.id).isEmpty { ConversationRenderer().draw(node:node,snapshot:snapshot,in:rect,scroll:scroll,includeRoot:true,into:&list) }
            else { MarkdownRenderer().draw(markdown:"### \(role.capitalized)\n\n\(body)\n\n\(node.output)",in:rect,scroll:scroll,into:&list) }
        case .note:
            MarkdownRenderer().draw(node:node,snapshot:snapshot,in:rect,scroll:scroll,into:&list)
        case .conversation, .agent:
            ConversationRenderer().draw(node:node,snapshot:snapshot,in:rect,scroll:scroll,into:&list)
        case .workspace,.project,.directory,.folder,.machine:
            MarkdownRenderer().draw(markdown:"# \(node.title)\n\n\(node.content.text)\n\n"+snapshot.children(of:node.id).map { "- \($0.title)" }.joined(separator:"\n"),in:rect,scroll:scroll,into:&list)
        }
    }
}


public struct ConversationRenderer:ContentRenderer {
    public init() {}
    public func draw(node:ResourceNode,snapshot:WorkspaceSnapshot,in rect:Rect,scroll:Double,into list:inout DisplayList) {
        draw(node:node,snapshot:snapshot,in:rect,scroll:scroll,includeRoot:false,into:&list)
    }
    public func draw(node:ResourceNode,snapshot:WorkspaceSnapshot,in rect:Rect,scroll:Double,includeRoot:Bool,into list:inout DisplayList) {
        Notebook(root:node,snapshot:snapshot,includeRoot:includeRoot).draw(snapshot:snapshot,in:rect,scroll:scroll,into:&list)
    }
}
