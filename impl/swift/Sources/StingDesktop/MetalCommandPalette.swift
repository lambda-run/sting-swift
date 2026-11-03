import AppKit
import StingRender

@MainActor
final class MetalCommandPalette:SurfaceWindowController,NSTextFieldDelegate {
    private let store:WorkspaceStore
    private let field=NSTextField()
    private var selected=0
    private var actions:[AppAction] { DesktopCommands.all.filter { $0.aliasFor==nil && $0.id != "palette" && (field.stringValue.isEmpty || $0.title.localizedCaseInsensitiveContains(field.stringValue)) } }
    init(store:WorkspaceStore) throws {
        self.store=store
        try super.init(title:"Commands",width:570,height:520)
        textInput(field,placeholder:"Find a command…"); field.delegate=self
    }
    required init?(coder:NSCoder) { fatalError() }
    override func showWindow(_ sender:Any?) { super.showWindow(sender); window?.makeFirstResponder(field) }
    func controlTextDidChange(_ obj:Notification) { selected=0; invalidate() }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector)->Bool {
        if command == #selector(NSResponder.moveDown(_:)) { selected=min(max(0,actions.count-1),selected+1); invalidate(); return true }
        if command == #selector(NSResponder.moveUp(_:)) { selected=max(0,selected-1); invalidate(); return true }
        if command == #selector(NSResponder.insertNewline(_:)) { runSelected(); return true }
        if command == #selector(NSResponder.cancelOperation(_:)) { close(); store.showPalette=false; return true }
        return false
    }
    override func render(_ list:inout DisplayList,width:Double,height:Double) {
        list.fill(Rect(18,57,width-36,34),.raised); field.frame=NSRect(x:29,y:65,width:width-58,height:22)
        let offset=max(0,selected-11)
        for (relativeIndex,action) in actions.dropFirst(offset).prefix(12).enumerated() {
            let i=offset+relativeIndex,y=105+Double(relativeIndex)*31
            if i==selected { list.fill(Rect(13,y-3,width-26,29),.selected) }
            list.text(action.title,25,y+3,width-210,size:12)
            if let state=store.commandState(action.id) { list.text(state,width-172,y+4,64,size:10,ink:.accent) }
            list.text(action.shortcut,width-100,y+3,85,size:11,ink:.muted,mono:true)
            list.hits.append(HitRegion(Rect(13,y-3,width-26,29),"run",String(i)))
        }
        list.text("↑ ↓ choose · return run · esc close",23,height-23,width-46,size:10,ink:.muted)
    }
    override func handle(_ hit:HitRegion) { if hit.action=="run",let i=Int(hit.value) { selected=i; runSelected() } }
    private func runSelected() {
        guard actions.indices.contains(selected) else { return }
        let action=actions[selected].id; close(); store.showPalette=false; store.perform(action)
    }
}
