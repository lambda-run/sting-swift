import AppKit
import MetalKit
import StingRender

@MainActor
private final class SurfaceHostWindow:NSWindow {
    override var canBecomeKey:Bool { true }
    override var canBecomeMain:Bool { true }
    override func performKeyEquivalent(with event:NSEvent)->Bool {
        if event.modifierFlags.contains(.command),event.charactersIgnoringModifiers=="w" { close(); return true }
        return super.performKeyEquivalent(with:event)
    }
    override func cancelOperation(_ sender:Any?) { close() }
    override func performClose(_ sender:Any?) { close() }
}

@MainActor
final class SurfaceCanvas:MTKView {
    private let renderer:MetalBackend
    private let accessibilityHits=HitAccessibility()
    var compose:((Double,Double)->DisplayList)?
    var action:((HitRegion)->Void)?
    var scrollAction:((Double)->Void)?
    var pixelScrollAction:((Double)->Void)?
    var pointerAction:((CGPoint)->Bool)?
    var mouseAction:((NSEvent,HitRegion?)->Bool)?
    var selectAllAction:(()->Void)?
    var keyEquivalentAction:((NSEvent)->Bool)?
    var keyAction:((NSEvent)->Bool)?
    override var isFlipped:Bool { true }
    override var acceptsFirstResponder:Bool { true }
    init(width:Double,height:Double) throws {
        guard let device=MTLCreateSystemDefaultDevice() else { throw MetalBackend.RenderError.unavailable }
        renderer=try MetalBackend(device:device)
        super.init(frame:NSRect(x:0,y:0,width:width,height:height),device:device)
        colorPixelFormat = .bgra8Unorm; clearColor=MTLClearColorMake(0.085,0.09,0.105,1)
        delegate=renderer; isPaused=true; enableSetNeedsDisplay=true
        wantsLayer=true; layer?.cornerRadius=12; layer?.masksToBounds=true
        renderer.beforeDraw={ [weak self] in
            guard let self,let compose=self.compose else { return }
            self.renderer.frame=compose(self.bounds.width,self.bounds.height)
            self.accessibilityHits.update(view:self,hits:self.renderer.frame.hits) { [weak self] hit in
                if hit.action == .windowClose { self?.window?.performClose(nil) } else { self?.action?(hit) }
            }
        }
    }
    required init(coder:NSCoder) { fatalError() }
    override func mouseDown(with event:NSEvent) {
        let point=convert(event.locationInWindow,from:nil)
        if mouseAction?(event,renderer.frame.hit(x:point.x,y:point.y))==true { return }
        if pointerAction?(point)==true { return }
        if let hit=renderer.frame.hit(x:point.x,y:point.y) {
            if hit.action == .windowClose { window?.performClose(nil) }
            else { action?(hit) }
        } else if point.y<44 { window?.performDrag(with:event) }
    }
    override func mouseDragged(with event:NSEvent) { _=pointerAction?(convert(event.locationInWindow,from:nil)) }
    override func scrollWheel(with event:NSEvent) {
        let delta = -Double(event.scrollingDeltaY)
        if let pixelScrollAction { pixelScrollAction(delta*(event.hasPreciseScrollingDeltas ? 1:20)) }
        else { scrollAction?(delta) }
        needsDisplay=true
    }
    override func performKeyEquivalent(with event:NSEvent)->Bool {
        if keyEquivalentAction?(event)==true { return true }
        return super.performKeyEquivalent(with:event)
    }
    override func keyDown(with event:NSEvent) {
        if keyAction?(event)==true { return }
        if event.keyCode==53 { window?.performClose(nil) } else { super.keyDown(with:event) }
    }
    override func selectAll(_ sender:Any?) { selectAllAction?() }
    override func cancelOperation(_ sender:Any?) { window?.performClose(sender) }
}

@MainActor
class SurfaceWindowController:NSWindowController,NSWindowDelegate {
    let surface:SurfaceCanvas
    private let surfaceTitle:String
    var didClose:(()->Void)?
    init(title:String,width:Double,height:Double) throws {
        surface=try SurfaceCanvas(width:width,height:height); surfaceTitle=title
        let window=SurfaceHostWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.title=title; window.backgroundColor = .clear; window.isOpaque=false
        window.hasShadow=true; window.isReleasedWhenClosed=false
        window.appearance=NSAppearance(named:.darkAqua); window.minSize=NSSize(width:width,height:height)
        window.contentView=GlassHost(surface)
        super.init(window:window)
        window.delegate=self
        surface.compose={ [weak self] width,height in
            guard let self else { return DisplayList(width:width,height:height) }
            var list=DisplayList(width:width,height:height)
            list.fill(Rect(0,0,width,height),.background)
            list.fill(Rect(0,0,width,44),.panel)
            list.text(self.surfaceTitle,20,14,width-84,size:13)
            list.commands.append(.icon(Rect(width-35,14,14,14),.close,.text))
            list.hits.append(HitRegion(Rect(width-48,4,42,36),.windowClose))
            self.render(&list,width:width,height:height)
            return list
        }
        surface.action={ [weak self] hit in self?.handle(hit) }
        surface.scrollAction={ [weak self] delta in self?.scroll(delta) }
        window.center()
    }
    required init?(coder:NSCoder) { fatalError() }
    func render(_ list:inout DisplayList,width:Double,height:Double) {}
    func handle(_ hit:HitRegion) {}
    func scroll(_ delta:Double) {}
    func invalidate() { surface.needsDisplay=true }
    func windowWillClose(_ notification:Notification) { didClose?() }
    override func showWindow(_ sender:Any?) { super.showWindow(sender); window?.makeKeyAndOrderFront(sender); invalidate() }
    func button(_ list:inout DisplayList,_ rect:Rect,_ title:String,_ action:HitAction,primary:Bool=false,enabled:Bool=true) {
        list.commands.append(.rounded(rect,8,primary ? .selected:.raised))
        list.commands.append(.centerText(rect.inset(6),title,12,!enabled ? .muted:(primary ? .accent:.text),false))
        if enabled { list.hits.append(HitRegion(rect,action)) }
    }
    func textInput(_ field:NSTextField,placeholder:String="") {
        field.isBordered=false; field.isBezeled=false; field.drawsBackground=false
        field.focusRingType = .none; field.textColor = .labelColor; field.font = .systemFont(ofSize:13)
        field.placeholderString=placeholder; surface.addSubview(field)
    }
}
