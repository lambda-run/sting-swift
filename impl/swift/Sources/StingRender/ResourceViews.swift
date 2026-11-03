import Foundation
import StingProtocol

public extension ResourceViewKind {
    static func preferred(for node:ResourceNode)->Self {
        if let path=node.filePath {
            if path.hasSuffix(".chart.json") { return .chart }
            let ext=URL(fileURLWithPath:path).pathExtension.lowercased()
            if ["png","jpg","jpeg","gif","heic","tiff","webp"].contains(ext) { return .image }
            if ext=="md" { return .markdown }
            if case .textFile = node.content { return .text }
            return .hex
        }
        return .markdown
    }
}
public extension ResourceNode {
    var filePath:String? { switch content { case .artifact(let path),.textFile(let path,_):path; default:nil } }
}

public struct HexRenderer:Sendable {
    public init() {}
    public static func columns(width:Double)->Int { max(4,min(16,Int((width-120)/30))) }
    public func draw(_ data:Data,totalBytes:Int,selection:Int?=nil,in rect:Rect,scroll:Double,into list:inout DisplayList) {
        list.commands.append(.clip(rect)); defer { list.commands.append(.unclip) }
        let columns=Self.columns(width:rect.width)
        let first=max(0,Int(scroll/22))*columns
        let rows=max(0,Int(rect.height/22)+1)
        let bytes=Array(data)
        for row in 0..<rows {
            let offset=first+row*columns
            guard offset<bytes.count else { break }
            let y=rect.y+12+Double(row)*22
            list.text(String(format:"%08X",offset),rect.x+12,y,74,size:10,ink:.muted,mono:true)
            var ascii=""
            for j in 0..<columns where offset+j<bytes.count {
                let value=bytes[offset+j],x=rect.x+98+Double(j)*24
                if selection==offset+j { list.fill(Rect(x-3,y-2,23,20),.selected) }
                list.text(String(format:"%02X",value),x,y,23,size:11,ink:selection==offset+j ? .accent:.text,mono:true)
                list.hits.append(HitRegion(Rect(x-3,y-2,24,22),.hexSelect,String(offset+j)))
                ascii.append(value>=32 && value<127 ? Character(UnicodeScalar(value)):"·")
            }
            list.text(ascii,rect.x+105+Double(columns)*24,y,Double(columns)*9,size:11,ink:.muted,mono:true)
        }
        if totalBytes>data.count { list.text("Preview: first \(MetricFormatting.bytes(Double(data.count))) of \(MetricFormatting.bytes(Double(totalBytes)))",rect.x+12,rect.y+rect.height-24,rect.width-24,size:10,ink:.muted) }
    }
}

public extension ResourceViewKind {
    var commandID:CommandID {
        switch self {
        case .automatic:.viewAutomatic
        case .text:.viewText
        case .markdown:.viewMarkdown
        case .image:.viewImage
        case .hex:.viewHex
        case .chart:.viewChart
        }
    }
    init?(commandID:CommandID) {
        guard let kind=Self.allCases.first(where:{$0.commandID==commandID}) else { return nil }
        self=kind
    }
}
