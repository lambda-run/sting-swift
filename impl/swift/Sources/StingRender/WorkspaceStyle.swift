import Foundation
import StingProtocol

/// Shared dimensions keep rendered controls, hit areas and native editors aligned.
public enum WorkspaceStyle {
    public static let footerHeight=32.0
    public static let sidebarWidth=192.0
    public static let rowHeight=32.0
    public static let paneInset=4.0
    public static let paneRadius=12.0
    public static let paneHeaderHeight=36.0
    public static func metricCapacity(width:Double)->Int { max(1,min(MetricSlots.maximumSlots,Int(max(0,width)/96))) }
    public static func surface(_ frame:Rect)->Rect { frame.inset(paneInset) }
    public static func content(_ frame:Rect)->Rect {
        let surface=surface(frame)
        return Rect(surface.x,surface.y+paneHeaderHeight,surface.width,max(0,surface.height-paneHeaderHeight))
    }
}
