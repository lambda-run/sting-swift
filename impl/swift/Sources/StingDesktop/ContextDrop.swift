import AppKit

extension NSPasteboard.PasteboardType {
    static let stingResources = NSPasteboard.PasteboardType("run.lambda.sting.resources")
    static let stingResource = NSPasteboard.PasteboardType("run.lambda.sting.resource") }

/// One payload decoder for the composer surface and its native text input.
@MainActor
enum ContextDrop {
    struct Payload {
        var urls:[URL]
        var ids:[String]
        var count:Int { urls.count+ids.count }
    }
    static func payload(_ board:NSPasteboard)->Payload {
        let ids=Array(Set(board.pasteboardItems?.flatMap { item -> [String] in
            if let data=item.data(forType:.stingResources),let ids=try? JSONDecoder().decode([String].self,from:data) { return ids }
            return item.string(forType:.stingResource).map { [$0] } ?? []
        } ?? [])).sorted()
        // A tree drag may also carry its file URL for other apps; attach it only once.
        let urls=ids.isEmpty ? board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []:[]
        return Payload(urls:Array(Set(urls)),ids:ids)
    }
    static func hint(_ payload:Payload)->String {
        if payload.count==1,let url=payload.urls.first { return "Attach \(url.lastPathComponent)" }
        return payload.count==1 ? "Attach resource":"Attach \(payload.count) items"
    }
    static func dragPreview(title:String)->NSImage {
        let attributes:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:12,weight:.medium),.foregroundColor:NSColor.labelColor]
        let label=String(title.prefix(60))
        let width=min(320,max(110,(label as NSString).size(withAttributes:attributes).width+46))
        let image=NSImage(size:NSSize(width:width,height:34))
        image.lockFocus()
        NSColor.controlBackgroundColor.withAlphaComponent(0.96).setFill()
        NSBezierPath(roundedRect:NSRect(x:0,y:0,width:width,height:34),xRadius:9,yRadius:9).fill()
        NSImage(systemSymbolName:"doc",accessibilityDescription:nil)?.draw(in:NSRect(x:10,y:9,width:16,height:16))
        (label as NSString).draw(in:NSRect(x:34,y:8,width:width-42,height:19),withAttributes:attributes)
        image.unlockFocus(); return image
    }
}
