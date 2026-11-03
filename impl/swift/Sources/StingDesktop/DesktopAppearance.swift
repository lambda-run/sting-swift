import AppKit
import MetalKit
import StingRender

/// Main-actor platform adapter. The persisted value and palette are platform-neutral.
@MainActor
final class DesktopAppearance {
    static let shared=DesktopAppearance()
    static let changed=Notification.Name("Sting.AppearanceChanged")
    private(set) var value:Appearance
    private init() {
        value=UserDefaults.standard.data(forKey:"Sting.appearance").flatMap { try? JSONDecoder().decode(Appearance.self,from:$0) } ?? Appearance()
        value.migrateLegacyGlass()
        UserDefaults.standard.set(try? JSONEncoder().encode(value),forKey:"Sting.appearance")
    }
    func update(_ body:(inout Appearance)->Void) {
        body(&value)
        UserDefaults.standard.set(try? JSONEncoder().encode(value),forKey:"Sting.appearance")
        NotificationCenter.default.post(name:Self.changed,object:nil)
    }
}

@MainActor
final class GlassHost:NSView {
    let content:NSView
    private let blur=NSVisualEffectView()
    init(_ content:NSView) {
        self.content=content; super.init(frame:content.frame)
        blur.material = .hudWindow; blur.blendingMode = .behindWindow; blur.state = .active
        blur.autoresizingMask=[.width,.height]; content.autoresizingMask=[.width,.height]
        addSubview(blur); addSubview(content)
        NotificationCenter.default.addObserver(self,selector:#selector(refresh),name:DesktopAppearance.changed,object:nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(refresh),name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
        refresh()
    }
    required init?(coder:NSCoder) { fatalError() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refresh() }
    override func layout() { super.layout(); blur.frame=bounds; content.frame=bounds }
    override func resizeSubviews(withOldSize oldSize:NSSize) { super.resizeSubviews(withOldSize:oldSize); blur.frame=bounds; content.frame=bounds }
    @objc private func refresh() {
        let value=DesktopAppearance.shared.value
        let glass=value.usesGlass(reduceTransparency:NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        blur.isHidden = !glass || !value.blursBackground
        let light=value.theme.isLight
        let appearance=NSAppearance(named:light ? .aqua:.darkAqua)
        self.appearance=appearance; blur.appearance=appearance
        blur.material=light ? .underWindowBackground:.hudWindow
        if let window {
            window.appearance=appearance
            window.isOpaque = !glass && window.styleMask.contains(.titled)
            window.backgroundColor = .clear
        }
        wantsLayer=true; layer?.cornerRadius=value.rounded ? (light ? 20:14):0; layer?.masksToBounds=true
        layer?.borderWidth=glass ? 1:0
        layer?.borderColor=NSColor.white.withAlphaComponent(light ? 0.55:0.15).cgColor
        layer?.isOpaque=false; layer?.backgroundColor=NSColor.clear.cgColor
        content.wantsLayer=true; content.layer?.isOpaque=false
        content.layer?.backgroundColor=NSColor.clear.cgColor
        if let metal=content as? MTKView { metal.clearColor=MTLClearColorMake(0,0,0,0); metal.layer?.cornerRadius=value.rounded ? (light ? 20:14):0; metal.needsDisplay=true }
    }
}
