import AppKit
import StingProtocol
import StingRender

@MainActor
final class NotificationController:SurfaceWindowController {
    private let store:WorkspaceStore
    private var offset=0.0
    private var selection=RowSelection()
    private var keys=NormalKeyState()
    private weak var previousWindow:NSWindow?
    init(store:WorkspaceStore) throws {
        self.store=store
        try super.init(title:"Notifications",width:440,height:460)
        store.observe(self) { [weak self] in self?.reconcile(); self?.invalidate() }
        surface.keyAction={ [weak self] event in self?.key(event) ?? false }
        surface.keyEquivalentAction={ [weak self] event in
            guard !event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return false }
            return self?.key(event) ?? false
        }
        surface.selectAllAction={ [weak self] in
            guard let self else { return }; self.selection.selectAll(self.ids); self.invalidate()
        }
        surface.mouseAction={ [weak self] event,hit in
            guard let self,let hit,hit.action == .select else { return false }
            let gesture:RowSelection.Gesture=event.modifierFlags.contains(.shift) ? .extend:(event.modifierFlags.contains(.command) ? .toggle:.replace)
            self.selection.select(hit.value,gesture:gesture,visible:self.ids)
            self.invalidate()
            if event.clickCount==2 { self.openSelection() }
            return true
        }
    }
    required init?(coder:NSCoder) { fatalError() }
    override func showWindow(_ sender:Any?) {
        if NSApp.keyWindow !== window { previousWindow=NSApp.keyWindow }
        keys.reset(); reconcile(); super.showWindow(sender); window?.makeFirstResponder(surface)
    }
    override func close() { super.close(); previousWindow?.makeKeyAndOrderFront(nil) }
    private func reconcile() {
        let ids=store.inbox.notices.map(\.id)
        selection.retain(Set(ids))
        if selection.focus==nil,let first=store.inbox.notices.first(where:{!$0.read}) ?? store.inbox.notices.first { selection.replace(first.id) }
        offset=min(offset,max(0,Double(ids.count)*88-(surface.bounds.height-132)))
    }
    private var ids:[String] { store.inbox.notices.map(\.id) }
    private func move(_ delta:Int,extend:Bool=false) {
        let ids=store.inbox.notices.map(\.id)
        guard !ids.isEmpty else { return }
        let row=max(0,min(ids.count-1,(ids.firstIndex(of:selection.focus ?? "") ?? 0)+delta))
        selection.select(ids[row],gesture:(extend || selection.visualRows) ? .extend:.replace,visible:ids); let y=Double(row)*88,visible=surface.bounds.height-132
        if y<offset { offset=y }
        else if y+82>offset+visible { offset=max(0,y+82-visible) }
        invalidate()
    }
    private func openSelection() {
        guard let id=selection.focus,let notice=store.inbox.notices.first(where:{$0.id==id}) else { return }
        close(); store.openNotice(notice)
    }
    private func act(_ action:NotificationAction) {
        switch action {
        case .open:openSelection()
        case .read:store.markNoticesRead(selection.ids)
        case .readAll:store.markNoticesRead()
        case .dismiss:
            let row=ids.firstIndex(of:selection.focus ?? "") ?? 0
            store.dismissNotices(selection.ids)
            if !ids.isEmpty { selection.replace(ids[min(row,ids.count-1)]) }; reconcile()
        case .approve:store.respondToNotices(selection.ids,approved:true)
        case .decline:store.respondToNotices(selection.ids,approved:false)
        }
        invalidate()
    }
    private func key(_ event:NSEvent)->Bool {
        if event.keyCode==53 {
            if selection.visualRows { selection.toggleVisualRows(); invalidate() }
            else { close() }; return true
        }
        let text=event.charactersIgnoringModifiers?.lowercased() ?? ""
        if event.modifierFlags.contains(.command),text=="a" { selection.selectAll(ids); invalidate(); return true }
        let special:[UInt16:String]=[36:"return",49:"space",51:"backspace",123:"left",124:"right",125:"down",126:"up"]
        let modifiers:[(NSEvent.ModifierFlags,String)]=[(.command,"cmd"),(.control,"ctrl"),(.option,"alt"),(.shift,"shift")]
        let chord=(modifiers.filter{event.modifierFlags.contains($0.0)}.map(\.1)+[special[event.keyCode] ?? text]).joined(separator:"+")
        if let id=store.commandRegistry.resolve(chord,scope:.notifications),let action=NotificationAction(rawValue:id.rawValue) {
            keys.reset(); act(action); return true
        }
        guard event.modifierFlags.intersection([.command,.control,.option]).isEmpty else { return false }
        if NamedKey(rawValue:chord) == .space || NamedKey(rawValue:chord) == .right { openSelection(); return true }
        if NamedKey(rawValue:chord) == .backspace { act(.dismiss); return true }
        if let command=keys.consume(chord,registry:store.commandRegistry) {
            switch command.id {
            case .next,.nextArrow:move(command.count)
            case .previous,.previousArrow:move(-command.count)
            case .extendNext,.extendDown:move(command.count,extend:true)
            case .extendPrevious,.extendUp:move(-command.count,extend:true)
            case .firstRow:move(-ids.count)
            case .lastRow:move(ids.count)
            case .visualRows:selection.toggleVisualRows(); invalidate()
            default:break
            }
        }
        return true
    }
    override func render(_ list:inout DisplayList,width:Double,height:Double) {
        list.text("\(store.unreadCount) unread"+(selection.ids.count>1 ? " · \(selection.ids.count) selected":""),20,60,width-180,size:11,ink:.muted)
        button(&list,Rect(width-154,51,134,30),"Mark all read",.readAll,enabled:store.unreadCount>0)
        let viewport=Rect(12,92,width-24,height-132)
        let hints:[NotificationAction]=[.read,.dismiss,.approve,.decline]
        let footer=hints.map { "\(store.commandRegistry.binding(for:CommandID(rawValue:$0.rawValue)) ?? "—") \($0 == .approve ? "Yes":$0 == .decline ? "No":$0 == .read ? "Read":"Dismiss")" }.joined(separator:" · ")
        list.text("V Select · "+footer,20,height-26,width-40,size:9,ink:.muted)
        list.commands.append(.clip(viewport)); defer { list.commands.append(.unclip) }
        if store.inbox.notices.isEmpty { list.text("You’re all caught up",24,124,width-48,size:13,ink:.muted); return }
        for (i,notice) in store.inbox.notices.enumerated() {
            let row=Rect(12,92+Double(i)*88-offset,width-24,82)
            guard row.y+row.height>viewport.y,row.y<viewport.y+viewport.height else { continue }
            if selection.ids.contains(notice.id) { list.commands.append(.rounded(row,8,.selected)) }
            else if !notice.read { var ink=Ink.selected; ink.a=0.4; list.commands.append(.rounded(row,8,ink)) }
            if !notice.read { list.commands.append(.ellipse(Rect(row.x+10,row.y+17,5,5),.accent)) }
            list.text(notice.title,row.x+24,row.y+12,row.width-62,size:12)
            list.text(notice.detail.replacingOccurrences(of:"\n",with:" "),row.x+24,row.y+35,row.width-42,size:10,ink:.muted)
            let status=notice.kind == .approval ? (store.isActionable(notice) ? " · Awaiting decision":" · Resolved") : ""
            list.text(notice.createdAt.formatted(date:.abbreviated,time:.shortened)+status,row.x+24,row.y+57,row.width-42,size:9,ink:.muted)
            if selection.focus==notice.id { list.commands.append(.roundedStroke(row.inset(1),8,1,.accent)) }
            list.hits.append(HitRegion(row.clipped(to:viewport),.select,notice.id))
            list.commands.append(.icon(Rect(row.x+row.width-25,row.y+13,11,11),.close,.muted))
            list.hits.append(HitRegion(Rect(row.x+row.width-35,row.y+3,32,32).clipped(to:viewport),.dismiss,notice.id))
        }
    }
    override func scroll(_ delta:Double) {
        offset=min(max(0,Double(store.inbox.notices.count)*88-(surface.bounds.height-132)),max(0,offset+delta)); invalidate()
    }
    override func handle(_ hit:HitRegion) {
        switch hit.action {
        case .readAll:store.markNoticesRead()
        case .dismiss:store.dismissNotice(hit.value)
        case .select:selection.replace(hit.value); invalidate()
        default:break
        }
    }
}
