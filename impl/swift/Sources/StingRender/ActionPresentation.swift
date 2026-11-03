import Foundation
import StingProtocol

/// Presentation of a recorded action, never an instruction to execute it.
public struct ActionPresentation:Sendable {
    public struct Row:Sendable {
        public let title:String
        public let detail:String
        public let resourceID:String?
    }
    public enum Status:Sendable,Equatable {
        case declined, operation(NodeStatus)
        public var title:String {
            switch self { case .declined: "Declined"; case .operation(let status):status.rawValue.capitalized }
        }
    }
    public let title:String
    public let status:Status
    public let summary:String
    public let rows:[Row]
    public let text:String
    public let code:Bool
    public init(node:ResourceNode,snapshot:WorkspaceSnapshot) {
        let call=node.actionCall, result=node.actionResult

        title=BuiltinAction(rawValue:call?.name ?? "")?.title ?? (call?.name ?? node.title).replacingOccurrences(of:"_",with:" ").capitalized
        let fields: [String:ActionValue]
        if case .object(let value)=result?.content { fields=value } else { fields=[:] }
        let operation=fields[ActionField.operationID.rawValue]?.string.flatMap { snapshot.node($0) }
        status=result?.failure == .denied ? .declined:result?.isError == true ? .operation(.failed):.operation(operation?.status ?? (result == nil ? node.status:.complete))
        let target=call?.arguments[ActionField.resourceID.rawValue]?.string.flatMap { snapshot.node($0) }
        var collected:[Row]=[],body="",isCode=false
        if result?.isError == true {
            body=result?.content.string ?? "The action could not be completed."
        } else if call?.name==BuiltinAction.resourceList.rawValue,case .array(let children)=fields[ActionField.children.rawValue] {
            for child in children.prefix(100) {
                guard case .object(let item)=child else { continue }
                let id=item[ActionField.id.rawValue]?.string
                collected.append(Row(title:id.flatMap { snapshot.node($0)?.title } ?? item[ActionField.title.rawValue]?.string ?? "Resource",detail:[item[ActionField.kind.rawValue]?.string,item[ActionField.status.rawValue]?.string].compactMap{$0}.joined(separator:" · "),resourceID:id))
            }
            if children.count>100 || fields[ActionField.truncated.rawValue] == .bool(true) { collected.append(Row(title:"More resources available",detail:"Open the resource tree to see the rest",resourceID:target?.id)) }
        } else if call?.name==BuiltinAction.resourceRemove.rawValue,case .array(let removed)=fields[ActionField.removed.rawValue] {
            for entry in removed.prefix(100) {
                guard case .object(let item)=entry else { continue }
                collected.append(Row(title:item[ActionField.title.rawValue]?.string ?? "Saved item",detail:"Removed",resourceID:nil))
            }
            body="Removed from this workspace. ⌘Z to undo."
        } else if let operation {
            collected.append(Row(title:operation.title,detail:"Open output",resourceID:operation.id))
            body=call?.arguments[ActionField.command.rawValue]?.string ?? ""
            if let directory=call?.arguments[ActionField.directory.rawValue]?.string { collected.append(Row(title:"Directory",detail:directory,resourceID:nil)) }
            isCode=true
        } else if call?.name==BuiltinAction.resourceRead.rawValue {
            body=[fields[ActionField.content.rawValue]?.string,fields[ActionField.output.rawValue]?.string].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:"\n\n")
            isCode=target?.filePath != nil || target?.content.kind == .process
        } else if call?.name==BuiltinAction.resourceRename.rawValue || call?.name==BuiltinAction.fileEdit.rawValue || call?.name==BuiltinAction.uiOpen.rawValue {
            if let target { collected.append(Row(title:target.title,detail:call?.name==BuiltinAction.fileEdit.rawValue ? "Changes saved":"Open resource",resourceID:target.id)) }
        } else if !fields.isEmpty {
            for key in fields.keys.sorted().prefix(24) { collected.append(Row(title:key.replacingOccurrences(of:"_",with:" ").capitalized,detail:Self.describe(fields[key]!),resourceID:nil)) }
        } else { body=result?.content.string ?? "" }
        if call?.name==BuiltinAction.resourceRemove.rawValue,case .number(let total)=fields[ActionField.totalCount.rawValue] {
            summary="\(Int(total)) saved items removed"
        } else {
            summary=call?.name==BuiltinAction.resourceList.rawValue ? "\(collected.filter{$0.resourceID != nil}.count) resources · \(target?.title ?? "Workspace")":target?.title ?? ""
        }
        rows=collected; text=String(body.prefix(8000)); code=isCode
    }
    public static func raw(_ node:ResourceNode)->String {
        struct Audit:Encodable { let call:ActionCall?; let result:ActionResult? }
        let encoder=JSONEncoder(); encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        return (try? encoder.encode(Audit(call:node.actionCall,result:node.actionResult))).map { String(decoding:$0,as:UTF8.self) } ?? node.output
    }
    private static func describe(_ value:ActionValue)->String {
        switch value {
        case .string(let value):return value
        case .number(let value):return value.formatted()
        case .bool(let value):return value ? "Yes":"No"
        case .array(let value):return "\(value.count) items"
        case .object(let value):return "\(value.count) fields"
        case .null:return "—"
        }
    }
}

