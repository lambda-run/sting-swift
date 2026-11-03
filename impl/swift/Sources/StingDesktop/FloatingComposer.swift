import AppKit
import MetalKit
import StingProtocol
import StingRuntime
import StingRender

private extension NSAttributedString.Key { static let resourceID = stingResourceID }

@MainActor
private final class ComposerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class ComposerTextView: NSTextView {
    var specialKey: ((NSEvent)->Bool)?
    var placeholder="Message or command…  @ to reference"
    var showsDropTarget=false
    var dropped:(([URL],[String])->Void)?
    var dragHover:((String?)->Void)?
    override func draggingEntered(_ sender:any NSDraggingInfo)->NSDragOperation {
        let payload=ContextDrop.payload(sender.draggingPasteboard)
        guard payload.count>0 else { return super.draggingEntered(sender) }
        dragHover?(ContextDrop.hint(payload)); return .copy
    }
    override func draggingUpdated(_ sender:any NSDraggingInfo)->NSDragOperation { draggingEntered(sender) }
    override func draggingExited(_ sender:(any NSDraggingInfo)?) { dragHover?(nil); super.draggingExited(sender) }
    override func concludeDragOperation(_ sender:(any NSDraggingInfo)?) { dragHover?(nil); super.concludeDragOperation(sender) }
    override func performDragOperation(_ sender:any NSDraggingInfo)->Bool {
        dragHover?(nil)
        let payload=ContextDrop.payload(sender.draggingPasteboard)
        guard payload.count>0 else { return super.performDragOperation(sender) }
        dropped?(payload.urls,payload.ids); return true
    }
    override func paste(_ sender:Any?) {
        let payload=ContextDrop.payload(.general)
        if payload.count>0 { dropped?(payload.urls,payload.ids) } else { super.paste(sender) }
    }
    override func draw(_ dirtyRect:NSRect) {
        if showsDropTarget { return }
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        // Native glyph layout and insertion point share the same font, padding and inset.
        let origin=NSPoint(x:textContainerInset.width+(textContainer?.lineFragmentPadding ?? 0),y:textContainerInset.height)
        NSAttributedString(string:placeholder,attributes:[.font:font ?? NSFont.systemFont(ofSize:17),.foregroundColor:NSColor.placeholderTextColor]).draw(at:origin)
    }
    override func keyDown(with event: NSEvent) {
        if specialKey?(event)==true { return }; super.keyDown(with:event)
    }
}

@MainActor
private final class ComposerSurface: MTKView {
    var clicked: ((CGPoint)->Void)?
    let accessibilityHits=HitAccessibility()
    var dropped:((ContextDrop.Payload)->Void)?
    var dragHover:((String?)->Void)?
    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) { clicked?(convert(event.locationInWindow,from:nil)) }
    override func draggingEntered(_ sender:any NSDraggingInfo)->NSDragOperation {
        let payload=ContextDrop.payload(sender.draggingPasteboard)
        guard payload.count>0 else { dragHover?(nil); return [] }
        dragHover?(ContextDrop.hint(payload)); return .copy
    }
    override func draggingUpdated(_ sender:any NSDraggingInfo)->NSDragOperation { draggingEntered(sender) }
    override func draggingExited(_ sender:(any NSDraggingInfo)?) { dragHover?(nil) }
    override func concludeDragOperation(_ sender:(any NSDraggingInfo)?) { dragHover?(nil) }
    override func performDragOperation(_ sender:any NSDraggingInfo)->Bool {
        dragHover?(nil)
        let payload=ContextDrop.payload(sender.draggingPasteboard)
        guard payload.count>0 else { return false }; dropped?(payload); return true
    }
}

