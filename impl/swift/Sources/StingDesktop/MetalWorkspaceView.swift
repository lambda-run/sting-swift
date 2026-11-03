import AppKit
import MetalKit
import StingRender
import StingProtocol

@MainActor
final class MetalWorkspaceView: MTKView, NSDraggingSource {
    let store: WorkspaceStore
    private let renderer: MetalBackend
    private let layoutEngine=WorkspaceLayout()
    private var canvas=CanvasState()
    private var motion=PaneMotion()
    private let accessibilityHits=HitAccessibility()
    private var dividerDrag:PaneDivider?
    private var targetFrames: [String:Rect]=[:]
    private var floating: FloatingComposer?
    private var sessionSurface:SessionSurface?
    private var sessionPaneID:String?
    private var pendingSession:String?
    private var followSessionOutput=true
    private var notebookRevision:Int?
    private var notebookRoot:String?
    private var documentEditor:DocumentEditor?
    private var hexEditor:HexEditor?
    private var hexPrompt:NoticeWindow?
    private var loadingBinary=Set<String>()
    private var normalKeys=NormalKeyState()
    private var rowJump=RowJumpInput()
    private var search=""
    private var lastEscape=0.0
    private var debugEvents:[String]=[]
    private let textSelection=RenderedTextSelection()
    private var pendingSelection:String?
    private var resourceDrag:(id:String,point:CGPoint)?
    private var selectingText=false
    private var hoverTracking:NSTrackingArea?
    private var dropTarget:HitRegion?
    private var dropLabel:String?
    private var expandDropTask:Task<Void,Never>?
    private var projectionKey:TreeProjectionKey?
    private var cachedProjection=TreeProjection(rows:[])
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(store: WorkspaceStore) throws {
        guard let device=MTLCreateSystemDefaultDevice() else { throw MetalBackend.RenderError.unavailable }
        self.store=store; renderer=try MetalBackend(device:device)
        canvas.avatarNormalPath=Bundle.main.url(forResource:"StingAvatar",withExtension:"png")?.path
        canvas.avatarAttentionPath=Bundle.main.url(forResource:"StingAvatarAttention",withExtension:"png")?.path
        canvas.inscriptionPath=Bundle.main.url(forResource:"StingInscription",withExtension:"png")?.path
        super.init(frame:.zero,device:device)
        registerForDraggedTypes([.stingResource,.fileURL])
        colorPixelFormat = .bgra8Unorm
        clearColor=MTLClearColorMake(0.085,0.09,0.105,1)
        delegate=renderer; preferredFramesPerSecond=60; isPaused=true; enableSetNeedsDisplay=true
        renderer.beforeDraw = { [weak self] in self?.makeFrame() }
        store.observe(self) { [weak self] in self?.needsDisplay=true; self?.floating?.refresh() }
        store.onDebugReport = { [weak self] in self?.debugReport() ?? "Workspace is not open." }
        store.onPaneAction = { [weak self] action in self?.paneAction(action) }
        store.onDictationText={ [weak self] text in
            guard let self else { return }; self.showComposer(); self.floating?.appendDictation(text)
        }
        store.onShowComposer = { [weak self] in
            guard let self else { return }; self.showComposer(useSelection:NSApp.keyWindow===self.window)
        }
        store.onInsert = { [weak self] in self?.insertOrChat() }
        store.onSaveDocument = { [weak self] in
            if let editor=self?.documentEditor { editor.save() } else { self?.saveHex() }
        }
        store.onViewKind={ [weak self] kind in
            guard let self,let id=self.store.selectedID else { return }
            let pane=self.ensureResourcePane(); self.canvas.panes=self.canvas.panes.displaying(pane,as:kind)
            if kind == .hex { self.loadHex(id,editing:false,pane:pane) }
            self.needsDisplay=true
        }
        store.onPresentResource={ [weak self] id,kind in
            guard let self,self.store.snapshot.node(id) != nil else { return false }
            self.store.selectedID=id
            let pane=self.ensureResourcePane(excludingSession:true); self.canvas.activePane=pane
            self.canvas.panes=self.canvas.panes.displaying(pane,as:kind)
            if kind == .hex { self.loadHex(id,editing:false,pane:pane) }
            self.needsDisplay=true
            return true
        }
        store.onViewIntent = { [weak self] intent in self?.store.setSlots(intent.columns) }
    }
    required init(coder: NSCoder) { fatalError("Use init(store:)") }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window?.makeFirstResponder(self); synchronize() }
    private func synchronize() {
        if let pending=pendingSession,let session=SessionSurface(submittedID:pending,snapshot:store.snapshot,continuing:sessionSurface) {
            pendingSession=nil
            followSessionOutput=true
            let pane=sessionPaneID ?? ensureResourcePane()
            sessionSurface=session; sessionPaneID=pane
            canvas.panes=canvas.panes.binding(pane,to:session.resourceID).displaying(pane,as:.automatic)
            canvas.activePane=pane
            floating?.dock(in:self,frame:NSRect(x:0,y:0,width:600,height:142),resourceID:session.inputID,shellID:session.shellID)
        }
        canvas.inputHeights=[:]
        if let pane=sessionPaneID,floating?.isDocked==true { canvas.inputHeights[pane]=floating?.preferredDockHeight ?? 142 }
        if let root=sessionSurface?.resourceID,let node=store.snapshot.node(root) {
            if notebookRoot != root || notebookRevision != store.snapshot.revision {
                canvas.notebooks=[root:Notebook(root:node,snapshot:store.snapshot,includeRoot:node.content.kind == .message,index:store.index,previous:canvas.notebooks[root])]
                notebookRoot=root; notebookRevision=store.snapshot.revision
            }
        } else { canvas.notebooks=[:]; notebookRoot=nil; notebookRevision=nil }
        canvas.glass=DesktopAppearance.shared.value.usesGlass(reduceTransparency:NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        canvas.selectedID=store.selectedID; canvas.selectedIDs=store.selectedIDs; canvas.visualRows=store.treeSelection.visualRows; canvas.query=search
        canvas.sidebar=store.showSidebar; canvas.treeGuides=store.showTreeGuides
        canvas.showHiddenFiles=store.showHiddenFiles
        canvas.highlightedID=store.highlightedID
        canvas.slots=store.metricSlots
        canvas.unreadCount=store.unreadCount
        canvas.attentionInk=DesktopAppearance.shared.value.theme.attentionInk
        canvas.avatarState=store.requestsAttention ? .attention:.normal
        canvas.shortcuts=Dictionary(uniqueKeysWithValues:store.commandRegistry.definitions.compactMap { definition in
            store.commandRegistry.binding(for:definition.id).map { (definition.id,$0) }
        })
        canvas.setInspectorVisible(store.showInspector)
        canvas.normalMode = !(floating?.ownsKeyboard ?? false) && !(window?.firstResponder is NSTextView) && hexEditor==nil
        if !canvas.panes.leaves.contains(where:{$0.id==canvas.activePane}) { canvas.activePane=canvas.panes.leaves.first?.id ?? "" }
        if let detail=canvas.panes.leaves.first(where:{$0.id==canvas.activePane && $0.content == .resource}) ?? canvas.panes.leaves.first(where:{$0.content == .resource}) {
            canvas.panes=canvas.panes.binding(detail.id,to:detail.id==sessionPaneID ? sessionSurface?.resourceID:store.selectedID)
        }
        if let node=store.selected,ResourceViewKind.preferred(for:node) == .hex,canvas.binary[node.id]==nil,!loadingBinary.contains(node.id) {
            loadHex(node.id,editing:false,pane:nil)
        }
        floating?.refresh()
    }
    private func makeFrame() {
        synchronize()
        let rect=layoutEngine.workspaceRect(width:bounds.width,height:bounds.height,sidebar:canvas.sidebar)
        let targets=canvas.panes.frames(in:rect)
        let now=ProcessInfo.processInfo.systemUptime
        if targets != targetFrames {
            window?.invalidateCursorRects(for:self)
            targetFrames=targets; motion.retarget(targets,time:now,reducedMotion:dividerDrag != nil || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        }
        let animating = motion.update(time:now)
        if followSessionOutput,let pane=sessionPaneID,let session=sessionSurface,
           let node=store.snapshot.node(session.resourceID),
           let frame=motion.current[pane] {
            let viewport=WorkspaceStyle.content(frame)
            let height=max(0,viewport.height-(canvas.inputHeights[pane] ?? 0))
            let notebook=canvas.notebooks[node.id] ?? Notebook(root:node,snapshot:store.snapshot,includeRoot:node.content.kind == .message,index:store.index)
            canvas.paneScroll[pane]=max(0,notebook.height(width:viewport.width)-height)
        }
        canvas.animationTime=now; canvas.reduceMotion=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        renderer.frame=layoutEngine.draw(snapshot:store.snapshot,state:canvas,width:bounds.width,height:bounds.height,frames:motion.current,index:store.index,projection:treeProjection())
        textSelection.decorate(&renderer.frame)
        if let target=dropTarget {
            renderer.frame.commands.append(.roundedStroke(target.rect.inset(1),6,2,.accent))
            if let label=dropLabel {
                let rect=Rect(target.rect.x+12,target.rect.y+target.rect.height+3,min(360,target.rect.width-24),26)
                renderer.frame.commands.append(.rounded(rect,6,.raised))
                renderer.frame.text(label,rect.x+9,rect.y+5,rect.width-18,size:11,ink:.text)
            }
        }
        window?.invalidateCursorRects(for:self)
        if let toast=store.toast {
            let width=min(520,bounds.width-48),x=(bounds.width-width)/2
            renderer.frame.fill(Rect(x,16,width,45),.selected)
            renderer.frame.text("✓  "+toast,x+16,30,width-32,size:13,ink:.accent)
        }
        if let editor=documentEditor,let frame=motion.current[editor.paneID] {
            let content=WorkspaceStyle.content(frame)
            editor.layout(NSRect(x:content.x,y:content.y,width:content.width,height:content.height))
        }
        if let pane=sessionPaneID,let frame=motion.current[pane],let height=canvas.inputHeights[pane] {
            let content=WorkspaceStyle.content(frame)
            floating?.layoutDock(NSRect(x:content.x+1,y:max(content.y,content.y+content.height-height),width:max(0,content.width-2),height:min(height,content.height)))
        }
        accessibilityHits.update(view:self,hits:renderer.frame.hits) { [weak self] hit in self?.performHit(hit) }
        if animating || (canvas.avatarState == .attention && !canvas.reduceMotion && window?.occlusionState.contains(.visible)==true) { DispatchQueue.main.asyncAfter(deadline:.now()+1.0/60) { [weak self] in self?.needsDisplay=true } }
    }
    private func treeProjection()->TreeProjection {
        let revision=canvas.query.isEmpty && canvas.quickView != .running && canvas.sortColumn==nil ? store.structureRevision:store.snapshot.revision
        let key=TreeProjectionKey(revision:revision,state:canvas)
        if projectionKey != key {
            cachedProjection=TreeProjection(rows:layoutEngine.rows(snapshot:store.snapshot,state:canvas,index:store.index))
            projectionKey=key
        }
        return cachedProjection
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area=NSTrackingArea(rect:.zero,options:[.mouseMoved,.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil)
        addTrackingArea(area); hoverTracking=area
    }
    override func mouseMoved(with event:NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        let hovered=renderer.frame.hit(x:point.x,y:point.y)?.action == .inscription
        if canvas.inscriptionHovered != hovered { canvas.inscriptionHovered=hovered; needsDisplay=true }
    }
    override func mouseExited(with event:NSEvent) {
        if canvas.inscriptionHovered { canvas.inscriptionHovered=false; needsDisplay=true }
    }
    override func mouseDown(with event: NSEvent) {
        rowJump.cancel(); normalKeys.reset(); canvas.pendingKeys=""
        window?.makeFirstResponder(self)
        let point=convert(event.locationInWindow,from:nil)
        resourceDrag=nil; pendingSelection=nil
        if let divider=paneDividers().last(where:{$0.hitRect.contains(point.x,point.y)}) {
            dividerDrag=divider; return
        }
        selectingText=false
        let hit=renderer.frame.hit(x:point.x,y:point.y)
        if hit?.action == .focusPane {
            canvas.activePane=hit!.value
            selectingText=textSelection.begin(at:point,in:renderer.frame,clicks:event.clickCount,extend:event.modifierFlags.contains(.shift))
            if selectingText { needsDisplay=true; return }
        }
        textSelection.clear()
        guard let hit else { return }
        if hit.action == .select {
            if let tree=canvas.panes.leaves.first(where:{$0.content == .tree}) { canvas.activePane=tree.id }
            if event.clickCount==1 { resourceDrag=(hit.value,point) }
            let gesture:TreeSelection.Gesture=event.modifierFlags.contains(.shift) ? .extend:(event.modifierFlags.contains(.command) ? .toggle:.replace)
            if gesture == .replace,event.clickCount==1,store.selectedIDs.count>1,store.selectedIDs.contains(hit.value) {
                pendingSelection=hit.value // Preserve the group until we know this isn't a drag.
            } else { store.selectTree(hit.value,gesture:gesture,visible:treeProjection().rows.map { $0.0.id }) }
            if event.clickCount==2 { insertOrChat() }
            synchronize(); needsDisplay=true; return
        }
        if hit.action == .windowDrag {
            if event.clickCount==2 { window?.zoom(nil) } else { window?.performDrag(with:event) }
            return
        }
        performHit(hit,clickCount:event.clickCount)
    }
    private func performHit(_ hit:HitRegion,clickCount:Int=1) {
        window?.makeFirstResponder(self)
        switch hit.action {
        case .windowClose:window?.performClose(nil)
        case .windowMinimize:window?.miniaturize(nil)
        case .windowZoom:window?.zoom(nil)
        case .hexSelect:
            if let offset=Int(hit.value),let hexEditor { hexEditor.selection=offset; canvas.hexSelections[hexEditor.document.resourceID]=offset }
        case .actionRaw, .actionResource:
            guard store.snapshot.node(hit.value) != nil else { return }
            store.selectedID=hit.value
            let pane=ensureResourcePane(excludingSession:true); canvas.activePane=pane
            canvas.panes=canvas.panes.displaying(pane,as:hit.action == .actionRaw ? .text:.automatic)
        case .settings:store.perform(.settings)
        case .palette:store.perform(.palette)
        case .notifications:store.perform(.notifications)
        case .attention: store.showAttention()
        case .sort:
            if let column=MetricColumn(rawValue:hit.value) {
                canvas.sortDescending=canvas.sortColumn==column ? !canvas.sortDescending:true
                canvas.sortColumn=column
            }
        case .select:
            if let tree=canvas.panes.leaves.first(where:{$0.content == .tree}) { canvas.activePane=tree.id }
            store.selectedID=hit.value
            if clickCount==2 { insertOrChat() }
        case .expand: toggle(hit.value)
        case .focusPane:
            canvas.activePane=hit.value
            if let pane=canvas.panes.leaves.first(where:{$0.id==hit.value}),pane.content == .resource { store.selectedID=pane.resourceID }
        case .closePane: closePane(hit.value)
        case .composer: showComposer()
        case .split, .splitDown: paneAction(hit.action == .splitDown ? .splitDown:.split)
        case .`new`: store.perform(.conversation)
        case .nav:
            if let view=QuickView(rawValue:hit.value) { canvas.quickView=view; canvas.collapsed=[]; canvas.treeScroll=0 }
        default: break
        }
        synchronize()
        needsDisplay=true
    }
    override func scrollWheel(with event: NSEvent) {
        defer { needsDisplay=true }
        let point=convert(event.locationInWindow,from:nil)
        let tree=treeFrame()
        if point.y >= tree.y && point.y < tree.y+tree.height && point.x >= tree.x && point.x < tree.x+tree.width {
            let maxScroll=max(0,Double(treeProjection().rows.count)*WorkspaceStyle.rowHeight-tree.height+20)
            canvas.treeScroll=min(maxScroll,max(0,canvas.treeScroll-Double(event.scrollingDeltaY)))
        } else if let pane=motion.current.first(where:{ $0.value.contains(point.x,point.y) }) {
            if pane.key==sessionPaneID { followSessionOutput=false }
            canvas.paneScroll[pane.key]=max(0,(canvas.paneScroll[pane.key] ?? 0)-Double(event.scrollingDeltaY))
        }
    }
    override func mouseDragged(with event:NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        if let divider=dividerDrag {
            canvas.panes=canvas.panes.resizing(path:divider.path,fraction:divider.fraction(atX:point.x,y:point.y))
            needsDisplay=true; return
        }
        if selectingText { textSelection.drag(to:point,in:renderer.frame); needsDisplay=true; return }
        guard let origin=resourceDrag,hypot(point.x-origin.point.x,point.y-origin.point.y)>=5,
              let node=store.snapshot.node(origin.id) else { return }
        resourceDrag=nil; pendingSelection=nil
        let selection=store.selectedIDs.contains(node.id) ? store.selectedIDs:[node.id]
        let ids=treeProjection().rows.map { $0.0.id }.filter { id in
            selection.contains(id) && !store.index.ancestors(of:id).contains(where:{selection.contains($0.id)})
        }
        let item=NSPasteboardItem(); item.setString(node.id,forType:.stingResource)
        if let data=try? JSONEncoder().encode(ids) { item.setData(data,forType:.stingResources) }
        item.setString(node.title,forType:.string)
        if let path=node.filePath { item.setString(URL(fileURLWithPath:path).absoluteString,forType:.fileURL) }
        let dragging=NSDraggingItem(pasteboardWriter:item)
        let preview=ContextDrop.dragPreview(title:ids.count>1 ? "\(ids.count) resources":node.title)
        dragging.setDraggingFrame(NSRect(x:point.x-16,y:point.y-16,width:preview.size.width,height:preview.size.height),contents:preview)
        beginDraggingSession(with:[dragging],event:event,source:self)
    }
    override func mouseUp(with event:NSEvent) {
        dividerDrag=nil
        if let pendingSelection { store.selectedID=pendingSelection }
        pendingSelection=nil; resourceDrag=nil; selectingText=false; textSelection.end(); needsDisplay=true
    }
    @objc func copy(_ sender:Any?) {
        if textSelection.hasSelection { textSelection.copy(); return }
        let titles=treeProjection().rows.filter { store.selectedIDs.contains($0.0.id) }.map { $0.0.title }
        guard !titles.isEmpty else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(titles.joined(separator:"\n"),forType:.string)
    }
    override func selectAll(_ sender:Any?) {
        if canvas.panes.leaves.first(where:{$0.id==canvas.activePane})?.content == .tree {
            store.selectAllTree(treeProjection().rows.map { $0.0.id })
        } else { textSelection.selectAll(in:renderer.frame) }
        needsDisplay=true
    }
    func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext)->NSDragOperation { context == .withinApplication ? [.copy,.move]:.copy }
    override func resetCursorRects() {
        super.resetCursorRects()
        for divider in paneDividers() {
            let r=divider.hitRect
            addCursorRect(NSRect(x:r.x,y:r.y,width:r.width,height:r.height),cursor:divider.axis == .horizontal ? .resizeLeftRight:.resizeUpDown)
        }
        for document in renderer.frame.textDocuments {
            addCursorRect(NSRect(x:document.viewport.x,y:document.viewport.y,width:document.viewport.width,height:document.viewport.height),cursor:.iBeam)
        }
    }
    override func draggingEntered(_ sender:any NSDraggingInfo)->NSDragOperation { updateDrop(sender) }
    override func draggingUpdated(_ sender:any NSDraggingInfo)->NSDragOperation { updateDrop(sender) }
    private func clearDrop() {
        dropTarget=nil; dropLabel=nil; expandDropTask?.cancel(); expandDropTask=nil; needsDisplay=true
    }
    private func updateDrop(_ sender:any NSDraggingInfo)->NSDragOperation {
        let point=convert(sender.draggingLocation,from:nil)
        let payload=ContextDrop.payload(sender.draggingPasteboard)
        guard let hit=renderer.frame.hits.last(where:{ $0.action == .select && $0.rect.contains(point.x,point.y) }),
              let target=store.snapshot.node(hit.value),payload.count>0 else { clearDrop(); return [] }
        let operation:NSDragOperation
        if !payload.ids.isEmpty {
            guard payload.ids.allSatisfy({ResourceDrop.canMove($0,under:target.id,in:store.snapshot)}) else { clearDrop(); return [] }
            operation = .move; dropLabel="Move under \(target.title)"
        } else {
            operation = .copy; dropLabel="Link \(payload.urls.count) file\(payload.urls.count==1 ? "":"s") under \(target.title)"
        }
        if dropTarget?.value != hit.value {
            expandDropTask?.cancel()
            expandDropTask=Task { [weak self] in
                do { try await Task.sleep(for:.milliseconds(650)) } catch { return }
                guard let self,self.dropTarget?.value==target.id else { return }
                self.canvas.expanded.insert(target.id); self.canvas.collapsed.remove(target.id)
                await self.store.discover(target.id); self.needsDisplay=true
            }
        }
        dropTarget=hit; needsDisplay=true; return operation
    }
    override func draggingExited(_ sender:(any NSDraggingInfo)?) { clearDrop() }
    override func concludeDragOperation(_ sender:(any NSDraggingInfo)?) { clearDrop() }
    override func performDragOperation(_ sender:any NSDraggingInfo)->Bool {
        guard updateDrop(sender) != [],let parent=dropTarget?.value else { return false }
        let payload=ContextDrop.payload(sender.draggingPasteboard)
        clearDrop()
        Task {
            do {
                if !payload.ids.isEmpty {
                    _=try await store.execute(.moveMany(ids:payload.ids,parentID:parent))
                    store.announce("Moved · ⌘Z to undo")
                } else {
                    _=try await store.attachFiles(payload.urls,parent:parent)
                    store.announce("Files linked to workspace")
                }
                canvas.expanded.insert(parent); canvas.collapsed.remove(parent); needsDisplay=true
            } catch { store.error=error.localizedDescription }
        }
        return true
    }
    var isEditingResource:Bool { hexEditor != nil }
    @objc func undo(_ sender:Any?) {
        if let hexEditor { hexEditor.undo(); canvas.hexBytes[hexEditor.document.resourceID]=hexEditor.bytes; canvas.hexSelections[hexEditor.document.resourceID]=hexEditor.selection; needsDisplay=true }
        else { store.send(.undo,select:true) }
    }
    override func keyDown(with event: NSEvent) {
        defer { needsDisplay=true }
        if let hexEditor {
            if event.keyCode==53 { finishHex(); return }
            if !event.modifierFlags.contains(.command) {
                let rect=motion.current[hexEditor.paneID] ?? Rect(0,0,700,400)
                let columns=HexRenderer.columns(width:rect.width)
                _=hexEditor.key(event,columns:columns)
                let y=Double(hexEditor.selection/columns)*22
                let scroll=canvas.paneScroll[hexEditor.paneID] ?? 0
                if y<scroll { canvas.paneScroll[hexEditor.paneID]=y }
                else if y+22>scroll+rect.height-50 { canvas.paneScroll[hexEditor.paneID]=max(0,y+72-rect.height) }
                canvas.hexBytes[hexEditor.document.resourceID]=hexEditor.bytes
                canvas.hexSelections[hexEditor.document.resourceID]=hexEditor.selection
                return
            }
        }
        canvas.normalMode=true
        if event.keyCode==53 {
            if rowJump.isActive { rowJump.cancel(); normalKeys.reset(); canvas.pendingKeys=""; recordDebug("Cancel row jump"); return }
            if store.treeSelection.visualRows { store.toggleVisualRows(); normalKeys.reset(); canvas.pendingKeys=""; lastEscape=ProcessInfo.processInfo.systemUptime; return }
            if textSelection.hasSelection { textSelection.clear(); return }
            let now=ProcessInfo.processInfo.systemUptime
            if now-lastEscape<0.7 { store.selectedID=nil; floating?.useOrchestrator(); canvas.pendingKeys="Orchestrator" }
            else { normalKeys.reset(); floating?.hide() }
            lastEscape=now; return
        }
        if event.modifierFlags.contains(.command) { super.keyDown(with:event); return }
        var parts:[String]=[]
        if event.modifierFlags.contains(.control) { parts.append("ctrl") }
        if event.modifierFlags.contains(.option) { parts.append("alt") }
        if event.modifierFlags.contains(.shift) { parts.append("shift") }
        let special:[UInt16:String]=[51:"backspace",48:"tab",36:"return",53:"escape",123:"left",124:"right",125:"down",126:"up"]
        let key=special[event.keyCode] ?? (event.charactersIgnoringModifiers?.lowercased() ?? "")
        if rowJump.isActive {
            switch rowJump.consume(key) {
            case .editing:canvas.pendingKeys=rowJump.label; return
            case .jump(let row):canvas.pendingKeys=""; normalKeys.reset(); jumpToRow(row); recordDebug("Complete row jump"); return
            case .cancelled:canvas.pendingKeys=""; normalKeys.reset(); return
            case .pass:canvas.pendingKeys=""; normalKeys.reset()
            }
        }
        parts.append(key)
        let resolution=normalKeys.consume(parts.joined(separator:"+"),registry:store.commandRegistry)
        canvas.pendingKeys=normalKeys.pending
        let commandID=resolution?.id
        recordDebug("Key "+parts.joined(separator:"+")+" → "+(commandID?.rawValue ?? (normalKeys.pending.isEmpty ? "unbound":"pending")))
        switch commandID {
        case .focus: insertOrChat()
        case .askAI: showComposer(askAI:true)
        case .visualRows:
            if store.selectedID==nil,let first=treeProjection().rows.first { store.selectedID=first.0.id }
            store.toggleVisualRows()
        case .next, .nextArrow: moveSelection(resolution?.count ?? 1)
        case .previous, .previousArrow: moveSelection(-(resolution?.count ?? 1))
        case .extendNext, .extendDown: moveSelection(resolution?.count ?? 1,extend:true)
        case .extendPrevious, .extendUp: moveSelection(-(resolution?.count ?? 1),extend:true)
        case .firstRow: jumpToRow(0)
        case .lastRow: jumpToRow(resolution?.explicitCount == true ? (resolution!.count-1):Int.max)
        case .goRow: rowJump.begin(); canvas.pendingKeys=rowJump.label
        case .search:
            store.prompt(title:"Find resource",initial:search) { [weak self] value in
                self?.search=value; self?.canvas.query=value; self?.canvas.treeScroll=0; self?.needsDisplay=true
            }
        case .collapse, .collapseArrow: navigateBranch(forward:false)
        case .expand, .expandArrow: navigateBranch(forward:true)
        case .nextPane:
            let panes=canvas.panes.leaves
            guard !panes.isEmpty else { return }
            let next=((panes.firstIndex { $0.id==canvas.activePane } ?? 0)+1)%panes.count
            canvas.activePane=panes[next].id; store.selectedID=panes[next].resourceID
        default:
            if let commandID { store.perform(commandID) }
            else if event.keyCode==53 { floating?.hide(); canvas.normalMode=true }
        }
    }
    private func moveSelection(_ delta: Int,extend:Bool=false) {
        let rows=treeProjection().rows
        guard !rows.isEmpty else { return }
        let current=rows.firstIndex { $0.0.id==store.selectedID } ?? 0
        let index=max(0,min(rows.count-1,current+delta))
        store.selectTree(rows[index].0.id,gesture:(extend || store.treeSelection.visualRows) ? .extend:.replace,visible:rows.map { $0.0.id })
        let tree=treeFrame()
        let y=Double(index)*WorkspaceStyle.rowHeight
        if y < canvas.treeScroll { canvas.treeScroll=y }
        if y+WorkspaceStyle.rowHeight > canvas.treeScroll+tree.height-20 { canvas.treeScroll=y+WorkspaceStyle.rowHeight+20-tree.height }
    }
    private func jumpToRow(_ requested:Int) {
        let rows=treeProjection().rows
        guard !rows.isEmpty else { return }
        let current=rows.firstIndex { $0.0.id==store.selectedID } ?? 0
        moveSelection(min(rows.count-1,max(0,requested))-current)
    }
    private func navigateBranch(forward:Bool) {
        guard let id=store.selectedID,let node=store.index.node(id) else { return }
        let rows=treeProjection().rows
        switch TreeNavigation.action(forward:forward,node:node,expanded:canvas.isExpanded(node),rows:rows) {
        case .expand,.collapse:toggle(id)
        case .select(let destination):store.selectedID=destination; revealSelection()
        case .none:break
        }
    }

    private func revealSelection() {
        let rows=treeProjection().rows
        guard let row=rows.firstIndex(where:{$0.0.id==store.selectedID}) else { return }
        let y=Double(row)*WorkspaceStyle.rowHeight,height=treeFrame().height
        canvas.treeScroll=max(0,min(canvas.treeScroll,y))
        if y+WorkspaceStyle.rowHeight>canvas.treeScroll+height { canvas.treeScroll=max(0,y+WorkspaceStyle.rowHeight-height) }
    }
    private func toggle(_ id: String) {
        guard let node=store.snapshot.node(id) else { return }
        if canvas.isExpanded(node) { canvas.expanded.remove(id); canvas.collapsed.insert(id) }
        else { canvas.expanded.insert(id); canvas.collapsed.remove(id); Task { await store.discover(id) } }
    }
    private func paneDividers()->[PaneDivider] {
        canvas.panes.dividers(in:layoutEngine.workspaceRect(width:bounds.width,height:bounds.height,sidebar:canvas.sidebar))
    }
    private func paneAction(_ action: CommandID) {
        defer { needsDisplay=true }
        if let resize=PaneResizeCommand(rawValue:action.rawValue) {
            let rect=layoutEngine.workspaceRect(width:bounds.width,height:bounds.height,sidebar:canvas.sidebar)
            canvas.panes=canvas.panes.resizing(paneID:canvas.activePane,axis:resize.horizontal ? .horizontal:.vertical,by:resize.points,in:rect)
            return
        }
        if action == .closePane { closePane(canvas.activePane); return }
        guard canvas.panes.leaves.count<8 else { return }
        if action == .tree {
            let pane=Pane(resourceID:nil,content:.tree)
            canvas.panes=canvas.panes.leaves.isEmpty ? .leaf(pane):.split(.horizontal,0.6,canvas.panes,.leaf(pane))
            canvas.activePane=pane.id; return
        }
        let kind=canvas.panes.leaves.first(where:{$0.id==canvas.activePane})?.content ?? .resource
        let pane=Pane(resourceID:kind == .resource ? store.selectedID:nil,content:kind)
        canvas.panes=canvas.panes.splitting(canvas.activePane,axis:action == .splitDown ? .vertical:.horizontal,new:pane)
        canvas.activePane=pane.id
    }
    private func closePane(_ id: String) {
        defer { needsDisplay=true }
        if sessionPaneID==id { floating?.hide(); sessionSurface=nil; sessionPaneID=nil }
        if let hexEditor,hexEditor.paneID==id {
            guard prepareHexClose({ [weak self] in self?.closePane(id) }) else { return }
            self.hexEditor=nil
        }
        if let editor=documentEditor,editor.paneID==id {
            guard editor.prepareToClose(onReady:{ [weak self] in self?.closePane(id) }) else { return }
            editor.leave()
        }
        if let pane=canvas.panes.leaves.first(where:{$0.id==id}),pane.content == .inspector,
           let (remaining,attachment)=PaneAttachment.detach(id,from:canvas.panes) {
            canvas.panes=remaining; canvas.hiddenInspectors.append(attachment)
        } else { canvas.panes=canvas.panes.removing(id) ?? .empty }
        if !canvas.panes.leaves.contains(where:{$0.content == .inspector}) { store.showInspector=false }
        if canvas.activePane==id { canvas.activePane=canvas.panes.leaves.first?.id ?? "" }
    }
    private func recordDebug(_ event:String) {
        debugEvents.append(String(format:"%.3f",ProcessInfo.processInfo.systemUptime)+" "+event)
        if debugEvents.count>40 { debugEvents.removeFirst(debugEvents.count-40) }
    }
    private func debugReport()->String {
        let responder=NSApp.keyWindow?.firstResponder.map { String(describing:type(of:$0)) } ?? "none"
        let mode=canvas.normalMode ? (store.treeSelection.visualRows ? "visual":"normal"):"insert"
        let paneTypes=canvas.panes.leaves.map { $0.content.rawValue }.joined(separator:", ")
        return """
        Sting interaction report
        Time: \(ISO8601DateFormatter().string(from:Date()))
        Focus: \(responder); context: \(FocusManager.context)
        Mode: \(mode); pending: \(normalKeys.pending); row jump: \(rowJump.digits ?? "inactive")
        Composer focused: \(floating?.ownsKeyboard ?? false)
        Document editor: \(documentEditor != nil); hex editor: \(hexEditor != nil)
        Panes: \(paneTypes); inspector shown: \(store.showInspector)
        Resources: \(store.snapshot.nodes.count); selected: \(store.selectedIDs.count)
        Recent workspace keys/commands (no document or chat text):
        \(debugEvents.joined(separator:"\n"))
        """
    }
    private func treeFrame()->Rect {
        guard let pane=canvas.panes.leaves.first(where:{$0.content == .tree}),let frame=motion.current[pane.id] else { return Rect(0,0,0,0) }
        return WorkspaceStyle.content(frame)
    }
    private func ensureResourcePane(excludingSession:Bool=false)->String {
        let resources=canvas.panes.leaves.filter { $0.content == .resource && (!excludingSession || $0.id != sessionPaneID) }
        if let pane=resources.first(where:{$0.id==canvas.activePane}) ?? resources.first { return pane.id }
        let pane=Pane(resourceID:store.selectedID)
        if let tree=canvas.panes.leaves.first(where:{$0.content == .tree}) {
            // Split only the content column; the inspector stays full height.
            canvas.panes=canvas.panes.splitting(tree.id,axis:.vertical,new:pane)
        } else { canvas.panes=canvas.panes.leaves.isEmpty ? .leaf(pane):.split(.horizontal,0.8,.leaf(pane),canvas.panes) }
        return pane.id
    }

    private func showComposer(useSelection:Bool=true,askAI:Bool=false) {
        if floating==nil { floating=try? FloatingComposer(store:store,onEscape:{ [weak self] in
            self?.lastEscape=ProcessInfo.processInfo.systemUptime
            self?.canvas.normalMode=true; self?.window?.makeKeyAndOrderFront(nil); self?.window?.makeFirstResponder(self)
        })
            floating?.onSubmitted={ [weak self] id,_ in self?.pendingSession=id; self?.needsDisplay=true }
            floating?.onDockChanged={ [weak self] in
                guard let self else { return }
                if self.floating?.isDocked != true { self.sessionPaneID=nil; self.sessionSurface=nil }
                self.needsDisplay=true
            }
        }
        canvas.normalMode=false; floating?.show(relativeTo:window,targetID:useSelection ? store.selectedID:nil,preferredRoute:askAI ? .model:nil)
        needsDisplay=true
    }
    private func insertOrChat() {
        guard let id=store.selectedID else { showComposer(); return }
        if let documentEditor {
            if documentEditor.document.resourceID==id { floating?.hide(); documentEditor.focus(in:self); return }
            guard documentEditor.prepareToClose(onReady:{ [weak self] in self?.insertOrChat() }) else { return }
            documentEditor.leave()
        }
        if let hexEditor {
            if hexEditor.document.resourceID==id { floating?.hide(); window?.makeFirstResponder(self); return }
            guard prepareHexClose({ [weak self] in self?.insertOrChat() }) else { return }
            self.hexEditor=nil
        }
        let paneID=ensureResourcePane()
        Task { [self] in
            do {
                guard let document=try await store.openDocument(id) else {
                    if store.snapshot.node(id)?.filePath != nil { loadHex(id,editing:true,pane:paneID) }
                    else if store.selectedID==id { showComposer() }
                    return
                }
                guard store.selectedID==id,canvas.panes.leaves.contains(where:{$0.id==paneID}) else { return }
                floating?.hide()
                let editor=DocumentEditor(document:document,paneID:paneID,store:store) { [weak self] in
                    guard let self else { return }
                    self.documentEditor=nil; self.canvas.editing.removeValue(forKey:paneID)
                    self.canvas.normalMode=true; self.window?.makeFirstResponder(self); self.needsDisplay=true
                }
                documentEditor=editor; canvas.activePane=paneID; canvas.editing[paneID]=id; canvas.normalMode=false
                addSubview(editor.scroll); makeFrame(); window?.makeKeyAndOrderFront(nil); editor.focus(in:self); needsDisplay=true
            } catch is CancellationError {} catch { store.error=error.localizedDescription }
        }
    }
    private func loadHex(_ id:String,editing:Bool,pane:String?) {
        loadingBinary.insert(id)
        Task {
            defer { loadingBinary.remove(id) }
            do {
                let document=try await store.openBinary(id)
                canvas.binary[id]=document
                if let pane {
                    canvas.panes=canvas.panes.displaying(pane,as:.hex)
                    if editing,store.selectedID==id,document.isComplete {
                        floating?.hide(); hexEditor=HexEditor(document:document,paneID:pane)
                        canvas.hexSelections[id]=0; canvas.hexEditing[pane]=id; canvas.normalMode=false; canvas.activePane=pane
                        window?.makeKeyAndOrderFront(nil); window?.makeFirstResponder(self)
                    }
                }
                if editing,!document.isComplete { store.announce("Hex preview only: editing is limited to files up to 4 MiB.") }
                needsDisplay=true
            } catch is CancellationError {} catch { if store.selectedID==id { store.error=error.localizedDescription } }
        }
    }
    private func saveHex(completion:(()->Void)?=nil) {
        guard let editor=hexEditor else { return }
        let bytes=editor.bytes
        Task {
            do {
                let saved=try await store.saveBinary(editor.document,data:bytes)
                editor.document=saved; canvas.binary[saved.resourceID]=saved
                store.announce("Saved"); completion?()
            } catch is CancellationError {} catch { store.error=error.localizedDescription }
        }
    }
    private func prepareHexClose(_ completion:@escaping ()->Void)->Bool {
        guard let editor=hexEditor,editor.isDirty else { return true }
        hexPrompt=try? NoticeWindow(title:"Save byte edits?",message:"Your changes have not been saved.",choices:["Save","Keep editing","Discard"]) { [weak self] choice in
            guard let self else { return }
            if choice==0 { self.saveHex { self.clearHex(); completion() } }
            else if choice==2 { self.canvas.hexBytes.removeValue(forKey:editor.document.resourceID); self.clearHex(); completion() }
        }
        hexPrompt?.showWindow(nil); return false
    }
    private func clearHex() {
        if let editor=hexEditor { canvas.hexSelections.removeValue(forKey:editor.document.resourceID); canvas.hexEditing.removeValue(forKey:editor.paneID) }
        hexEditor=nil; canvas.normalMode=true; needsDisplay=true
    }
    private func finishHex() {
        guard hexEditor != nil else { return }
        guard prepareHexClose({ [weak self] in self?.finishHex() }) else { return }
        clearHex()
    }
    func prepareToClose(onReady:@escaping ()->Void)->Bool {
        guard prepareHexClose(onReady) else { return false }
        return documentEditor?.prepareToClose(onReady:onReady) ?? true
    }
}

@MainActor
final class MetalResourceView: MTKView {
    private let renderer: MetalBackend
    private let store: WorkspaceStore
    private let id: String
    private var scroll=0.0
    private let textSelection=RenderedTextSelection()
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder:Bool { true }
    init(store: WorkspaceStore,id:String) throws {
        guard let device=MTLCreateSystemDefaultDevice() else { throw MetalBackend.RenderError.unavailable }
        self.store=store; self.id=id; renderer=try MetalBackend(device:device)
        super.init(frame:.zero,device:device)
        colorPixelFormat = .bgra8Unorm; clearColor=MTLClearColorMake(0.085,0.09,0.105,1)
        delegate=renderer; preferredFramesPerSecond=30
        isPaused=true; enableSetNeedsDisplay=true
        store.observe(self) { [weak self] in self?.needsDisplay=true }
        renderer.beforeDraw={ [weak self] in
            guard let self else { return }
            var list=DisplayList(width:self.bounds.width,height:self.bounds.height)
            list.fill(Rect(0,0,self.bounds.width,self.bounds.height),.background)
            if let node=self.store.snapshot.node(self.id) { RendererRegistry().draw(node,snapshot:self.store.snapshot,in:Rect(0,0,self.bounds.width,self.bounds.height),scroll:self.scroll,into:&list) }
            self.textSelection.decorate(&list)
            self.renderer.frame=list
        }
    }
    required init(coder: NSCoder) { fatalError() }
    override func scrollWheel(with event: NSEvent) { scroll=max(0,scroll-Double(event.scrollingDeltaY)); needsDisplay=true }
    override func resetCursorRects() {
        super.resetCursorRects()
        for document in renderer.frame.textDocuments { addCursorRect(NSRect(x:document.viewport.x,y:document.viewport.y,width:document.viewport.width,height:document.viewport.height),cursor:.iBeam) }
    }
    override func mouseDown(with event:NSEvent) {
        window?.makeFirstResponder(self)
        _=textSelection.begin(at:convert(event.locationInWindow,from:nil),in:renderer.frame,clicks:event.clickCount,extend:event.modifierFlags.contains(.shift))
        needsDisplay=true
    }
    override func mouseDragged(with event:NSEvent) { textSelection.drag(to:convert(event.locationInWindow,from:nil),in:renderer.frame); needsDisplay=true }
    override func mouseUp(with event:NSEvent) { textSelection.end() }
    @objc func copy(_ sender:Any?) { textSelection.copy() }
    override func selectAll(_ sender:Any?) { textSelection.selectAll(in:renderer.frame); needsDisplay=true }
    override func keyDown(with event:NSEvent) {
        if event.keyCode==53 { textSelection.clear(); needsDisplay=true } else { super.keyDown(with:event) }
    }
}
