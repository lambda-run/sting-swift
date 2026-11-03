import AppKit
import StingRender
import StingProtocol

struct PopoverChoice {
    var title:String
    var detail:String
    var selected:Bool=false
}

@MainActor
private final class PopoverPanel:NSPanel {
    var keyHandler:((NSEvent)->Bool)?
    var dismiss:(()->Void)?
    override var canBecomeKey:Bool { true }
    override func keyDown(with event:NSEvent) { if keyHandler?(event) != true { super.keyDown(with:event) } }
    override func cancelOperation(_ sender:Any?) { dismiss?() }
    override func performClose(_ sender:Any?) { dismiss?() }
}

/// A transient anchored surface; content and hit testing use our renderer.
@MainActor
final class ChoicePopover {
    private let panel:PopoverPanel
    private let surface:SurfaceCanvas
    private let choices:[PopoverChoice]
    private let choose:(Int)->Void
    private let dismissed:()->Void
    private var highlighted:Int
    private var clickMonitor:Any?
    private var resignObserver:NSObjectProtocol?
    private var closed=false
    private var controls:ModelControls?
    private var listScroll=ListScrollState()
    private var listOffset:Int { get { listScroll.firstRow } set { listScroll.seek(newValue) } }
    private var focusControl:HitAction?
    var firstVisibleRow:Int { listOffset }
    private let controlsChanged:((InferenceOptions)->Void)?
    init(title:String,choices:[PopoverChoice],width:Double=390,initialRow:Int?=nil,controls:ModelControls?=nil,controlsChanged:((InferenceOptions)->Void)?=nil,choose:@escaping (Int)->Void,dismissed:@escaping ()->Void) throws {
        self.controls=controls; self.controlsChanged=controlsChanged
        self.choices=choices; self.choose=choose; self.dismissed=dismissed
        highlighted=choices.firstIndex(where:{$0.selected}) ?? 0
        let header=controls?.height ?? (title.isEmpty ? 8.0:38.0),height=header+Double(min(6,choices.count))*51+8
        surface=try SurfaceCanvas(width:width,height:height)
        panel=PopoverPanel(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.backgroundColor = .clear; panel.isOpaque=false; panel.hasShadow=true; panel.level = .popUpMenu
        panel.isReleasedWhenClosed=false; panel.contentView=surface
        listOffset=min(max(0,initialRow ?? (highlighted-5)),max(0,choices.count-6))
        surface.compose={ [weak self] width,height in
            var list=DisplayList(width:width,height:height)
            guard let self else { return list }
            let dark=Ink.text,muted=Ink.muted
            list.fill(Rect(0,0,width,height),.panel)
            if !title.isEmpty { list.text(title,16,12,width-32,size:12,ink:muted) }
            self.controls?.draw(width:width,into:&list)
            if let field=self.focusControl,let controls=self.controls {
                let y=field == .effort || controls.efforts.isEmpty ? 42.0:106.0
                list.commands.append(.roundedStroke(Rect(10,y-3,width-20,59),8,1,.accent))
            }
            if self.controls != nil {
                list.commands.append(.icon(Rect(width-34,11,16,16),.refresh,.muted))
                list.hits.append(.init(Rect(width-45,2,40,34),.reset))
            }
            for i in self.listOffset..<min(choices.count,self.listOffset+6) {
                let choice=choices[i]
                let row=Rect(6,header+Double(i-self.listOffset)*51,width-12,50)
                if i==self.highlighted { list.commands.append(.rounded(row,8,.raised)) }
                list.text(choice.title,18,row.y+7,width-56,size:13,ink:dark)
                list.text(choice.detail,18,row.y+28,width-56,size:10,ink:muted)
                if choice.selected { list.commands.append(.icon(Rect(width-30,row.y+15,14,14),.check,dark)) }
                list.hits.append(HitRegion(row,.choose,String(i)))
            }
            return list
        }
        surface.action={ [weak self] hit in
            guard let self else { return }
            if hit.action == .reset { self.controls?.options=InferenceOptions(); self.controlsChanged?(InferenceOptions()); self.surface.needsDisplay=true }
            else if [.effort,.speed].contains(hit.action),let index=Int(hit.value) { self.setControl(hit.action,index:index) }
            else if let index=Int(hit.value) { self.select(index) }
        }
        surface.pointerAction={ [weak self] point in
            guard let self,let controls=self.controls else { return false }
            var frame=DisplayList(width:width,height:height); controls.draw(width:width,into:&frame)
            guard let hit=frame.hit(x:point.x,y:point.y),let value=Int(hit.value) else { return false }
            self.setControl(hit.action,index:value)
            return true
        }
        surface.pixelScrollAction={ [weak self] pixels in
            guard let self,pixels != 0 else { return }
            self.listScroll.scroll(pixels:pixels,rowHeight:51,maximum:choices.count-6)
            self.surface.needsDisplay=true
        }
        panel.dismiss={ [weak self] in self?.close() }
        panel.keyHandler={ [weak self] event in
            guard let self else { return false }
            if event.keyCode==48,let controls=self.controls {
                let keys:[HitAction?]=[nil]+(controls.efforts.isEmpty ? []:[.effort])+(controls.speeds.isEmpty ? []:[.speed])
                let current=keys.firstIndex(where:{$0==self.focusControl}) ?? 0
                self.focusControl=keys[(current+(event.modifierFlags.contains(.shift) ? keys.count-1:1))%keys.count]
                self.surface.needsDisplay=true; return true
            }
            if [123,124].contains(event.keyCode),let field=self.focusControl,let controls=self.controls {
                let current=field == .effort ? (controls.options.effort.flatMap{controls.efforts.firstIndex(of:$0)}.map{$0+1} ?? 0):(controls.options.speed.flatMap{controls.speeds.firstIndex(of:$0)}.map{$0+1} ?? 0)
                let count=field == .effort ? controls.efforts.count:controls.speeds.count
                self.setControl(field,index:min(count,max(0,current+(event.keyCode==123 ? -1:1)))); return true
            }
            switch event.keyCode {
            case 53: self.close()
            case 125: self.highlighted=min(choices.count-1,self.highlighted+1); self.revealHighlight()
            case 126: self.highlighted=max(0,self.highlighted-1); self.revealHighlight()
            case 36: self.select(self.highlighted)
            default: return false
            }
            return true
        }
    }
    func show(above rect:NSRect,in view:NSView) {
        guard let parent=view.window else { return }
        let anchor=parent.convertToScreen(view.convert(rect,to:nil)),size=panel.frame.size
        let screen=parent.screen?.visibleFrame ?? anchor
        let x=min(screen.maxX-size.width-8,max(screen.minX+8,anchor.minX))
        let y=anchor.maxY+size.height+8<=screen.maxY ? anchor.maxY+8:anchor.minY-size.height-8
        panel.setFrameOrigin(NSPoint(x:x,y:y)); parent.addChildWindow(panel,ordered:.above)
        panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(panel)
        clickMonitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] event in
            if let self,event.window !== self.panel { self.close() }; return event
        }
        resignObserver=NotificationCenter.default.addObserver(forName:NSApplication.didResignActiveNotification,object:nil,queue:.main) { [weak self] _ in Task { @MainActor in self?.close() } }
    }
    private func setControl(_ field:HitAction,index:Int) {
        guard var controls else { return }
        if field == .effort,index>=0,index<=controls.efforts.count { controls.options.effort=index==0 ? nil:controls.efforts[index-1] }
        else if field == .speed,index>=0,index<=controls.speeds.count { controls.options.speed=index==0 ? nil:controls.speeds[index-1] }
        else { return }
        self.controls=controls; controlsChanged?(controls.options); surface.needsDisplay=true
    }
    private func revealHighlight() {
        if highlighted<listOffset { listOffset=highlighted }
        if highlighted>=listOffset+6 { listOffset=highlighted-5 }
        surface.needsDisplay=true
    }
    private func select(_ index:Int) { guard choices.indices.contains(index) else { return }; choose(index); close() }
    func close() {
        guard !closed else { return }; closed=true
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }; clickMonitor=nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }; resignObserver=nil
        panel.parent?.removeChildWindow(panel); panel.orderOut(nil); dismissed()
    }
}
