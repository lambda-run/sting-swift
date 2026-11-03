import AppKit
import StingRender
import StingProtocol

@MainActor
final class TextPromptWindow:SurfaceWindowController,NSTextFieldDelegate {
    private let field=NSTextField()
    private let submit:(String)->Void
    init(title:String,initial:String,submit:@escaping (String)->Void) throws {
        self.submit=submit
        try super.init(title:title,width:480,height:180)
        textInput(field); field.stringValue=initial; field.delegate=self
    }
    required init?(coder:NSCoder) { fatalError() }
    override func showWindow(_ sender:Any?) { super.showWindow(sender); window?.makeFirstResponder(field); field.selectText(nil) }
    override func render(_ list:inout DisplayList,width:Double,height:Double) {
        list.fill(Rect(22,64,width-44,36),.raised); field.frame=NSRect(x:32,y:73,width:width-64,height:23)
        button(&list,Rect(width-226,height-55,94,34),"Cancel",.cancel)
        button(&list,Rect(width-120,height-55,98,34),"Apply",.apply,primary:true)
    }
    override func handle(_ hit:HitRegion) { if hit.action == .apply { finish() } else if hit.action == .cancel { close() } }
    func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector)->Bool {
        if command == #selector(NSResponder.insertNewline(_:)) { finish(); return true }
        if command == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        return false
    }
    private func finish() { let value=field.stringValue; close(); submit(value) }
}

@MainActor
final class NoticeWindow:SurfaceWindowController {
    private let message:String
    private let choices:[String]
    private let selected:(Int)->Void
    private let destructiveIndex:Int?
    private let confirmationKeys:ConfirmationKeys?
    private let removal:RemovalPrompt?
    private let preformatted:Bool
    private var scrollOffset=0.0
    init(title:String,message:String,choices:[String]=["Close"],destructiveIndex:Int?=nil,confirmationKeys:ConfirmationKeys?=nil,removal:RemovalPrompt?=nil,preformatted:Bool=false,selected:@escaping (Int)->Void={ _ in }) throws {
        self.message=message; self.choices=choices; self.selected=selected; self.destructiveIndex=destructiveIndex
        self.confirmationKeys=confirmationKeys; self.removal=removal; self.preformatted=preformatted
        try super.init(title:title,width:removal == nil ? (preformatted ? 760:560):460,height:removal == nil ? (preformatted ? 540:260):224)
        surface.keyAction={ [weak self] event in
            guard let self,let keys=self.confirmationKeys,
                  let choice=keys.choice(for:event.charactersIgnoringModifiers ?? "",modified:!event.modifierFlags.intersection([.command,.control,.option]).isEmpty) else { return false }
            self.choose(choice); return true
        }
    }
    required init?(coder:NSCoder) { fatalError() }
    override func showWindow(_ sender:Any?) { super.showWindow(sender); window?.makeFirstResponder(surface) }
    override func render(_ list:inout DisplayList,width:Double,height:Double) {
        if let removal {
            list.text(removal.itemTitle,24,62,width-48,size:16)
            list.text(removal.itemDetail,24,89,width-48,size:11,ink:.muted)
            MarkdownRenderer().draw(markdown:removal.consequence,in:Rect(6,103,width-12,58),into:&list)
            list.text("⌘Z to undo",24,height-44,100,size:10,ink:.muted)
        } else if preformatted {
            SourceTextRenderer().draw(text:wrappedReview(width:width),path:"action.json",in:Rect(12,52,width-24,height-118),scroll:scrollOffset,into:&list)
        } else { MarkdownRenderer().draw(markdown:message,in:Rect(7,52,width-14,height-118),into:&list) }
        let buttonWidth=removal == nil ? 130.0:144.0,step=buttonWidth+12
        for (i,choice) in choices.enumerated() {
            let rect=Rect(width-12-Double(choices.count-i)*step,height-55,buttonWidth,34)
            let destructive=destructiveIndex==i
            list.commands.append(.rounded(rect,8,destructive ? Ink(0.48,0.13,0.16):destructiveIndex==nil && i==0 ? .selected:.raised))
            let shortcut=confirmationKeys.flatMap { i==$0.affirmative ? $0.affirmativeKey:$0.negativeKey } ?? ""
            let ink:Ink=destructive ? Ink(1,0.94,0.94):destructiveIndex==nil && i==0 ? .accent:.text
            let label=Rect(rect.x+8,rect.y,rect.width-(shortcut.isEmpty ? 16:34),rect.height)
            list.commands.append(.centerText(label,choice,12,ink,false))
            if !shortcut.isEmpty {
                list.commands.append(.centerText(Rect(rect.x+rect.width-26,rect.y,20,rect.height),shortcut,10,destructive ? ink:.muted,true))
            }
            list.hits.append(HitRegion(rect,.choice,String(i)))
        }
    }
    private func wrappedReview(width:Double)->String {
        let columns=max(24,Int((width-110)/7.5))
        return message.components(separatedBy:"\n").flatMap { line -> [String] in
            if line.isEmpty { return [""] }
            var remaining=line[...],rows:[String]=[]
            while !remaining.isEmpty { let end=remaining.index(remaining.startIndex,offsetBy:columns,limitedBy:remaining.endIndex) ?? remaining.endIndex; rows.append(String(remaining[..<end])); remaining=remaining[end...] }
            return rows
        }.joined(separator:"\n")
    }
    override func scroll(_ delta:Double) { scrollOffset=max(0,scrollOffset+delta); invalidate() }
    private func choose(_ index:Int) { guard choices.indices.contains(index) else { return }; selected(index); close() }
    override func handle(_ hit:HitRegion) { if hit.action == .choice,let index=Int(hit.value) { choose(index) } }
}
