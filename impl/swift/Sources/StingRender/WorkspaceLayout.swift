import Foundation
import StingProtocol

public struct CanvasState: Sendable {
    public var selectedID: String? = nil
    public var selectedIDs:Set<String>=[]
    public var visualRows=false
    public var highlightedID: String?
    public var expanded: Set<String> = []
    public var collapsed:Set<String>=[]
    public func isExpanded(_ id:String)->Bool { expanded.contains(id) || ((!query.isEmpty || [.running,.chats,.files].contains(quickView)) && !collapsed.contains(id)) }
    public func isExpanded(_ node:ResourceNode)->Bool {
        guard !collapsed.contains(node.id) else { return false }
        return isExpanded(node.id) || node.content == .workspace || node.content.isLocalMachine
    }
    public var query = ""
    public var treeScroll = 0.0
    public var paneScroll: [String: Double] = [:]
    public var inputHeights:[String:Double]=[:]
    public var notebooks:[String:Notebook]=[:]
    public var activePane = "tree"
    public var sidebar = true
    public var quickView:QuickView = .all
    public var treeGuides = true
    public var showHiddenFiles = false
    public var avatarNormalPath:String?
    public var avatarAttentionPath:String?
    public var inscriptionPath:String?
    public var inscriptionHovered=false
    public var avatarState:AvatarState = .normal
    public var unreadCount=0
    public var attentionInk=Ink(0.45,0.8,1)
    public var animationTime=0.0
    public var reduceMotion=false
    public var glass=false
    public var columns:[MetricColumn] = [.status,.tokens,.tps,.ram]
    public var slots=MetricSlots()
    public var sortColumn:MetricColumn?
    public var sortDescending=true
    public var panes: PaneTree = .split(.horizontal,0.82,.split(.vertical,0.55,.leaf(Pane(id:"tree",resourceID:nil,content:.tree)),.leaf(Pane(id:"main",resourceID:nil))),.leaf(Pane(id:"inspector",resourceID:nil,content:.inspector)))
    public var hiddenInspectors:[PaneAttachment]=[]
    public var normalMode = true
    public var shortcuts:[CommandID:String]=[:]
    public var editing:[String:String]=[:]
    public var binary:[String:BinaryDocument]=[:]
    public var hexEditing:[String:String]=[:]
    public var hexBytes:[String:Data]=[:]
    public var hexSelections:[String:Int]=[:]
    public var pendingKeys=""
    public init() {}
}

