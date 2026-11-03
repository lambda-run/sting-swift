import AppKit
import MetalKit
import CoreText
import StingRender

/// The platform-specific bottom layer. Layout and hit testing live in StingRender.
@MainActor
final class MetalBackend: NSObject, MTKViewDelegate {
    private struct Vertex { var position: SIMD2<Float>; var uv: SIMD2<Float>; var color: SIMD4<Float> }
    let device: any MTLDevice
    private let queue: any MTLCommandQueue
    private let pipeline: any MTLRenderPipelineState
    private let glowPipeline: any MTLRenderPipelineState
    private let roundedPipeline:any MTLRenderPipelineState
    private let white: any MTLTexture
    private var textCache: [String: any MTLTexture] = [:]
    private var imageCache: [String: any MTLTexture] = [:]
    var frame = DisplayList(width: 1, height: 1)
    var beforeDraw: (() -> Void)?
    private let appearanceOverride:Appearance?
    private var appearance:Appearance { appearanceOverride ?? DesktopAppearance.shared.value }
    private var reduceTransparency:Bool { appearanceOverride == nil && NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    init(device: any MTLDevice,appearance:Appearance?=nil) throws {
        self.appearanceOverride=appearance
        self.device=device
        guard let queue=device.makeCommandQueue() else { throw RenderError.unavailable }
        self.queue=queue
        let source="""
        #include <metal_stdlib>
        using namespace metal;
        struct V { float2 position; float2 uv; float4 color; };
        struct O { float4 position [[position]]; float2 uv; float4 color; float2 point; };
        vertex O vertex_main(const device V *v [[buffer(0)]], constant float2 &size [[buffer(1)]], uint id [[vertex_id]]) {
            O o; o.position=float4(v[id].position.x/size.x*2-1,1-v[id].position.y/size.y*2,0,1);
            o.uv=v[id].uv; o.color=v[id].color; o.point=v[id].position; return o;
        }
        float clipCoverage(float2 point, constant float4 *clips, uint count) {
            float coverage=1.0;
            for (uint i=0;i<count;i++) {
                float4 rect=clips[i*2]; float radius=clips[i*2+1].x;
                float2 q=abs(point-(rect.xy+rect.zw*0.5))-rect.zw*0.5+radius;
                float d=length(max(q,0.0))+min(max(q.x,q.y),0.0)-radius;
                float aa=max(fwidth(d),0.35);
                coverage*=1.0-smoothstep(-aa*0.5,aa*0.5,d);
            }
            return coverage;
        }
        float roundedDistance(float2 point,float4 rect,float radius) {
            float2 q=abs(point-(rect.xy+rect.zw*0.5))-rect.zw*0.5+radius;
            return length(max(q,0.0))+min(max(q.x,q.y),0.0)-radius;
        }
        fragment float4 fragment_rounded(O in [[stage_in]], constant float4 &rect [[buffer(0)]],
                                         constant float4 &style [[buffer(3)]], constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            float d=roundedDistance(in.point,rect,style.x), aa=max(fwidth(d),0.35);
            float coverage=1.0-smoothstep(-aa*0.5,aa*0.5,d);
            if (style.y>0.0) {
                float4 inner=float4(rect.xy+style.y, max(float2(0.0),rect.zw-2.0*style.y));
                float innerD=roundedDistance(in.point,inner,max(0.0,style.x-style.y));
                coverage*=smoothstep(-aa*0.5,aa*0.5,innerD);
            }
            return in.color*coverage*clipCoverage(in.point,clips,clipCount);
        }
        fragment float4 fragment_main(O in [[stage_in]], texture2d<float> tex [[texture(0)]],
                                      constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            constexpr sampler s(mag_filter::linear,min_filter::linear,address::clamp_to_edge);
            return tex.sample(s,in.uv)*in.color*clipCoverage(in.point,clips,clipCount);
        }
        // Blur the transparent image's alpha, never a geometric badge behind it.
        fragment float4 fragment_glow(O in [[stage_in]], texture2d<float> tex [[texture(0)]],
                                      constant float4 &blurSettings [[buffer(0)]],
                                      constant float4 *clips [[buffer(1)]], constant uint &clipCount [[buffer(2)]]) {
            constexpr sampler s(mag_filter::linear,min_filter::linear,address::clamp_to_zero);
            float2 uv=in.uv*(1.0+2.0*blurSettings.xy)-blurSettings.xy;
            float alpha=0.0,weight=0.0;
            for (int y=-4;y<=4;y++) {
                for (int x=-4;x<=4;x++) {
                    float w=exp(-float(x*x+y*y)/8.0);
                    alpha+=tex.sample(s,uv+float2(x,y)*blurSettings.zw).a*w;
                    weight+=w;
                }
            }
            return in.color*(alpha/weight)*clipCoverage(in.point,clips,clipCount);
        }
        """
        let library=try device.makeLibrary(source:source,options:nil)
        let descriptor=MTLRenderPipelineDescriptor()
        descriptor.vertexFunction=library.makeFunction(name:"vertex_main")
        descriptor.fragmentFunction=library.makeFunction(name:"fragment_main")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.colorAttachments[0].isBlendingEnabled=true
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .one
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        pipeline=try device.makeRenderPipelineState(descriptor:descriptor)
        descriptor.fragmentFunction=library.makeFunction(name:"fragment_glow")
        glowPipeline=try device.makeRenderPipelineState(descriptor:descriptor)
        descriptor.fragmentFunction=library.makeFunction(name:"fragment_rounded")
        roundedPipeline=try device.makeRenderPipelineState(descriptor:descriptor)
        let td=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:1,height:1,mipmapped:false)
        guard let white=device.makeTexture(descriptor:td) else { throw RenderError.unavailable }
        self.white=white
        var pixel: UInt32 = .max
        white.replace(region:MTLRegionMake2D(0,0,1,1),mipmapLevel:0,withBytes:&pixel,bytesPerRow:4)
        super.init()
    }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    func draw(in view: MTKView) {
        beforeDraw?()
        guard view.bounds.width > 0, view.bounds.height > 0,
              let descriptor=view.currentRenderPassDescriptor, let drawable=view.currentDrawable,
              let command=queue.makeCommandBuffer() else { return }
        guard encode(descriptor:descriptor,command:command,logicalSize:view.bounds.size,pixelSize:CGSize(width:drawable.texture.width,height:drawable.texture.height)) else { return }
        command.present(drawable); command.commit()
    }
    /// Image export uses exactly the same display list and GPU encoder as the window.
    func image(size:CGSize,scale:Double=2) throws -> CGImage {
        guard size.width>0,size.height>0,scale>0 else { throw RenderError.unavailable }
        let width=Int(size.width*scale),height=Int(size.height*scale)
        let td=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
        td.storageMode = .shared; td.usage = .renderTarget
        guard let texture=device.makeTexture(descriptor:td),let command=queue.makeCommandBuffer() else { throw RenderError.unavailable }
        let pass=MTLRenderPassDescriptor(); pass.colorAttachments[0].texture=texture
        pass.colorAttachments[0].loadAction = .clear; pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,0)
        guard encode(descriptor:pass,command:command,logicalSize:size,pixelSize:CGSize(width:width,height:height)) else { throw RenderError.unavailable }
        command.commit(); command.waitUntilCompleted()
        if let error=command.error { throw error }
        var bytes=[UInt8](repeating:0,count:width*height*4)
        texture.getBytes(&bytes,bytesPerRow:width*4,from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0)
        guard let provider=CGDataProvider(data:Data(bytes) as CFData),let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else { throw RenderError.unavailable }
        return image
    }
    private func encode(descriptor:MTLRenderPassDescriptor,command:any MTLCommandBuffer,logicalSize:CGSize,pixelSize:CGSize)->Bool {
        guard let encoder=command.makeRenderCommandEncoder(descriptor:descriptor) else { return false }
        encoder.setRenderPipelineState(pipeline)
        var size=SIMD2<Float>(Float(logicalSize.width),Float(logicalSize.height))
        encoder.setVertexBytes(&size,length:MemoryLayout<SIMD2<Float>>.stride,index:1)
        let scale=pixelSize.width/logicalSize.width
        var clips=[Rect(0,0,Double(logicalSize.width),Double(logicalSize.height))]
        var roundedClips:[(Rect,Double)?]=[nil]
        func updateRoundedClips() {
            let active=roundedClips.compactMap { $0 }
            let values=active.flatMap { rect,radius in [SIMD4<Float>(Float(rect.x),Float(rect.y),Float(rect.width),Float(rect.height)),SIMD4<Float>(Float(radius),0,0,0)] }
            var count=UInt32(active.count)
            encoder.setFragmentBytes(values.isEmpty ? [SIMD4<Float>.zero]:values,length:max(1,values.count)*MemoryLayout<SIMD4<Float>>.stride,index:1)
            encoder.setFragmentBytes(&count,length:MemoryLayout<UInt32>.stride,index:2)
        }
        func pushClip(_ rect:Rect,radius:Double?) {
            let p=clips.last!,x=max(p.x,rect.x),y=max(p.y,rect.y)
            let clipped=Rect(x,y,max(0,min(p.x+p.width,rect.x+rect.width)-x),max(0,min(p.y+p.height,rect.y+rect.height)-y))
            clips.append(clipped)
            roundedClips.append(radius.map { (rect,min(max(0,$0),min(rect.width,rect.height)/2)) })
            updateRoundedClips()
        }
        func scissor(_ rect: Rect) {
            let x=max(0,Int(rect.x*scale)), y=max(0,Int(rect.y*scale))
            let w=min(Int(pixelSize.width)-x,max(0,Int(rect.width*scale)))
            let h=min(Int(pixelSize.height)-y,max(0,Int(rect.height*scale)))
            encoder.setScissorRect(MTLScissorRect(x:x,y:y,width:max(0,w),height:max(0,h)))
        }
        updateRoundedClips(); scissor(clips[0])
        for draw in frame.commands {
            switch draw {
            case .clip(let rect):pushClip(rect,radius:nil); scissor(clips.last!)
            case .clipRounded(let rect,let radius):pushClip(rect,radius:appearance.rounded ? radius:0); scissor(clips.last!)
            case .unclip:
                if clips.count>1 { clips.removeLast(); roundedClips.removeLast(); updateRoundedClips() }
                scissor(clips.last!)
            case .fill(let rect,let color): quad(rect,ink:color,texture:white,encoder:encoder)
            case .ellipse(let rect,let color): ellipse(rect,ink:color,encoder:encoder)
            case .rounded(let rect,let radius,let color):
                if appearance.rounded { rounded(rect,radius:radius,ink:color,encoder:encoder) }
                else { quad(rect,ink:color,texture:white,encoder:encoder) }
            case .roundedStroke(let rect,let radius,let width,let ink):
                roundedStroke(rect,radius:radius,width:width,ink:ink,encoder:encoder)
            case .line(let x1,let y1,let x2,let y2,let thickness,let ink):
                stroke(x1,y1,x2,y2,width:thickness,ink:ink,encoder:encoder)
            case .text(let rect,let text,let size,let color,let mono), .rightText(let rect,let text,let size,let color,let mono):
                guard !text.isEmpty, let texture=textTexture(text,size:size,mono:mono,scale:scale,maxWidth:rect.width) else { continue }
                let saved=clips.last!; let x=max(saved.x,rect.x), y=max(saved.y,rect.y)
                let clip=Rect(x,y,max(0,min(saved.x+saved.width,rect.x+rect.width)-x),max(0,min(saved.y+saved.height,rect.y+rect.height)-y))
                scissor(clip)
                let rightAligned:Bool
                if case .rightText = draw { rightAligned=true } else { rightAligned=false }
                let textX=rightAligned ? rect.x+rect.width-Double(texture.width)/scale:rect.x
                quad(Rect(textX,rect.y,Double(texture.width)/scale,Double(texture.height)/scale),ink:color,texture:texture,encoder:encoder)
                scissor(saved)
            case .wordmark(let rect,let value,let ink):
                if let texture=textTexture(runs:[StyledTextRun(value,Ink(1,1,1))],size:24,mono:false,scale:scale,maxWidth:rect.width,fontName:"HelveticaNeue-Medium",tracking:0.2) {
                    quad(Rect(rect.x,rect.y,Double(texture.width)/scale,Double(texture.height)/scale),ink:ink,texture:texture,encoder:encoder)
                }
            case .centerText(let rect,let value,let size,let ink,let mono):
                if let texture=textTexture(value,size:size,mono:mono,scale:scale,maxWidth:rect.width) {
                    let width=Double(texture.width)/scale,height=Double(texture.height)/scale
                    quad(Rect(rect.x+(rect.width-width)/2,rect.y+(rect.height-height)/2,width,height),ink:ink,texture:texture,encoder:encoder)
                }
            case .styledText(let rect,let runs,let size,let mono):
                guard rect.width>0,!runs.isEmpty,let texture=textTexture(runs:runs,size:size,mono:mono,scale:scale) else { continue }
                let saved=clips.last!,x=max(saved.x,rect.x),y=max(saved.y,rect.y)
                scissor(Rect(x,y,max(0,min(saved.x+saved.width,rect.x+rect.width)-x),max(0,min(saved.y+saved.height,rect.y+rect.height)-y)))
                quad(Rect(rect.x,rect.y,Double(texture.width)/scale,Double(texture.height)/scale),ink:Ink(1,1,1),texture:texture,encoder:encoder)
                scissor(saved)
            case .image(let rect,let path):
                if let texture=imageTexture(path) {
                    let ratio=min(rect.width/Double(texture.width),rect.height/Double(texture.height))
                    let w=Double(texture.width)*ratio,h=Double(texture.height)*ratio
                    quad(Rect(rect.x+(rect.width-w)/2,rect.y+(rect.height-h)/2,w,h),ink:Ink(1,1,1),texture:texture,encoder:encoder)
                }
            case .tintedImage(let rect,let path,let ink):
                if let texture=imageTexture(path) { quad(rect.fitting(aspectRatio:Double(texture.width)/Double(texture.height)),ink:ink,texture:texture,encoder:encoder) }
            case .imageGlow(let rect,let path,let radius,let ink):
                if rect.width>0,rect.height>0,radius>0,let texture=imageTexture(path) {
                    let fitted=rect.fitting(aspectRatio:Double(texture.width)/Double(texture.height))
                    var kernel=SIMD4<Float>(Float(radius/fitted.width),Float(radius/fitted.height),Float(radius/(4*fitted.width)),Float(radius/(4*fitted.height)))
                    encoder.setRenderPipelineState(glowPipeline)
                    encoder.setFragmentBytes(&kernel,length:MemoryLayout<SIMD4<Float>>.stride,index:0)
                    quad(fitted.inset(-radius),ink:ink,texture:texture,encoder:encoder)
                    encoder.setRenderPipelineState(pipeline)
                }
            case .icon(let rect,let name,let ink):
                if let texture=iconTexture(name,size:rect.width,scale:scale) { quad(rect,ink:ink,texture:texture,encoder:encoder) }
            }
        }
        encoder.endEncoding(); return true
    }
    private func resolved(_ ink:Ink)->Ink {
        appearance.resolve(ink,reduceTransparency:reduceTransparency)
    }
    private func stroke(_ x1:Double,_ y1:Double,_ x2:Double,_ y2:Double,width:Double,ink:Ink,encoder:any MTLRenderCommandEncoder) {
        let length=hypot(x2-x1,y2-y1)
        guard length>0 else { return }
        let dx = -(y2-y1)/length*width/2, dy = (x2-x1)/length*width/2
        let color=resolved(ink),c=SIMD4<Float>(Float(color.r*color.a),Float(color.g*color.a),Float(color.b*color.a),Float(color.a))
        func vertex(_ x:Double,_ y:Double)->Vertex { Vertex(position:SIMD2(Float(x),Float(y)),uv:.zero,color:c) }
        let a=vertex(x1+dx,y1+dy),b=vertex(x2+dx,y2+dy),d=vertex(x1-dx,y1-dy),e=vertex(x2-dx,y2-dy)
        let vertices=[a,b,d,b,e,d]
        encoder.setVertexBytes(vertices,length:MemoryLayout<Vertex>.stride*vertices.count,index:0)
        encoder.setFragmentTexture(white,index:0); encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6)
    }
    private func quad(_ r: Rect, ink: Ink, texture: any MTLTexture, encoder: any MTLRenderCommandEncoder) {
        guard r.width>0,r.height>0 else { return }
        let ink=resolved(ink)
        let c=SIMD4<Float>(Float(ink.r*ink.a),Float(ink.g*ink.a),Float(ink.b*ink.a),Float(ink.a))
        let x=Float(r.x), y=Float(r.y), w=Float(r.width), h=Float(r.height)
        let vertices=[Vertex(position:SIMD2(x,y),uv:SIMD2(0,0),color:c),Vertex(position:SIMD2(x+w,y),uv:SIMD2(1,0),color:c),Vertex(position:SIMD2(x,y+h),uv:SIMD2(0,1),color:c),Vertex(position:SIMD2(x+w,y),uv:SIMD2(1,0),color:c),Vertex(position:SIMD2(x+w,y+h),uv:SIMD2(1,1),color:c),Vertex(position:SIMD2(x,y+h),uv:SIMD2(0,1),color:c)]
        encoder.setVertexBytes(vertices,length:MemoryLayout<Vertex>.stride*vertices.count,index:0)
        encoder.setFragmentTexture(texture,index:0); encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:6)
    }
    private func rounded(_ rect:Rect,radius:Double,ink:Ink,encoder:any MTLRenderCommandEncoder,strokeWidth:Double=0) {
        guard rect.width>0,rect.height>0 else { return }
        var bounds=SIMD4<Float>(Float(rect.x),Float(rect.y),Float(rect.width),Float(rect.height))
        var style=SIMD4<Float>(Float(min(radius,min(rect.width,rect.height)/2)),Float(strokeWidth),0,0)
        encoder.setRenderPipelineState(roundedPipeline)
        encoder.setFragmentBytes(&bounds,length:MemoryLayout<SIMD4<Float>>.stride,index:0)
        encoder.setFragmentBytes(&style,length:MemoryLayout<SIMD4<Float>>.stride,index:3)
        quad(rect,ink:ink,texture:white,encoder:encoder)
        encoder.setRenderPipelineState(pipeline)
    }
    private func roundedStroke(_ rect:Rect,radius:Double,width:Double,ink:Ink,encoder:any MTLRenderCommandEncoder) {
        rounded(rect,radius:appearance.rounded ? radius:0,ink:ink,encoder:encoder,strokeWidth:width)
    }
    private func ellipse(_ r:Rect,ink:Ink,encoder:any MTLRenderCommandEncoder) {
        let ink=resolved(ink)
        let c=SIMD4<Float>(Float(ink.r*ink.a),Float(ink.g*ink.a),Float(ink.b*ink.a),Float(ink.a))
        let center=SIMD2<Float>(Float(r.x+r.width/2),Float(r.y+r.height/2))
        var vertices:[Vertex]=[]
        for i in 0..<32 {
            let a=Double(i)*2*Double.pi/32,b=Double(i+1)*2*Double.pi/32
            vertices.append(Vertex(position:center,uv:SIMD2(0.5,0.5),color:c))
            vertices.append(Vertex(position:SIMD2(center.x+Float(cos(a)*r.width/2),center.y+Float(sin(a)*r.height/2)),uv:SIMD2(0.5,0.5),color:c))
            vertices.append(Vertex(position:SIMD2(center.x+Float(cos(b)*r.width/2),center.y+Float(sin(b)*r.height/2)),uv:SIMD2(0.5,0.5),color:c))
        }
        encoder.setVertexBytes(vertices,length:MemoryLayout<Vertex>.stride*vertices.count,index:0)
        encoder.setFragmentTexture(white,index:0); encoder.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:vertices.count)
    }
    private func textTexture(_ text: String, size: Double, mono: Bool, scale: Double,maxWidth:Double) -> (any MTLTexture)? {
        textTexture(runs:[StyledTextRun(text,Ink(1,1,1))],size:size,mono:mono,scale:scale,maxWidth:maxWidth)
    }
    private func textTexture(runs:[StyledTextRun],size:Double,mono:Bool,scale:Double,maxWidth:Double?=nil,fontName:String?=nil,tracking:Double=0)->(any MTLTexture)? {
        let colors=runs.map { resolved($0.ink) }
        let key="\(size)|\(mono)|\(fontName ?? "")|\(tracking)|\(scale)|\(maxWidth ?? 0)|"+zip(runs,colors).map { run,ink in "\(run.text.utf8.count):\(run.text):\(ink.r),\(ink.g),\(ink.b),\(ink.a)" }.joined(separator:"|")
        if let cached=textCache[key] { return cached }
        let font=CTFontCreateWithName((fontName ?? (mono ? "Menlo" : "HelveticaNeue")) as CFString,size*scale,nil)
        let attributed=NSMutableAttributedString(string:"")
        for (run,color) in zip(runs,colors) {
            attributed.append(NSAttributedString(string:run.text,attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font, .kern:tracking*scale,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String):CGColor(red:color.r,green:color.g,blue:color.b,alpha:color.a)]))
        }
        var line=CTLineCreateWithAttributedString(attributed)
        if let maxWidth,CTLineGetTypographicBounds(line,nil,nil,nil)>maxWidth*scale {
            let token=CTLineCreateWithAttributedString(NSAttributedString(string:"…",attributes:attributed.attributes(at:0,effectiveRange:nil)))
            line=CTLineCreateTruncatedLine(line,maxWidth*scale,.end,token) ?? token
        }
        var ascent:CGFloat=0,descent:CGFloat=0
        let width=min(8192,max(1,Int(ceil(CTLineGetTypographicBounds(line,&ascent,&descent,nil)))+2))
        let height=max(1,Int(ceil(size*scale*1.65)))
        guard let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.textPosition=CGPoint(x:0,y:CGFloat(height)-ascent-2*scale)
        CTLineDraw(line,context)
        guard let texture=upload(context) else { return nil }
        if textCache.count>900 { textCache.removeAll(keepingCapacity:true) }
        textCache[key]=texture; return texture
    }
    private func imageTexture(_ path: String) -> (any MTLTexture)? {
        if let cached=imageCache[path] { return cached }
        guard let image=NSImage(contentsOfFile:path)?.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return nil }
        let ratio=min(1,2048.0/Double(max(image.width,image.height)))
        let w=max(1,Int(Double(image.width)*ratio)),h=max(1,Int(Double(image.height)*ratio))
        guard let context=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
        guard let texture=upload(context) else { return nil }
        if imageCache.count>30 { imageCache.removeAll() }; imageCache[path]=texture; return texture
    }
    private func iconTexture(_ id:IconName,size:Double,scale:Double)->(any MTLTexture)? {
        let key="icon|\(id)|\(size)|\(scale)"
        if let texture=textCache[key] { return texture }
        let names:[IconName:String]=[.workspace:"square.stack.3d.up",.project:"folder.badge.gearshape",.machine:"laptopcomputer",.folder:"folder",.agent:"cpu",.conversation:"bubble.left.and.bubble.right",.message:"text.bubble",.process:"terminal",.artifact:"doc",.note:"doc.text",.send:"arrow.up",.stop:"stop.fill",.add:"plus",.close:"xmark",.chevronDown:"chevron.down",.chevronRight:"chevron.right",.chart:"chart.bar",.shield:"checkmark.shield",.hand:"hand.raised",.check:"checkmark",.microphone:"mic",.search:"magnifyingglass",.settings:"gearshape",.bell:"bell",.refresh:"arrow.counterclockwise"]
        guard let image=NSImage(systemSymbolName:names[id] ?? "square",accessibilityDescription:id.rawValue),
              let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil) else { return nil }
        let pixels=max(1,Int(ceil(size*scale)))
        guard let context=CGContext(data:nil,width:pixels,height:pixels,bitsPerComponent:8,bytesPerRow:pixels*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),let data=context.data else { return nil }
        let ratio=min(Double(pixels)/Double(cg.width),Double(pixels)/Double(cg.height))
        let w=Double(cg.width)*ratio,h=Double(cg.height)*ratio
        context.draw(cg,in:CGRect(x:(Double(pixels)-w)/2,y:(Double(pixels)-h)/2,width:w,height:h))
        let bytes=data.assumingMemoryBound(to:UInt8.self)
        for pixel in 0..<(pixels*pixels) {
            let alpha=bytes[pixel*4+3]
            bytes[pixel*4]=alpha; bytes[pixel*4+1]=alpha; bytes[pixel*4+2]=alpha
        }
        guard let texture=upload(context) else { return nil }
        textCache[key]=texture; return texture
    }
    private func upload(_ context: CGContext) -> (any MTLTexture)? {
        guard let data=context.data else { return nil }
        let descriptor=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:context.width,height:context.height,mipmapped:false)
        guard let texture=device.makeTexture(descriptor:descriptor) else { return nil }
        let row=context.bytesPerRow
        texture.replace(region:MTLRegionMake2D(0,0,context.width,context.height),mipmapLevel:0,withBytes:data,bytesPerRow:row)
        return texture
    }
    enum RenderError: Error { case unavailable }
}
