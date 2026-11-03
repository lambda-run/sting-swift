import Foundation
import StingProtocol

/// Explicit data and axes; never infers a metric from arbitrary resource children.
public struct Plot:Codable,Sendable {
    public var title:String?
    public var xLabel:String?
    public var yLabel:String?
    public var series:[Series]
    public struct Point:Codable,Sendable { public var x:Double; public var y:Double }
    public struct Series:Codable,Sendable {
        public enum Style:String,Codable,Sendable { case line,scatter,bar }
        public var name:String
        public var style:Style
        public var points:[Point]
    }
    public func validate() throws {
        guard series.count<=16,series.reduce(0,{$0+$1.points.count})<=20_000,
              series.flatMap(\.points).allSatisfy({$0.x.isFinite && $0.y.isFinite}) else { throw WorkspaceError.invalid("A plot supports up to 16 series and 20,000 finite points.") }
    }
    public func draw(in rect:Rect,into list:inout DisplayList) {
        list.commands.append(.clip(rect)); defer { list.commands.append(.unclip) }
        let points=series.flatMap(\.points)
        guard let minX=points.map(\.x).min(),let maxX=points.map(\.x).max(),let minY=points.map(\.y).min(),let maxY=points.map(\.y).max() else { return }
        let xmin=minX,xmax=max(minX+1,maxX),ymin=min(0,minY),ymax=max(0,max(maxY,ymin+1))
        let plot=Rect(rect.x+65,rect.y+48,max(1,rect.width-90),max(1,rect.height-110))
        if let title { list.text(title,rect.x+16,rect.y+12,rect.width-32,size:15) }
        if let xLabel { list.text(xLabel,plot.x,plot.y+plot.height+27,plot.width,size:11,ink:.muted) }
        if let yLabel { list.text(yLabel,rect.x+10,rect.y+30,rect.width-20,size:10,ink:.muted) }
        func x(_ value:Double)->Double { plot.x+(value-xmin)/(xmax-xmin)*plot.width }
        func y(_ value:Double)->Double { plot.y+plot.height-(value-ymin)/(ymax-ymin)*plot.height }
        for i in 0...4 {
            let value=ymin+(ymax-ymin)*Double(i)/4,py=y(value)
            list.commands.append(.line(plot.x,py,plot.x+plot.width,py,1,.line))
            list.text(MetricFormatting.decimal(value),rect.x+6,py-7,54,size:9,ink:.muted,mono:true)
            let vx=xmin+(xmax-xmin)*Double(i)/4
            list.text(MetricFormatting.decimal(vx),x(vx)-10,plot.y+plot.height+6,65,size:9,ink:.muted,mono:true)
        }
        let colors:[Ink]=[.accent,Ink(0.95,0.65,0.3),Ink(0.64,0.54,0.9),Ink(0.9,0.4,0.55)]
        for (i,series) in series.enumerated() {
            let color=colors[i%colors.count]
            list.text(series.name,rect.x+16+Double(i)*140,rect.y+rect.height-20,135,size:10,ink:color)
            let ordered=series.points.sorted { $0.x<$1.x }
            for (j,point) in ordered.enumerated() {
                let px=x(point.x),py=y(point.y)
                switch series.style {
                case .scatter: list.commands.append(.ellipse(Rect(px-3,py-3,6,6),color))
                case .bar:
                    let width=max(1,min(32,plot.width/Double(max(1,ordered.count))*0.65))
                    list.fill(Rect(px-width/2,min(py,y(0)),width,abs(y(0)-py)),color)
                case .line:
                    if j>0 { let last=ordered[j-1]; list.commands.append(.line(x(last.x),y(last.y),px,py,2,color)) }
                }
            }
        }
    }
}