public struct TreeProjection:Sendable {
    public let rows:[(ResourceNode,Int)]
    public let subtreeEnds:[String:Int]
    public init(rows:[(ResourceNode,Int)]) {
        self.rows=rows
        var ends:[String:Int]=[:],stack:[(String,Int)]=[]
        for (i,entry) in rows.enumerated() {
            while let last=stack.last,last.1>=entry.1 { ends[last.0]=i-1; stack.removeLast() }
            stack.append((entry.0.id,entry.1))
        }
        for entry in stack { ends[entry.0]=rows.count-1 }
        subtreeEnds=ends
    }
}
public struct TreeProjectionKey:Equatable,Sendable {
    private let revision:Int
    private let query:String
    private let view:QuickView
    private let hidden:Bool
    private let expanded,collapsed:Set<String>
    private let column:MetricColumn?
    private let descending:Bool
    public init(revision:Int,state:CanvasState) {
        self.revision=revision; query=state.query; view=state.quickView; hidden=state.showHiddenFiles
        expanded=state.expanded; collapsed=state.collapsed; column=state.sortColumn; descending=state.sortDescending
    }
}
public struct WorkspaceLayout: Sendable {
    public init() {}
    public func workspaceRect(width:Double,height:Double,sidebar:Bool=true)->Rect {
        let left=sidebar ? WorkspaceStyle.sidebarWidth:0
        return Rect(left,WorkspaceChrome.height,max(0,width-left),max(0,height-WorkspaceStyle.footerHeight-WorkspaceChrome.height))
    }
    public func rows(snapshot: WorkspaceSnapshot, state: CanvasState,index suppliedIndex:WorkspaceIndex?=nil) -> [(ResourceNode, Int)] {
        let index=suppliedIndex ?? WorkspaceIndex(snapshot)
        var result: [(ResourceNode,Int)] = []
        let filtering=state.quickView != .all || !state.query.isEmpty
        let matches=filtering ? Set(snapshot.nodes.filter { state.quickView.includes($0,index:index) && (state.query.isEmpty || ($0.title+" "+$0.content.text).localizedCaseInsensitiveContains(state.query)) }.map(\.id)):[]
        var visible=matches
        if state.quickView != .all || !state.query.isEmpty {
            for id in matches {
                var parent=index.node(id)?.parentID
                while let id=parent {
                    guard visible.insert(id).inserted else { break }
                    parent=index.node(id)?.parentID
                }
            }
        }
        func orderedChildren(_ parent:String?)->[ResourceNode] {
            var children=index.children(of:parent)
            if let column=state.sortColumn {
                children=children.enumerated().sorted { a,b in
                    if column == .status {
                        let lhs=a.element.status.rawValue,rhs=b.element.status.rawValue
                        return lhs==rhs ? a.offset<b.offset:(state.sortDescending ? lhs>rhs:lhs<rhs)
                    }
                    let lhs=column.number(in:index.aggregate(a.element.id)),rhs=column.number(in:index.aggregate(b.element.id))
                    if lhs==rhs { return a.offset<b.offset }; if lhs==nil { return false }; if rhs==nil { return true }
                    return state.sortDescending ? lhs!>rhs!:lhs!<rhs!
                }.map(\.element)
            }
            return children
        }
        var pending=orderedChildren(nil).reversed().map { ($0,0) }
        while let (node,depth)=pending.popLast() {
            guard !filtering || visible.contains(node.id) else { continue }
            if !state.showHiddenFiles && (node.isHidden==true || (node.filePath != nil && node.title.hasPrefix("."))) { continue }
            result.append((node,depth))
            if state.isExpanded(node) { pending.append(contentsOf:orderedChildren(node.id).reversed().map { ($0,depth+1) }) }
        }
        return result
    }
    public func draw(snapshot: WorkspaceSnapshot, state: CanvasState, width: Double, height: Double, frames: [String:Rect],index suppliedIndex:WorkspaceIndex?=nil,projection suppliedProjection:TreeProjection?=nil) -> DisplayList {
        let index=suppliedIndex ?? WorkspaceIndex(snapshot)
        var projection=suppliedProjection
        var list=DisplayList(width:width,height:height)
        let left=state.sidebar ? WorkspaceStyle.sidebarWidth:0
        list.fill(Rect(0,0,width,height),.background)
        if state.sidebar {
            list.fill(Rect(0,WorkspaceChrome.height,left,height-WorkspaceChrome.height),.panel)
            if let normal=state.avatarNormalPath {
                AvatarRenderer.draw(state:state.avatarState,normal:normal,attention:state.avatarAttentionPath ?? normal,in:Rect(20,WorkspaceChrome.height+17,32,32),time:state.animationTime,reducedMotion:state.reduceMotion,attentionInk:state.attentionInk,into:&list)
                list.hits.append(HitRegion(Rect(14,WorkspaceChrome.height+11,40,40),.attention))
            }
            let brand=state.unreadCount>0 ? "STING (\(state.unreadCount))":"STING"
            list.commands.append(.wordmark(Rect(60,WorkspaceChrome.height+19,left-68,38),brand,state.avatarState == .attention ? state.attentionInk:.text))
            list.hits.append(HitRegion(Rect(14,WorkspaceChrome.height+11,left-28,40),.attention))
            let nav:[(String,QuickView,IconName)]=[("All resources",.all,.workspace),("This Mac",.local,.machine),("Running",.running,.process),("Conversations",.chats,.conversation),("Artifacts",.files,.artifact)]
            for (i,item) in nav.enumerated() {
                let rect=Rect(12,WorkspaceChrome.height+74+Double(i)*38,left-24,32)
                if state.quickView==item.1 { list.commands.append(.rounded(rect,8,.selected)) }
                let ink:Ink=state.quickView==item.1 ? .text:.muted
                list.commands.append(.icon(Rect(24,rect.y+8,16,16),item.2,ink))
                list.text(item.0,50,rect.y+7,left-66,size:12,ink:ink)
                list.hits.append(HitRegion(rect,.nav,item.1.rawValue))
            }
            if height>440 {
                list.commands.append(.icon(Rect(24,height-65,16,16),.settings,.muted))
                list.text("Settings",50,height-65,left-66,size:11,ink:.muted)
                list.hits.append(HitRegion(Rect(12,height-76,left-24,36),.settings))
            }
        }
        let registry=RendererRegistry()
        let paneFrames=frames.isEmpty ? state.panes.frames(in:workspaceRect(width:width,height:height,sidebar:state.sidebar)):frames
        for pane in state.panes.leaves {
            guard let frame=paneFrames[pane.id] else { continue }
            let surface=WorkspaceStyle.surface(frame)
            list.commands.append(.rounded(surface,12,.panel))
            list.commands.append(.clipRounded(surface,12))
            var border=Ink.line; border.a=state.glass ? 0.26:0.30
            list.commands.append(.roundedStroke(surface.inset(0.5),WorkspaceStyle.paneRadius,0.75,border))
            list.hits.append(HitRegion(frame,.focusPane,pane.id))
            if pane.content != .resource {
                list.commands.append(.icon(Rect(surface.x+surface.width-27,surface.y+11,12,12),.close,.muted))
                list.hits.append(HitRegion(Rect(surface.x+surface.width-36,surface.y+4,32,28),.closePane,pane.id))
                let content=WorkspaceStyle.content(frame)
                if pane.content == .tree {
                    if projection==nil { projection=TreeProjection(rows:rows(snapshot:snapshot,state:state,index:index)) }
                    drawTree(snapshot:snapshot,index:index,projection:projection!,state:state,in:content,into:&list)
                }
                else {
                    list.text("Inspector",surface.x+16,surface.y+11,surface.width-60,size:11,ink:.muted)
                    drawInspector(snapshot:snapshot,index:index,state:state,in:content,into:&list)
                }
                list.commands.append(.unclip)
                continue
            }
            let editingID=state.editing[pane.id]
            let node=index.node(editingID ?? state.hexEditing[pane.id] ?? pane.resourceID)
            if let node {
                let status=node.execution?.isSession == true ? (node.status == .running ? (index.children(of:node.id).contains(where:{$0.status == .running}) ? " · Running":" · Ready"):" · Ended"):""
                list.text(node.title+status+(editingID == nil ? "":" · Editing"),surface.x+16,surface.y+11,surface.width-62,size:12)
            }
            list.commands.append(.icon(Rect(surface.x+surface.width-27,surface.y+11,12,12),.close,.muted))
            list.hits.append(HitRegion(Rect(surface.x+surface.width-36,surface.y+4,32,28),.closePane,pane.id))
            let content=WorkspaceStyle.content(frame)
            let inputHeight=state.inputHeights[pane.id] ?? 0
            let viewport=Rect(content.x,content.y,content.width,max(0,content.height-inputHeight))
            if inputHeight>0 { list.commands.append(.line(content.x+16,viewport.y+viewport.height,content.x+content.width-16,viewport.y+viewport.height,1,.line)) }
            if let node,editingID==nil {
                let firstDocument=list.textDocuments.count
                if pane.view == .automatic,let notebook=state.notebooks[node.id] {
                    notebook.draw(snapshot:snapshot,in:viewport,scroll:state.paneScroll[pane.id] ?? 0,into:&list)
                } else {
                    registry.draw(node,snapshot:snapshot,in:viewport,scroll:state.paneScroll[pane.id] ?? 0,view:pane.view,binary:state.binary[node.id],bytes:state.hexBytes[node.id],selection:state.hexSelections[node.id],into:&list)
                }
                for index in firstDocument..<list.textDocuments.count { list.textDocuments[index].id=pane.id+":"+list.textDocuments[index].id }
            }
            list.commands.append(.unclip)

        }
        let footerY=height-WorkspaceStyle.footerHeight
        list.fill(Rect(0,footerY,width,WorkspaceStyle.footerHeight),.panel)
        let mode=state.normalMode ? (state.visualRows ? "VISUAL":"NORMAL"):"INSERT"
        list.text(mode,14,footerY+10,65,size:9,ink:.muted,mono:true)
        let path=state.selectedIDs.count>1 ? "\(state.selectedIDs.count) selected":state.selectedID.map { (index.ancestors(of:$0).map(\.title)+[index.node($0)?.title ?? ""]).joined(separator:" / ") } ?? "Workspace"
        // The engraving gets a natural-width slot; it never stretches to fit a narrow sidebar.
        let engravingWidth=min(430,max(0,width-350))
        let engravingX=(width-engravingWidth)/2
        list.text(path,85,footerY+9,max(0,engravingX-100),size:10,ink:.muted)
        if let inscription=state.inscriptionPath,engravingWidth>=240 {
            let engraving=Rect(engravingX,footerY+4,engravingWidth,24)
            if state.inscriptionHovered {
                var glow=state.attentionInk; glow.a=0.55
                list.commands.append(.imageGlow(engraving,inscription,4,glow))
            }
            list.commands.append(.tintedImage(engraving,inscription,state.inscriptionHovered ? state.attentionInk:.muted))
            list.hits.append(HitRegion(engraving,.inscription))
        }
        if !state.pendingKeys.isEmpty { list.text(state.pendingKeys,width-145,footerY+9,130,size:10,ink:.accent) }
        WorkspaceChrome.draw(width:width,unreadCount:state.unreadCount,attentionInk:state.attentionInk,into:&list)
        return list
    }
    private func drawTree(snapshot:WorkspaceSnapshot,index:WorkspaceIndex,projection:TreeProjection,state:CanvasState,in tree:Rect,into list:inout DisplayList) {
        let metricsWidth=max(0,tree.width*0.52-24)
        let metricsStart=tree.x+tree.width-metricsWidth-12
        let rowHeight=WorkspaceStyle.rowHeight
        let metricCapacity=WorkspaceStyle.metricCapacity(width:metricsWidth)
        let visibleRows=projection.rows,guideEnds=projection.subtreeEnds
        let selectedPath=Set((state.selectedID.map { index.ancestors(of:$0).map(\.id)+[$0] }) ?? [])
        list.commands.append(.clip(tree))
        let first=min(visibleRows.count,max(0,Int(state.treeScroll/rowHeight)))
        let end=min(visibleRows.count,first+max(0,Int(ceil(tree.height/rowHeight)))+2)
        for i in first..<end {
            let entry=visibleRows[i]
            let node=index.node(entry.0.id) ?? entry.0,depth=entry.1
            let y=tree.y+Double(i)*rowHeight-state.treeScroll
            guard y+rowHeight>tree.y && y<tree.y+tree.height else { continue }
            let row=Rect(tree.x+6,y+1,tree.width-12,rowHeight-2)
            if node.id == state.selectedID || state.selectedIDs.contains(node.id) { list.commands.append(.rounded(row,7,.selected)) }
            else if node.id == state.highlightedID { var hover=Ink.selected; hover.a=0.45; list.commands.append(.rounded(row,7,hover)) }
            let x=tree.x+14+Double(depth)*17
            if state.treeGuides {
                let ancestry=index.ancestors(of:node.id)
                for (level,ancestor) in ancestry.enumerated() where level<depth {
                    let gx=tree.x+21+Double(level)*17
                    var ink:Ink=selectedPath.contains(ancestor.id) ? .accent:.line
                    ink.a=selectedPath.contains(ancestor.id) ? 0.35:0.45
                    let bottom=(guideEnds[ancestor.id] ?? i)>i ? y+rowHeight:y+rowHeight/2
                    list.commands.append(.line(gx,y,gx,bottom,1,ink))
                    if level==depth-1 { list.commands.append(.line(gx,y+rowHeight/2,x-3,y+rowHeight/2,1,ink)) }
                }
                if (guideEnds[node.id] ?? i)>i {
                    var ink:Ink=selectedPath.contains(node.id) ? .accent:.line; ink.a=0.45
                    list.commands.append(.line(x+7,y+rowHeight/2+8,x+7,y+rowHeight,1,ink))
                }
            }
            let expandable = index.childCount(node.id)>0 || { switch node.content { case .project,.directory: return true; default: return false } }()
            if expandable {
                list.commands.append(.icon(Rect(x+2,y+rowHeight/2-5,10,10),state.isExpanded(node) ? .chevronDown:.chevronRight,.muted))
            }
            list.commands.append(.icon(Rect(x+17,y+rowHeight/2-8,16,16),IconName(kind:node.content.kind),.accent))
            let nameWidth=max(30,metricsStart-x-50)
            list.text(node.title,x+40,y+rowHeight/2-8,nameWidth,size:13)
            let metrics=index.aggregate(node.id)
            let columns=state.slots.resolve(node,metrics:metrics).prefix(metricCapacity)
            let columnWidth=metricsWidth/Double(metricCapacity)
            let values=columns.map { Self.value($0,node:node,metrics:metrics) }
            for (j,value) in values.enumerated() {
                list.commands.append(.rightText(Rect(metricsStart+Double(j)*columnWidth,y+rowHeight/2-7,max(0,columnWidth-12),16),value,10,node.status == .running && j==0 ? .accent:.muted,true))
            }
            list.hits.append(HitRegion(row,.select,node.id))
            if expandable { list.hits.append(HitRegion(Rect(x-3,y,19,rowHeight),.expand,node.id)) }
        }
        list.commands.append(.unclip)
    }
    private func drawInspector(snapshot:WorkspaceSnapshot,index:WorkspaceIndex,state:CanvasState,in tree:Rect,into list:inout DisplayList) {
        list.commands.append(.clip(tree)); defer { list.commands.append(.unclip) }
        guard let node=index.node(state.selectedID) else { return }
        let x=tree.x+16,width=max(0,tree.width-32),metrics=index.aggregate(node.id)
        list.text(node.title,x,tree.y+12,width,size:14)
        list.text(node.content.kind.rawValue.capitalized,x,tree.y+37,width,size:10,ink:.muted)
        var entries:[(String,String)]=[]
        if node.status != .idle { entries.append(("Status",node.status.rawValue.capitalized)) }
        let children=index.childCount(node.id)
        if children>0 { entries.append(("Items",MetricFormatting.count(children))) }
        if let value=metrics.cpuPercent { entries.append(("CPU",MetricFormatting.decimal(value)+"%")) }
        if let value=metrics.memoryBytes { entries.append(("Memory",Self.bytes(value))) }
        if let value=metrics.receiveBytesPerSecond { entries.append(("Download",Self.rate(value))) }
        if let value=metrics.sendBytesPerSecond { entries.append(("Upload",Self.rate(value))) }
        if let value=metrics.processCount { entries.append(("Processes",MetricFormatting.count(value))) }
        if let value=metrics.portCount { entries.append(("Ports",MetricFormatting.count(value))) }
        if let value=metrics.tokens { entries.append(("Tokens",Self.tokens(value))) }
        if let value=metrics.tokensPerSecond { entries.append(("Tokens / s",MetricFormatting.decimal(value))) }
        if let value=metrics.bytes,value>0 { entries.append(("Output",Self.bytes(value))) }
        for (index,item) in entries.enumerated() {
            let y=tree.y+76+Double(index)*38
            list.text(item.0,x,y,width*0.45,size:11,ink:.muted)
            list.commands.append(.rightText(Rect(x+width*0.45,y,width*0.55,18),item.1,11,.text,true))
        }
        if let path=node.filePath {
            let y=tree.y+76+Double(entries.count)*38
            list.text("Location",x,y,width,size:10,ink:.muted)
            MarkdownRenderer().draw(markdown:path,in:Rect(tree.x,y+16,tree.width,max(0,tree.height-(y-tree.y)-16)),into:&list)
        }
    }
    private static func tokens(_ n:Int?)->String { n.map(MetricFormatting.count) ?? "—" }
    private static func bytes(_ n:Int64?)->String { n.map { MetricFormatting.bytes(Double($0)) } ?? "—" }
    private static func rate(_ value:Double)->String { MetricFormatting.rate(value) }
    private static func value(_ column:MetricColumn,node:ResourceNode,metrics:Metrics)->String {
        switch column {
        case .status: return node.isDemo ? "Example":node.status.rawValue
        case .tokens: return metrics.tokens.map { tokens($0)+" tokens" } ?? "—"
        case .tps: return metrics.tokensPerSecond.map { MetricFormatting.decimal($0)+" tok/s" } ?? "—"
        case .ram: return metrics.memoryBytes.map { bytes($0)+" RAM" } ?? "—"
        case .cpu: return metrics.cpuPercent.map { MetricFormatting.decimal($0)+"% cpu" } ?? "—"
        case .bandwidth: return metrics.networkBytesPerSecond.map { MetricFormatting.rate($0) } ?? "—"
        case .processes: return metrics.processCount.map { MetricFormatting.count($0)+" procs" } ?? "—"
        case .ports: return metrics.portCount.map { MetricFormatting.count($0)+" ports" } ?? "—"
        case .download: return metrics.receiveBytesPerSecond.map { "↓ "+Self.rate($0) } ?? "—"
        case .upload: return metrics.sendBytesPerSecond.map { "↑ "+Self.rate($0) } ?? "—"
        case .cpuUser: return metrics.cpuUserPercent.map { MetricFormatting.decimal($0)+"% user" } ?? "—"
        case .cpuSystem: return metrics.cpuSystemPercent.map { MetricFormatting.decimal($0)+"% system" } ?? "—"
        case .frequency: return metrics.cpuFrequencyHz.map { String(format:"%.2f GHz",$0/1_000_000_000) } ?? "—"
        }
    }
}
