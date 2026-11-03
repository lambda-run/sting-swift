import Foundation

public enum VoiceOverlayState:Sendable {
    case listening([Float])
    case working(String)
    case message(String)
    case permission
    case inputProblem(String,String)
    public var size:Rect {
        switch self {
        case .permission:return Rect(0,0,360,108)
        case .inputProblem:return Rect(0,0,320,88)
        default:return Rect(0,0,300,52)
        }
    }
}

public struct VoiceOverlayLayout:Sendable {
    public init() {}
    public func draw(_ state:VoiceOverlayState)->DisplayList {
        let size=state.size,w=size.width
        var list=DisplayList(width:w,height:size.height)
        list.fill(size,.panel)
        list.commands.append(.icon(Rect(13,17,16,18),"microphone",.accent))
        switch state {
        case .listening(let levels):
            list.text("Listening",38,10,92,size:11)
            list.text("Release to transcribe",38,29,114,size:8,ink:.muted)
            let values=Array(levels.suffix(20)),step=5.0,start=158.0
            for i in 0..<20 {
                let index=i-(20-values.count)
                let value=index>=0 && values[index].isFinite ? max(0,min(1,Double(values[index]))):0
                let height=max(2,value*28)
                list.commands.append(.rounded(Rect(start+Double(i)*step,26-height/2,2.5,height),1.25,.accent))
            }
        case .working(let title),.message(let title):list.text(title,38,18,w-76,size:11)
        case .permission:
            list.text("Microphone permission needed",38,12,w-76,size:11)
            list.text("Allow access to use local dictation.",38,33,w-55,size:10,ink:.muted)
            button("Request Access","microphone.request",Rect(16,62,152,30),into:&list)
            button("Open Settings","microphone.settings",Rect(180,62,164,30),into:&list)
        case .inputProblem(let title,let detail):
            list.text(title,38,10,w-76,size:11)
            list.text(detail,38,31,w-50,size:10,ink:.muted)
            let action=Rect(38,51,118,30)
            list.text("Input settings",action.x,action.y+9,94,size:10,ink:.accent)
            list.commands.append(.icon(Rect(action.x+95,action.y+11,8,8),"chevronRight",.accent))
            list.hits.append(HitRegion(action,"microphone.input"))
        }
        list.commands.append(.icon(Rect(w-24,19,12,12),"close",.muted))
        list.hits.append(HitRegion(Rect(w-36,0,36,48),"cancel"))
        return list
    }
    private func button(_ title:String,_ action:String,_ rect:Rect,into list:inout DisplayList) {
        list.commands.append(.rounded(rect,7,.selected))
        list.text(title,rect.x+12,rect.y+7,rect.width-24,size:10,ink:.accent)
        list.hits.append(HitRegion(rect,action))
    }
}
