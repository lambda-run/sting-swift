import StingAppKit
import AppKit
import StingProtocol
import StingRender

@MainActor
final class HexEditor {
    var document: BinaryDocument
    var isSaving = false
    var queuedBytes: Data?
    var error: String?
    var saved = false
    var bytes: Data {
        didSet {
            if bytes != oldValue { saved = false }
            if !isDirty { error = nil }
        }
    }
    var status: UIEditorStatus {
        if isSaving { return .saving }
        if let error { return .failure(error) }
        if isDirty { return .modified }
        return saved ? .saved : .clean
    }
    var paneID: String
    private var selectedOffset = 0
    var selection: Int {
        get { selectedOffset }
        set {
            selectedOffset = min(max(0, newValue), max(0, bytes.count - 1))
            highNibble = true
        }
    }
    private var highNibble = true
    private var history: [(Int, UInt8)] = []
    private var future: [(Int, UInt8)] = []
    func redo() {
        guard let (offset, value) = future.popLast() else { return }
        history.append((offset, bytes[offset]))
        bytes[offset] = value
        selection = offset
    }
    func undo() {
        if let (offset, value) = history.popLast() {
            future.append((offset, bytes[offset]))
            bytes[offset] = value
            selection = offset
            highNibble = true
        }
    }
    init(document: BinaryDocument, paneID: String) {
        self.document = document
        self.bytes = document.bytes
        self.paneID = paneID
    }
    var isDirty: Bool { bytes != document.bytes }
    func key(_ event: NSEvent, columns: Int = 16) -> Bool {
        guard !bytes.isEmpty else { return true }
        if selectedOffset >= bytes.count { selection = bytes.count - 1 }
        switch event.keyCode {
        case 115: selection = 0
        case 119: selection = bytes.count - 1
        case 123:
            selection = max(0, selection - 1)
            highNibble = true
        case 124:
            selection = min(bytes.count - 1, selection + 1)
            highNibble = true
        case 125:
            selection = min(bytes.count - 1, selection + columns)
            highNibble = true
        case 126:
            selection = max(0, selection - columns)
            highNibble = true
        default:
            guard document.isComplete, let text = event.charactersIgnoringModifiers?.lowercased(),
                text.count == 1, let nibble = UInt8(text, radix: 16)
            else { return false }
            future.removeAll()
            history.append((selection, bytes[selection]))
            if history.count > 4096 { history.removeFirst() }
            bytes[selection] =
                highNibble
                ? (nibble << 4) | (bytes[selection] & 15) : (bytes[selection] & 240) | nibble
            highNibble.toggle()
            if highNibble { selection = min(bytes.count - 1, selection + 1) }
        }
        return true
    }
}
