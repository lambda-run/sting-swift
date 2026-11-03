import AppKit
import StingProtocol

@MainActor
final class HexEditor {
    var document:BinaryDocument
    var bytes:Data
    let paneID:String
    var selection=0 { didSet { highNibble=true } }
    private var highNibble=true
    private var history:[(Int,UInt8)]=[]
    func undo() { if let (offset,value)=history.popLast() { bytes[offset]=value; selection=offset; highNibble=true } }
    init(document:BinaryDocument,paneID:String) { self.document=document; self.bytes=document.bytes; self.paneID=paneID }
    var isDirty:Bool { bytes != document.bytes }
    func key(_ event:NSEvent,columns:Int=16)->Bool {
        guard !bytes.isEmpty else { return true }
        switch event.keyCode {
        case 123: selection=max(0,selection-1); highNibble=true
        case 124: selection=min(bytes.count-1,selection+1); highNibble=true
        case 125: selection=min(bytes.count-1,selection+columns); highNibble=true
        case 126: selection=max(0,selection-columns); highNibble=true
        default:
            guard document.isComplete,let text=event.charactersIgnoringModifiers?.lowercased(),text.count==1,let nibble=UInt8(text,radix:16) else { return false }
            history.append((selection,bytes[selection])); if history.count>4096 { history.removeFirst() }
            bytes[selection]=highNibble ? (nibble<<4)|(bytes[selection]&15):(bytes[selection]&240)|nibble
            highNibble.toggle()
            if highNibble { selection=min(bytes.count-1,selection+1) }
        }
        return true
    }
}