@MainActor
final class FloatingComposer: NSObject, NSTextViewDelegate {
    private let store: WorkspaceStore
    var ownsKeyboard:Bool { surface.window?.firstResponder === editor }
    var onSubmitted:((String,InputRoute)->Void)?
    var onDockChanged:(()->Void)?
    private(set) var isDocked=false
    var preferredDockHeight:Double { min(260,142+attachmentHeight+Double(suggestions.count)*27) }
    private var sessionResourceID:String?
    private var shellContextID:String?
    private var isVisible:Bool { isDocked ? surface.superview != nil:panel.isVisible }
    private var hostWindow:NSWindow? { surface.window ?? panel }
    private let panel: ComposerPanel
    private let surface: ComposerSurface
    private let renderer: MetalBackend
    private let editor=ComposerTextView()
    private let scroll=NSScrollView()
    private let onEscape: ()->Void
    private var draftContext = ComposerDraftContext()
    private var parentID: String? { draftContext.parentID }
    private var observedSelectionID: String?
    private var orchestratorContext = false
    private var suggestions: [ResourceNode]=[]
    private var suggestionIndex=0
    private var mentionRange: NSRange?
    private var overrideRoute: InputRoute?
    private var runningID: String?
    private var implicitContext:Set<String>=[]
    private var ready=false
    private var attached:[String]=[]
    private var dropHint:String?
    private var attachmentStatus:String?
    private var popover:ChoicePopover?
    private var popoverKind:HitAction?
    private var modelCatalogTask:Task<Void,Never>?
    private var sending=false
    private var draftRevision:UInt64=0
    private let globalEscape=GlobalEscape()
    private var visibility=ComposerVisibility()
    private var hideTask:Task<Void,Never>?

