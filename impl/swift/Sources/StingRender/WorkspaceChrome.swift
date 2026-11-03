import Foundation

/// App-owned window controls and drag area share geometry with the workspace layout.
public enum WorkspaceChrome {
    public static let height=42.0
    public static func draw(width:Double,unreadCount:Int=0,attentionInk:Ink=Ink(0.45,0.8,1),into list:inout DisplayList) {
        list.fill(Rect(0,0,width,height),.panel)
        list.hits.append(HitRegion(Rect(0,0,width,height),"window.drag"))
        let search=Rect(max(90,width-108),7,96,28)
        list.commands.append(.rounded(search,8,.raised))
        list.commands.append(.icon(Rect(search.x+10,search.y+7,14,14),"search",.muted))
        list.text("⌘K",search.x+34,search.y+6,48,size:11,ink:.muted)
        list.hits.append(HitRegion(search,"palette"))
        let notifications=Rect(max(90,width-170),7,52,28)
        list.commands.append(.icon(Rect(notifications.x+7,notifications.y+7,14,14),"bell",unreadCount>0 ? attentionInk:.muted))
        if unreadCount>0 { list.text(String(unreadCount),notifications.x+27,notifications.y+7,24,size:10,ink:attentionInk) }
        list.hits.append(HitRegion(notifications,"notifications"))
        let buttons:[(String,Ink)]=[("window.close",Ink.hex(0xff6058)),("window.minimize",Ink.hex(0xffbd2e)),("window.zoom",Ink.hex(0x28c840))]
        for (index,item) in buttons.enumerated() {
            let x=16+Double(index)*22,y=15.0
            list.commands.append(.ellipse(Rect(x,y,12,12),item.1))
            let symbol=Ink(0.08,0.1,0.1,0.7)
            if index==0 {
                list.commands.append(.line(x+3.5,y+3.5,x+8.5,y+8.5,1,symbol))
                list.commands.append(.line(x+8.5,y+3.5,x+3.5,y+8.5,1,symbol))
            } else if index==1 { list.commands.append(.line(x+3,y+6,x+9,y+6,1,symbol)) }
            else {
                list.commands.append(.line(x+3,y+8.5,x+8.5,y+3,1,symbol))
                list.commands.append(.line(x+5.5,y+3,x+8.5,y+3,1,symbol))
                list.commands.append(.line(x+8.5,y+3,x+8.5,y+6,1,symbol))
            }
            list.hits.append(HitRegion(Rect(x-4,y-6,20,24),item.0))
        }
    }
}
