// Compiled with the actual Metal backend by preview-workspace.sh; no generated design mockup.
import Foundation
import AppKit
import MetalKit
import StingProtocol
import StingRender

@main enum WorkspacePreview {
    @MainActor static func main() throws {
        guard CommandLine.arguments.count==3,let device=MTLCreateSystemDefaultDevice() else { fatalError("Usage: preview-workspace snapshot.json output-directory") }
        let snapshot=try WireCodec.decoder().decode(WorkspaceSnapshot.self,from:Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1])))
        let directory=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let size=CGSize(width:1200,height:720)
        var state=CanvasState()
        state.selectedID=snapshot.localMachine?.id
        state.avatarNormalPath=FileManager.default.currentDirectoryPath+"/assets/brand/sting-mark-white.png"
        state.inscriptionPath=FileManager.default.currentDirectoryPath+"/assets/brand/sting-inscription-line.png"
        state.panes = .split(.horizontal,0.77,.leaf(Pane(id:"tree",content:.tree)),.leaf(Pane(id:"inspector",content:.inspector)))
        state.activePane="tree"
        for theme in [ColorTheme.sting,.light,.paper] {
            var appearance=Appearance(); appearance.selectTheme(theme)
            let renderer=try MetalBackend(device:device,appearance:appearance)
            renderer.frame=WorkspaceLayout().draw(snapshot:snapshot,state:state,width:size.width,height:size.height,frames:[:])
            let image=try renderer.image(size:size,scale:1)
            let bitmap=NSBitmapImageRep(cgImage:image)
            guard let png=bitmap.representation(using:.png,properties:[:]) else { fatalError("PNG encoding failed") }
            let path=directory.appendingPathComponent("sting-\(theme.rawValue).png")
            try png.write(to:path); print(path.path)
        }
        var attentionAppearance=Appearance(); attentionAppearance.selectTheme(.paper)
        state.avatarState = .attention; state.unreadCount=3; state.attentionInk=attentionAppearance.theme.attentionInk
        let attentionRenderer=try MetalBackend(device:device,appearance:attentionAppearance)
        attentionRenderer.frame=WorkspaceLayout().draw(snapshot:snapshot,state:state,width:size.width,height:size.height,frames:[:])
        let attentionImage=try attentionRenderer.image(size:size,scale:1)
        let attentionPath=directory.appendingPathComponent("sting-attention.png")
        try NSBitmapImageRep(cgImage:attentionImage).representation(using:.png,properties:[:])!.write(to:attentionPath)
        print(attentionPath.path)
        state.avatarState = .normal; state.unreadCount=0
        state.inscriptionHovered=true
        let hoverRenderer=try MetalBackend(device:device,appearance:attentionAppearance)
        hoverRenderer.frame=WorkspaceLayout().draw(snapshot:snapshot,state:state,width:size.width,height:size.height,frames:[:])
        let hoverImage=try hoverRenderer.image(size:size,scale:1)
        let hoverPath=directory.appendingPathComponent("sting-inscription-hover.png")
        try NSBitmapImageRep(cgImage:hoverImage).representation(using:.png,properties:[:])!.write(to:hoverPath)
        print(hoverPath.path)
        state.inscriptionHovered=false
        var transparent=Appearance(); transparent.selectTheme(.light); transparent.glass=true
        state.glass=true
        let glassRenderer=try MetalBackend(device:device,appearance:transparent)
        glassRenderer.frame=WorkspaceLayout().draw(snapshot:snapshot,state:state,width:size.width,height:size.height,frames:[:])
        let glassImage=try glassRenderer.image(size:size,scale:1)
        let glassBitmap=NSBitmapImageRep(cgImage:glassImage)
        let alpha=glassBitmap.colorAt(x:600,y:600)!.alphaComponent
        precondition(alpha>0.85 && alpha<0.88,"Glass must remain translucent while shielding text from background windows")
        let glassOutput=directory.appendingPathComponent("sting-glass.png")
        try glassBitmap.representation(using:.png,properties:[:])!.write(to:glassOutput)
        print("Verified transparent background alpha: \(alpha)")
        print(glassOutput.path)
        var appearance=Appearance(); appearance.selectTheme(.paper)
        let voice=VoiceOverlayLayout().draw(.inputProblem("No microphone audio received","Check the input device and try again."))
        let renderer=try MetalBackend(device:device,appearance:appearance)
        renderer.frame=voice
        renderer.frame.commands.insert(.clipRounded(Rect(0,0,voice.width,voice.height),16),at:0)
        renderer.frame.commands.append(.unclip)
        let image=try renderer.image(size:CGSize(width:voice.width,height:voice.height))
        let output=directory.appendingPathComponent("sting-input-warning.png")
        try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!.write(to:output)
        print(output.path)
    }
}