public struct ActionRenderer:ContentRenderer {
    public init() {}
    public func height(_ presentation:ActionPresentation,width:Double)->Double {
        92+Double(presentation.rows.count)*40+(presentation.text.isEmpty ? 0:MarkdownRenderer.height(markdown:presentation.code ? "```\n"+presentation.text+"\n```":presentation.text,width:width-24))+12
    }
    public func draw(node:ResourceNode,snapshot:WorkspaceSnapshot,in rect:Rect,scroll:Double,into list:inout DisplayList) {
        let value=ActionPresentation(node:node,snapshot:snapshot)
        let card=Rect(rect.x+12,rect.y+12-scroll,max(0,rect.width-24),height(value,width:rect.width-24))
        let firstHit=list.hits.count
        list.commands.append(.clip(rect)); defer {
            list.commands.append(.unclip)
            for i in firstHit..<list.hits.count { list.hits[i].rect=list.hits[i].rect.clipped(to:rect) }
        }
        list.commands.append(.rounded(card,10,.raised))
        list.text(value.title,card.x+16,card.y+14,max(0,card.width-200),size:13)
        list.text(value.status.title,card.x+card.width-176,card.y+16,82,size:11,ink:value.status == .operation(.failed) ? .syntaxString:.accent)
        list.text("Raw JSON",card.x+card.width-88,card.y+16,76,size:10,ink:.muted)
        list.hits.append(HitRegion(Rect(card.x+card.width-92,card.y+4,88,34),.actionRaw,node.id))
        list.text(value.summary,card.x+16,card.y+43,card.width-32,size:11,ink:.muted)
        var y=card.y+76
        for row in value.rows {
            list.commands.append(.line(card.x+16,y-5,card.x+card.width-16,y-5,1,.line))
            list.text(row.title,card.x+16,y+3,card.width*0.6-24,size:12)
            list.text(row.detail,card.x+card.width*0.6,y+4,card.width*0.4-20,size:10,ink:.muted)
            if let id=row.resourceID { list.hits.append(HitRegion(Rect(card.x+8,y-3,card.width-16,38),.actionResource,id)) }
            y+=40
        }
        if !value.text.isEmpty {
            if value.code { SourceTextRenderer().draw(text:value.text,path:nil,in:Rect(card.x+8,y,card.width-16,card.height-(y-card.y)-8),into:&list) }
            else { MarkdownRenderer().draw(markdown:value.text,in:Rect(card.x+4,y,card.width-8,card.height-(y-card.y)-8),into:&list) }
        }
    }
}
