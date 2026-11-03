import Foundation
import StingProtocol

public struct ModelControls:Sendable {
    public var efforts:[ReasoningEffort]
    public var speeds:[InferenceSpeed]
    public var options:InferenceOptions
    public init(efforts:[ReasoningEffort],speeds:[InferenceSpeed],options:InferenceOptions) {
        self.efforts=efforts; self.speeds=speeds; self.options=options
    }
    public var height:Double { 58+(efforts.isEmpty ? 0:64)+(speeds.isEmpty ? 0:64) }
    public func draw(width:Double,into list:inout DisplayList) {
        var y=42.0
        if !efforts.isEmpty {
            drawSlider(title:"Thinking",values:["Auto"]+efforts.map(\.title),index:options.effort.flatMap { efforts.firstIndex(of:$0).map{$0+1} } ?? 0,
                       action:.effort,y:y,width:width,into:&list); y+=64
        }
        if !speeds.isEmpty {
            drawSlider(title:"Speed",values:["Auto"]+speeds.map(\.title),index:options.speed.flatMap { speeds.firstIndex(of:$0).map{$0+1} } ?? 0,
                       action:.speed,y:y,width:width,into:&list)
        }
        list.text(options.speed == .fast ? "Fast processing uses a higher usage rate":"Choose a model",20,height-17,width-40,size:10,ink:.muted)
        list.commands.append(.line(16,height,width-16,height,0.5,.line))
    }
    private func drawSlider(title:String,values:[String],index:Int,action:HitAction,y:Double,width:Double,into list:inout DisplayList) {
        list.text(title,20,y,width/2,size:11,ink:.muted)
        list.commands.append(.rightText(Rect(width/2,y,width/2-20,20),values[index],12,.accent,false))
        let start=30.0,end=width-30,step=(end-start)/Double(max(1,values.count-1)),cy=y+35
        list.commands.append(.rounded(Rect(start,cy-3,end-start,6),3,.raised))
        list.commands.append(.rounded(Rect(start,cy-3,Double(index)*step,6),3,.accent))
        for i in values.indices {
            let x=start+Double(i)*step
            list.commands.append(.ellipse(Rect(x-2,cy-2,4,4),.muted))
            let left=i==0 ? 16:x-step/2,right=i==values.count-1 ? width-16:x+step/2
            list.hits.append(.init(Rect(left,cy-14,right-left,28),action,String(i)))
        }
        let x=start+Double(index)*step
        list.commands.append(.ellipse(Rect(x-8,cy-8,16,16),.accent))
    }
}
