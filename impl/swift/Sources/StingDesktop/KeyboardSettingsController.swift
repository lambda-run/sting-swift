import AppKit
import StingProtocol
import StingRender

@MainActor
final class KeyboardSettingsController:SurfaceWindowController,NSTextFieldDelegate {
    private let store:WorkspaceStore
    private let searchField=NSTextField()
    private let bindingField=NSTextField()
    private var draft:KeymapDocument
    private var selectedID:CommandID?
    private var offset=0.0
    private var status="Select a shortcut to remap it. Counts and sequences work in normal mode."
    private var jsonWindow:JSONSettingsWindow?
    private var rows:[CommandDefinition] {
        store.commandRegistry.definitions.filter { $0.aliasFor==nil && (searchField.stringValue.isEmpty || ($0.title+" "+$0.id.rawValue).localizedCaseInsensitiveContains(searchField.stringValue)) }
    }
    init(store:WorkspaceStore) throws {
        self.store=store; draft=store.commandRegistry.keymap
        try super.init(title:"Settings · Keyboard",width:700,height:580)
        textInput(searchField,placeholder:"Find a command…")
        textInput(bindingField,placeholder:"No shortcut")
        searchField.delegate=self; bindingField.delegate=self
    }
    required init?(coder:NSCoder) { fatalError() }
    override func render(_ list:inout DisplayList,width:Double,height:Double) {
        list.fill(Rect(24,63,width-48,35),.raised)
        searchField.frame=NSRect(x:35,y:71,width:width-75,height:23)
        list.text("COMMAND",24,114,400,size:9,ink:.muted)
        list.text("MODE",width-233,114,80,size:9,ink:.muted)
        list.text("SHORTCUT",width-132,114,110,size:9,ink:.muted)
        let area=Rect(16,137,width-32,height-235)
        list.commands.append(.clip(area))
        bindingField.isHidden=true
        for (i,row) in rows.enumerated() {
            let y=area.y+Double(i)*31-offset
            guard y+31>=area.y,y<area.y+area.height else { continue }
            let rect=Rect(area.x,y,area.width,30)
            if row.id==selectedID { list.fill(rect,.selected) }
            else if i%2==1 { list.fill(rect,.panel) }
            list.text(row.title,25,y+8,width-278,size:12)
            list.text(row.scope.rawValue.capitalized,width-233,y+9,80,size:10,ink:.muted)
            if row.id==selectedID,y>=area.y,y+30<=area.y+area.height {
                bindingField.frame=NSRect(x:width-136,y:y+5,width:112,height:22)
                bindingField.isHidden=false
            } else { list.text(draft.bindings[row.id.rawValue] ?? store.commandRegistry.binding(for:row.id) ?? "",width-132,y+8,110,size:11,ink:.accent,mono:true) }
            list.hits.append(HitRegion(rect,.select,row.id.rawValue))
        }
        list.commands.append(.unclip)
        list.text(status,24,height-84,width-48,size:10,ink:.muted)
        button(&list,Rect(24,height-53,128,33),"Advanced JSON",.json)
        button(&list,Rect(165,height-53,126,33),"Reset selected",.reset)
        button(&list,Rect(width-270,height-53,126,33),"Connections…",.connections)
        button(&list,Rect(width-132,height-53,108,33),"Apply",.apply,primary:true)
    }
    override func handle(_ hit:HitRegion) {
        switch hit.action {
        case .select:
            selectedID=CommandID(rawValue:hit.value)
            bindingField.stringValue=draft.bindings[hit.value] ?? store.commandRegistry.binding(for:CommandID(rawValue:hit.value)) ?? ""
            window?.makeFirstResponder(bindingField); bindingField.selectText(nil)
        case .reset:
            if let selectedID {
                draft.bindings.removeValue(forKey:selectedID.rawValue)
                bindingField.stringValue=(try? store.commandRegistry.applying(draft).binding(for:selectedID)) ?? ""
                status="Default restored. Apply to save."
            }
        case .connections: store.perform(.proxies)
        case .apply: apply()
        case .json:
            do {
                let encoder=JSONEncoder(); encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
                jsonWindow=try JSONSettingsWindow(text:String(decoding:encoder.encode(draft),as:UTF8.self)) { [weak self] text in
                    self?.draft=try JSONDecoder().decode(KeymapDocument.self,from:Data(text.utf8)); self?.invalidate()
                }
                jsonWindow?.showWindow(nil)
            } catch { status=error.localizedDescription }
        default: break
        }
        invalidate()
    }
    override func scroll(_ delta:Double) { offset=min(max(0,Double(rows.count)*31-(surface.bounds.height-235)),max(0,offset+delta)) }
    func controlTextDidChange(_ notification:Notification) {
        if notification.object as AnyObject? === searchField { offset=0; selectedID=nil }
        else if let selectedID { draft.bindings[selectedID.rawValue]=bindingField.stringValue; status="Changes pending. Apply to validate and save." }
        invalidate()
    }
    private func apply() {
        do {
            let encoder=JSONEncoder(); encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
            try store.saveKeymap(String(decoding:encoder.encode(draft),as:UTF8.self))
            status="Saved. Menus and keyboard bindings are updated."
        } catch { status=error.localizedDescription }
    }
}

@MainActor
private final class JSONSettingsWindow:SurfaceWindowController {
    private let editor=NSTextView()
    private let scrollView=NSScrollView()
    private let onUse:(String)throws->Void
    private var error=""
    init(text:String,onUse:@escaping (String)throws->Void) throws {
        self.onUse=onUse
        try super.init(title:"Advanced keymap",width:620,height:480)
        editor.isRichText=false; editor.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        editor.string=text; editor.drawsBackground=false; editor.textColor = .labelColor
        editor.isVerticallyResizable=true; editor.textContainer?.widthTracksTextView=true
        scrollView.drawsBackground=false; scrollView.hasVerticalScroller=true; scrollView.documentView=editor
        surface.addSubview(scrollView)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func render(_ list:inout DisplayList,width:Double,height:Double) {
        scrollView.frame=NSRect(x:20,y:60,width:width-40,height:height-132)
        editor.frame.size.width=scrollView.contentSize.width
        list.text(error,22,height-58,width-200,size:10,ink:.muted)
        button(&list,Rect(width-162,height-56,140,35),"Use changes",.use,primary:true)
    }
    override func handle(_ hit:HitRegion) {
        guard hit.action == .use else { return }
        do { try onUse(editor.string); close() }
        catch { self.error=error.localizedDescription; invalidate() }
    }
}