    init(store: WorkspaceStore,onEscape:@escaping ()->Void) throws {
        guard let device=MTLCreateSystemDefaultDevice() else { throw MetalBackend.RenderError.unavailable }
        self.store=store; self.onEscape=onEscape
        renderer=try MetalBackend(device:device)
        surface=ComposerSurface(frame:NSRect(x:0,y:0,width:900,height:184),device:device)
        panel=ComposerPanel(contentRect:NSRect(x:0,y:0,width:900,height:184),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        super.init()
        panel.isOpaque=false; panel.backgroundColor = .clear; panel.hasShadow=true; panel.level = .floating
        panel.isMovableByWindowBackground=true; panel.hidesOnDeactivate=false
        surface.colorPixelFormat = .bgra8Unorm; surface.clearColor=MTLClearColorMake(1,1,1,1)
        surface.delegate=renderer; surface.preferredFramesPerSecond=30
        surface.isPaused=true; surface.enableSetNeedsDisplay=true
        surface.wantsLayer=true; surface.layer?.cornerRadius=24; surface.layer?.masksToBounds=true
        surface.clicked={ [weak self] point in self?.click(point) }
        panel.contentView=GlassHost(surface)
        scroll.drawsBackground=false; scroll.hasVerticalScroller=true; scroll.autohidesScrollers=true
        editor.isRichText=false; editor.drawsBackground=false; editor.textColor = .black
        editor.font = .systemFont(ofSize:17); editor.insertionPointColor = .black
        editor.isVerticallyResizable=true; editor.isHorizontallyResizable=false
        editor.textContainer?.widthTracksTextView=true; editor.textContainerInset=NSSize(width:2,height:4)
        editor.delegate=self
        editor.registerForDraggedTypes([.fileURL,.stingResource,.stingResources])
        editor.dropped={ [weak self] urls,ids in self?.attach(urls:urls,ids:ids) }
        editor.dragHover={ [weak self] hint in self?.updateDropHint(hint) }
        surface.registerForDraggedTypes([.fileURL,.stingResource,.stingResources])
        surface.dragHover={ [weak self] hint in self?.updateDropHint(hint) }
        surface.dropped={ [weak self] payload in self?.attach(urls:payload.urls,ids:payload.ids) }
        editor.specialKey={ [weak self] event in self?.key(event) ?? false }
        scroll.documentView=editor; surface.addSubview(scroll)
        scroll.frame=NSRect(x:24,y:29,width:852,height:100)
        editor.frame=NSRect(x:0,y:0,width:852,height:100)
        NotificationCenter.default.addObserver(self,selector:#selector(didActivate),name:NSApplication.didBecomeActiveNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(didDeactivate),name:NSApplication.didResignActiveNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(refreshAppearance),name:DesktopAppearance.changed,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(refreshAppearance),name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        globalEscape.pressed={ [weak self] in self?.escape() }
        ready=true
        refreshAppearance()
        store.observe(self) { [weak self] in self?.refresh() }
    }
    @objc private func didActivate() { hideTask?.cancel(); hideTask=nil }
    @objc private func didDeactivate() { scheduleBackgroundHide() }
    private func scheduleBackgroundHide() {
        hideTask?.cancel()
        guard !isDocked,panel.isVisible,!NSApp.isActive else { return }
        let delay=visibility.hideDelay(afterLeavingAt:ProcessInfo.processInfo.systemUptime)
        if delay<=0 { hide(); return }
        hideTask=Task { [weak self] in
            do { try await Task.sleep(for:.seconds(delay)) } catch { return }
            guard let self,!NSApp.isActive,self.panel.isVisible else { return }
            self.hide()
        }
    }
    private var referenceColor:NSColor {
        let ink=DesktopAppearance.shared.value.theme.resolve(.accent)
        return NSColor(calibratedRed:ink.r,green:ink.g,blue:ink.b,alpha:1)
    }
    private var editorColor:NSColor {
        let ink=DesktopAppearance.shared.value.theme.resolve(.text)
        return NSColor(calibratedRed:ink.r,green:ink.g,blue:ink.b,alpha:1)
    }
    @objc private func refreshAppearance() {
        panel.appearance=NSAppearance(named:!DesktopAppearance.shared.value.theme.isLight ? .darkAqua:.aqua)
        editor.textColor=editorColor; editor.insertionPointColor=editorColor
        if let storage=editor.textStorage {
            var ranges:[(NSRange,Bool)]=[]
            storage.enumerateAttribute(.resourceID,in:NSRange(location:0,length:storage.length)) { value,range,_ in ranges.append((range,value != nil)) }
            for (range,reference) in ranges {
                storage.addAttribute(.foregroundColor,value:reference ? referenceColor:editorColor,range:range)
                if reference { storage.addAttribute(.backgroundColor,value:referenceColor.withAlphaComponent(0.1),range:range) }
            }
        }
        editor.typingAttributes=[.font:NSFont.systemFont(ofSize:17),.foregroundColor:editorColor]
        draw()
    }
    func show(relativeTo window:NSWindow?,targetID:String?,preferredRoute:InputRoute?=nil) {
        hideTask?.cancel(); hideTask=nil
        if isDocked,sessionResourceID==targetID {
            overrideRoute=preferredRoute; focusEditor(); return
        }
        if isDocked { surface.removeFromSuperview(); isDocked=false; onDockChanged?() }
        sessionResourceID=nil
        shellContextID=nil
        if surface.window !== panel { panel.contentView=GlassHost(surface) }
        observedSelectionID=store.selectedID
        orchestratorContext=targetID==nil
        let target=store.snapshot.node(targetID)
        if let targetID { shellContextID=SessionSurface(submittedID:targetID,snapshot:store.snapshot)?.shellID }
        overrideRoute=preferredRoute
        let activeSession=(target?.execution?.sessionID ?? shellContextID).flatMap { store.snapshot.node($0)?.status == .running ? $0:nil }
        let destination=target?.execution?.isSession == true ? (activeSession ?? targetID):targetID
        retarget(to:destination)
        let sessionID=activeSession ?? (target?.execution?.isSession == true ? targetID:nil)
        runningID=sessionID.flatMap { id in store.snapshot.children(of:id).first(where:{$0.status == .running})?.id }
            ?? (target?.status == .running && target?.execution?.isSession != true ? targetID:nil)
        if !panel.isVisible {
            let screen=window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1200,height:800)
            let anchor=window?.frame ?? screen
            let width=min(900,min(screen.width-64,anchor.width-48))
            let x=min(screen.maxX-width-24,max(screen.minX+24,anchor.midX-width/2))
            let y=max(screen.minY+24,min(screen.maxY-208,anchor.minY+34))
            panel.setFrame(NSRect(x:x,y:y,width:width,height:184),display:true)
            resizeEditor()
        }
        panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(editor); globalEscape.enable(); refresh()
    }
    /// Move the same editor into the session pane; no draft copy or second input owner.
    func dock(in host:NSView,frame:NSRect,resourceID:String,shellID:String?) {
        hideTask?.cancel(); hideTask=nil; globalEscape.disable()
        popover?.close(); popover=nil; popoverKind=nil
        panel.orderOut(nil); surface.removeFromSuperview(); panel.contentView=nil
        isDocked=true; sessionResourceID=resourceID; shellContextID=shellID
        surface.autoresizingMask=[]; host.addSubview(surface)
        bindSession(resourceID); layoutDock(frame); focusEditor()
    }
    func bindSession(_ id:String) {
        sessionResourceID=id
        guard let storage=editor.textStorage else { return }
        let draft=draftContext.retarget(parentID:id,reference:nil,draft:storage,hasAttachments:!attached.isEmpty)
        storage.setAttributedString(draft)
        editor.setSelectedRange(NSRange(location:storage.length,length:0))
        editor.typingAttributes=[.font:NSFont.systemFont(ofSize:17),.foregroundColor:editorColor]
    }
    func layoutDock(_ frame:NSRect) {
        guard isDocked else { return }
        surface.frame=frame; surface.layer?.cornerRadius=10; resizeEditor(); draw()
    }
    private func focusEditor() { hostWindow?.makeKeyAndOrderFront(nil); hostWindow?.makeFirstResponder(editor) }
    func appendDictation(_ text:String) {
        let separator=editor.string.isEmpty || editor.string.hasSuffix(" ") ? "":" "
        editor.insertText(separator+text,replacementRange:NSRange(location:(editor.string as NSString).length,length:0))
        draw()
    }
    func hide() {
        hideTask?.cancel(); hideTask=nil; globalEscape.disable(); popoverKind=nil
        modelCatalogTask?.cancel(); popover?.close(); popover=nil; panel.orderOut(nil)
        suggestions=[]; store.highlightedID=nil
        if isDocked { surface.removeFromSuperview(); isDocked=false; onDockChanged?() }
    }
    func useOrchestrator() {
        orchestratorContext=true
        if promptText.isEmpty && attached.isEmpty { overrideRoute=nil }
        retarget(to:nil); draw()
    }
    func refresh() {
        if isVisible && sessionResourceID==nil {
            if observedSelectionID != store.selectedID {
                observedSelectionID=store.selectedID
                orchestratorContext=false
            }
            injectScopeReference()
        }
        draw()
    }
    private func resizeEditor() {
        scroll.frame=NSRect(x:24,y:(isDocked ? 12:29)+attachmentHeight,width:max(0,surface.bounds.width-48),height:isDocked ? 64:91)
        editor.frame.size.width=scroll.contentSize.width
    }
    private var attachmentChips:[(id:String,rect:Rect)] {
        var x=26.0,y=29.0,result:[(String,Rect)]=[]
        for id in attached {
            let title=store.snapshot.node(id)?.title ?? "Resource"
            let width=min(230,max(90,Double(title.count)*6+48))
            if x+width>surface.bounds.width-24 { x=26; y+=32 }
            result.append((id,Rect(x,y,width,26))); x+=width+6
        }
        return result
    }
    private var attachmentHeight:Double { attachmentChips.last.map { $0.rect.y+32-29 } ?? 0 }
    private var baseHeight:Double { (isDocked ? 142:184)+attachmentHeight }
    private func updateDropHint(_ hint:String?) {
        dropHint=hint
        // A single destination, including the text area. Keep its feedback unobscured.
        editor.showsDropTarget=hint != nil; editor.needsDisplay=true
        draw()
    }
    private func layoutPanel() {
        if isDocked { onDockChanged?(); resizeEditor(); draw(); return }
        let rows=suggestions.count
        let height=baseHeight+Double(rows)*27+(rows>0 ? 10:0)
        var frame=panel.frame; frame.origin.y-=height-frame.height; frame.size.height=height
        panel.setFrame(frame,display:true,animate:false); resizeEditor(); draw()
    }
    private var promptText:String {
        ComposerDraftContext.promptText(in:editor.attributedString())
    }
    private func retarget(to id:String?) {
        guard let storage=editor.textStorage else { return }
        let target=store.snapshot.node(id)
        let draft=draftContext.retarget(parentID:id,reference:target.map{.init(id:$0.id,title:$0.title)},
                                        draft:storage,hasAttachments:!attached.isEmpty,
                                        attributes:[.foregroundColor:referenceColor,.backgroundColor:referenceColor.withAlphaComponent(0.1),.font:NSFont.systemFont(ofSize:17)])
        storage.setAttributedString(draft); implicitContext=[]
        editor.setSelectedRange(NSRange(location:storage.length,length:0))
        editor.typingAttributes=[.font:NSFont.systemFont(ofSize:17),.foregroundColor:editorColor]
        draftRevision &+= 1
    }
    private func injectScopeReference(force:Bool=false) {
        let selectedID=orchestratorContext ? nil:store.selectedID
        let target=store.snapshot.node(selectedID)
        guard let storage=editor.textStorage,
              let replacement=draftContext.follow(parentID:selectedID,
                reference:target.map { .init(id:$0.id,title:$0.title) },draft:storage,
                hasAttachments:!attached.isEmpty,force:force,
                attributes:[.foregroundColor:referenceColor,.backgroundColor:referenceColor.withAlphaComponent(0.1),.font:NSFont.systemFont(ofSize:17)]) else { return }
        storage.setAttributedString(replacement)
        implicitContext=[]
        editor.setSelectedRange(NSRange(location:storage.length,length:0))
        editor.typingAttributes=[.font:NSFont.systemFont(ofSize:17),.foregroundColor:editorColor]
    }
    private var location:CommandLocation { CommandLocation.resolve(resourceID:shellContextID ?? parentID,index:store.index,localFallback:store.workingDirectory) }
    private var route: InputRoute { overrideRoute ?? InputRouter.route(promptText,directory:location.isRemote ? store.workingDirectory:location.directory) }
    private func draw() {
        guard ready else { return }
        editor.placeholder=route == .shell ? "Run a Bash command…":"Message or command…  @ to reference"
        let w=surface.bounds.width,h=surface.bounds.height
        var list=DisplayList(width:w,height:h)
        let dark=Ink.text, muted=Ink.muted
        list.fill(Rect(0,0,w,h),.panel)
        for (id,rect) in attachmentChips {
            let title=store.snapshot.node(id)?.title ?? "Resource"
            list.commands.append(.rounded(rect,7,.raised))
            list.text(title,rect.x+9,rect.y+7,rect.width-34,size:10,ink:dark)
            list.commands.append(.icon(Rect(rect.x+rect.width-20,rect.y+8,10,10),.close,muted))
            list.hits.append(HitRegion(Rect(rect.x+rect.width-28,rect.y,28,rect.height),.detach,id))
        }
        list.commands.append(.icon(Rect(w-34,11,12,12),.close,muted))
        list.hits.append(HitRegion(Rect(w-46,0,46,32),.close))
        let centerY=h-37.5
        list.commands.append(.icon(Rect(27,centerY-10,20,20),.add,dark))
        list.hits.append(HitRegion(Rect(16,centerY-22,44,44),.attach))
        list.commands.append(.icon(Rect(77,centerY-9,18,18),route == .shell ? .process:.conversation,muted))
        list.hits.append(HitRegion(Rect(67,centerY-22,38,44),.route))
        list.commands.append(.icon(Rect(117,centerY-8,16,16),store.approvalMode == .ask ? .hand:.shield,muted))
        let compact=w<620
        if !compact { list.text(store.approvalMode.title,139,centerY-8,130,size:11,ink:muted) }
        list.hits.append(HitRegion(Rect(109,centerY-21,compact ? 34:160,42),.approval))
        let options=store.inferenceOptions
        let modelLabel=store.connectedModel.isEmpty ? store.selectedProvider:store.connectedModel
        let suffix=[options.effort?.title,options.speed == .fast ? "Fast":nil].compactMap{$0}.joined(separator:" · ")
        let provider=store.selectedProvider==BuiltinProvider.unconfigured.rawValue ? "Connect model":modelLabel+(suffix.isEmpty ? "":" · "+suffix)
        let sendX=w-69,modelWidth=min(compact ? max(90,w-245):210,max(126,Double(provider.count)*7+30))
        let modelX=max(compact ? 151:276,sendX-24-modelWidth)
        list.text(provider,modelX,centerY-9,modelWidth-22,size:13,ink:dark)
        list.commands.append(.icon(Rect(modelX+modelWidth-17,centerY-5,10,10),.chevronDown,dark))
        list.hits.append(HitRegion(Rect(modelX-8,centerY-22,modelWidth+16,44),.model))
        list.commands.append(.ellipse(Rect(sendX,centerY-21.5,43,43),.text))
        let isRunning=runningID.flatMap { store.snapshot.node($0) }?.status == .running
        if sending {
            for offset in [-6.0,0,6] { list.commands.append(.ellipse(Rect(sendX+20+offset,centerY-1.5,3,3),.panel)) }
        } else {
            list.commands.append(.icon(Rect(sendX+10.5,centerY-11,22,22),isRunning ? .stop:.send,.panel))
        }
        if !sending { list.hits.append(HitRegion(Rect(sendX-8,centerY-28,59,56),.send)) }
        for (i,item) in suggestions.enumerated() {
            let rect=Rect(18,baseHeight-57+Double(i)*27,w-36,26)
            if i==suggestionIndex { list.fill(rect,.selected) }
            list.text("@"+item.title,rect.x+10,rect.y+5,rect.width-135,size:12,ink:dark)
            list.text(item.content.kind.rawValue,rect.x+rect.width-110,rect.y+6,100,size:10,ink:muted)
            list.hits.append(HitRegion(rect,.mention,String(i)))
        }
        if let status=sending ? "Starting…":attachmentStatus { list.text(status,28,h-70,w-56,size:10,ink:muted) }
        if let hint=dropHint {
            let target=Rect(12,26,w-24,h-88)
            list.commands.append(.rounded(target,14,.selected))
            list.commands.append(.roundedStroke(target,14,1.5,Ink(0.16,0.57,0.78)))
            list.commands.append(.icon(Rect(w/2-12,target.y+16,24,24),.add,dark))
            list.text(hint,32,target.y+49,w-64,size:14,ink:dark)
            list.text("Drop to add context · your draft stays here",32,target.y+73,w-64,size:11,ink:muted)
        }
        renderer.frame=list
        surface.accessibilityHits.update(view:surface,hits:list.hits) { [weak self] hit in
            self?.click(CGPoint(x:hit.rect.x+hit.rect.width/2,y:hit.rect.y+hit.rect.height/2))
        }
        surface.needsDisplay=true
    }
    func textDidChange(_ notification: Notification) {
        draftRevision &+= 1
        visibility.edited(at:ProcessInfo.processInfo.systemUptime)
        if !NSApp.isActive { scheduleBackgroundHide() }
        editor.needsDisplay=true
        updateSuggestions()
    }
    private func updateSuggestions() {
        let text=editor.string as NSString
        let caret=min(editor.selectedRange().location,text.length)
        let before=text.substring(to:caret)
        suggestions=[]; mentionRange=nil
        if let at=before.lastIndex(of:"@") {
            let offset=before[..<at].utf16.count
            let isAlreadyMention=offset<editor.textStorage!.length && editor.textStorage!.attribute(.resourceID,at:offset,effectiveRange:nil) != nil
            let query=String(before[before.index(after:at)...])
            if !isAlreadyMention && !query.contains("\n") && query.count<60 {
                suggestions=Array(store.snapshot.nodes.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }.prefix(6))
                mentionRange=NSRange(location:offset,length:caret-offset)
            }
        }
        suggestionIndex=min(suggestionIndex,max(0,suggestions.count-1))
        store.highlightedID=suggestions.isEmpty ? nil:suggestions[suggestionIndex].id
        layoutPanel()
    }
    private func acceptMention(_ index:Int) {
        draftRevision &+= 1
        guard suggestions.indices.contains(index),let range=mentionRange else { return }
        let node=suggestions[index]
        let label="@"+node.title
        let token=NSMutableAttributedString(string:label,attributes:[.resourceID:node.id,.foregroundColor:referenceColor,.backgroundColor:referenceColor.withAlphaComponent(0.1),.font:NSFont.systemFont(ofSize:17)])
        token.append(NSAttributedString(string:" ",attributes:[.foregroundColor:editorColor,.font:NSFont.systemFont(ofSize:17)]))
        editor.textStorage?.replaceCharacters(in:range,with:token)
        editor.setSelectedRange(NSRange(location:range.location+token.length,length:0))
        editor.typingAttributes=[.foregroundColor:editorColor,.font:NSFont.systemFont(ofSize:17)]
        updateSuggestions()
    }
    private func escape() {
        if let popover { popover.close(); self.popover=nil; return }
        if NSApp.isActive,let key=NSApp.keyWindow,key !== hostWindow,key.identifier != .stingWorkspace { key.performClose(nil); return }
        if !suggestions.isEmpty { suggestions=[]; mentionRange=nil; store.highlightedID=nil; layoutPanel(); return }
        let active=NSApp.isActive
        hide()
        if active { onEscape() }
    }
    private func key(_ event:NSEvent)->Bool {
        if event.keyCode==53 { escape(); return true }
        if !suggestions.isEmpty {
            if event.keyCode==125 { suggestionIndex=(suggestionIndex+1)%suggestions.count; store.highlightedID=suggestions[suggestionIndex].id; draw(); return true }
            if event.keyCode==126 { suggestionIndex=(suggestionIndex+suggestions.count-1)%suggestions.count; store.highlightedID=suggestions[suggestionIndex].id; draw(); return true }
            if event.keyCode==36 || event.keyCode==48 { acceptMention(suggestionIndex); return true }
        }
        if event.keyCode==36 && !event.modifierFlags.contains(.shift) { submit(); return true }
        return false
    }
    private func click(_ point:CGPoint) {
        guard let hit=renderer.frame.hit(x:point.x,y:point.y) else { focusEditor(); return }
        switch hit.action {
        case .close: hide()
        case .send:
            if let id=runningID,store.snapshot.node(id)?.status == .running { store.send(.cancel(id:id)) }
            else { submit() }
        case .mention: if let i=Int(hit.value) { acceptMention(i) }
        case .attach:
            let picker=NSOpenPanel(); picker.allowsMultipleSelection=true; picker.canChooseDirectories=true; picker.prompt="Add context"
            if picker.runModal() == .OK { attach(urls:picker.urls,ids:[]) }
        case .detach: draftRevision &+= 1; attached.removeAll { $0==hit.value }; layoutPanel()
        case .route,.model,.approval: showPopover(hit.action,anchor:hit.rect)
        default: break
        }
    }
    private func showPopover(_ kind:HitAction,anchor:Rect,preservingRow:Int?=nil) {
        popover?.close(); popover=nil; popoverKind=kind
        if kind == .model,modelCatalogTask==nil {
            modelCatalogTask=Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.store.loadModelCatalog()
                    if self.popoverKind == .model,self.isVisible { self.showPopover(.model,anchor:anchor,preservingRow:self.popover?.firstVisibleRow) }
                } catch { self.attachmentStatus="Couldn’t load models: "+error.localizedDescription; self.draw() }
                self.modelCatalogTask=nil
            }
        }
        let choices:[PopoverChoice],title:String
        switch kind {
        case .approval:
            title="How should actions be approved?"
            choices=ApprovalMode.allCases.map { PopoverChoice(title:$0.title,detail:$0.detail,selected:$0==store.approvalMode) }
        case .route:
            title="Input mode"
            choices=[PopoverChoice(title:"Automatic",detail:"Recognize shell commands and messages",selected:overrideRoute==nil),PopoverChoice(title:"Shell command",detail:"Run in the current working directory",selected:overrideRoute == .shell),PopoverChoice(title:"Message to model",detail:"Send to the connected model",selected:overrideRoute == .model)]
        default:
            title="Model"
            choices=store.availableModels.map { PopoverChoice(title:$0.id,detail:"",selected:$0.id==store.connectedModel) }+store.connectedProviders.filter { $0 != store.selectedProvider }.map { PopoverChoice(title:$0,detail:$0==store.selectedProvider ? store.connectedModel:"Saved connection",selected:$0==store.selectedProvider) }+[PopoverChoice(title:"Connect ChatGPT or Claude…",detail:"Add or change a connection")]
        }
        do {
            let model=store.currentModel
            let controls=kind == .model ? ModelControls(efforts:model.efforts,speeds:model.speeds,options:store.inferenceOptions):nil
            popover=try ChoicePopover(title:title,choices:choices,initialRow:preservingRow,controls:controls,controlsChanged:{ [weak self] options in self?.store.setInferenceOptions(options) },choose:{ [weak self] index in
                guard let self else { return }
                if kind == .approval { self.store.approvalMode=ApprovalMode.allCases[index] }
                else if kind == .route { self.overrideRoute=index==0 ? nil:(index==1 ? .shell:.model) }
                else if index<self.store.availableModels.count { self.store.selectInferenceModel(self.store.availableModels[index].id) }
                else {
                    let others=self.store.connectedProviders.filter { $0 != self.store.selectedProvider }
                    let providerIndex=index-self.store.availableModels.count
                    if providerIndex<others.count { self.store.selectProvider(others[providerIndex]) }
                    else { self.hide(); self.store.perform(.proxies) }
                }
                self.draw()
            },dismissed:{ [weak self] in
                guard let self else { return }
                self.popover=nil; self.popoverKind=nil
                if self.isVisible { self.focusEditor() }
            })
            popover?.show(above:NSRect(x:anchor.x,y:anchor.y,width:anchor.width,height:anchor.height),in:surface)
        } catch { store.error=error.localizedDescription }
    }
    private func attach(urls:[URL],ids:[String]) {
        draftRevision &+= 1
        updateDropHint(nil)
        let before=attached.count
        for id in ids where store.snapshot.node(id) != nil && !attached.contains(id) { attached.append(id) }
        visibility.edited(at:ProcessInfo.processInfo.systemUptime)
        guard !urls.isEmpty else {
            attachmentStatus=attached.count>before ? "Attached \(attached.count-before) item\(attached.count-before==1 ? "":"s")":"Already attached"
            layoutPanel(); focusEditor(); return
        }
        attachmentStatus="Adding \(urls.count) item\(urls.count==1 ? "":"s")…"; layoutPanel()
        Task {
            do {
                let added=try await store.attachFiles(urls,parent:parentID)
                for id in added where !attached.contains(id) { attached.append(id) }
                attachmentStatus="Attached \(attached.count-before) item\(attached.count-before==1 ? "":"s")"
                layoutPanel(); focusEditor()
            } catch { attachmentStatus="Couldn’t attach: "+error.localizedDescription; layoutPanel() }
        }
    }

    private func submit() {
        let text=promptText
        guard !text.isEmpty else { return }
        if overrideRoute==nil,let intent=ViewIntent.parse(text) {
            store.onViewIntent?(intent); editor.string=""; injectScopeReference(force:true); updateSuggestions(); return
        }
        guard !sending else { return }
        var references=implicitContext.union(attached)
        editor.textStorage?.enumerateAttribute(.resourceID,in:NSRange(location:0,length:editor.textStorage?.length ?? 0)) { value,_,_ in if let id=value as? String { references.insert(id) } }
        let selectedRoute=route, parent=parentID, provider=store.selectedProvider
        if selectedRoute == .model,let parent { references.insert(parent) }
        if selectedRoute == .model,let shellContextID { references.insert(shellContextID) }
        let inferenceOptions=store.inferenceOptions
        if selectedRoute == .model && provider==BuiltinProvider.unconfigured.rawValue { store.perform(.proxies); return }
        let location=self.location,directory=location.directory
        let submittedRevision=draftRevision
        sending=true; draw()
        Task {
            defer { sending=false; draw() }
            // Send is the user’s authorization; policy applies to subsequent model actions.
            do {
                let destination: String
                if let parent { destination=parent }
                else { destination=try await store.orchestratorID() }
                let command:WorkspaceCommand = selectedRoute == .shell
                    ? .shell(parentID:destination,command:text.hasPrefix("!") ? String(text.dropFirst()):text,directory:directory,executionTargetID:location.targetID)
                    : .send(parentID:destination,text:text,providerID:provider==BuiltinProvider.unconfigured.rawValue ? nil:provider,contextIDs:Array(references),options:inferenceOptions)
                let id=try await store.execute(command)
                if let id {
                    runningID=id; store.selectedID=id
                    // Revealing a global command's output must not retarget the next draft to @ls.
                    if parent==nil { orchestratorContext=true; observedSelectionID=store.selectedID }
                }
                // Acknowledgement must not erase text or attachments added while waiting.
                if draftRevision==submittedRevision {
                    editor.string=""; attached=[]
                    if sessionResourceID==nil { injectScopeReference(force:true) }
                    updateSuggestions()
                }
                if let id { onSubmitted?(id,selectedRoute) }
            } catch { store.error=error.localizedDescription }
        }
    }
}
