import Foundation
import StingProtocol

/// Semantic inverses retain only affected resources, never an entire stale workspace snapshot.
/// Applying undo cannot overwrite live metrics or unrelated model output.
enum WorkspaceUndo:Sendable {
    case created(String)
    case renamed(String,String)
    case moved(String,String?)
    case movedMany([(String,String?)])
    case removed([ResourceNode],[TrashedItem],positions:[String:Int])
    case binary(BinaryDocument,Data)
    case document(EditableDocument,String)
}

extension WorkspaceUndo {
    var retainedBytes:Int {
        switch self {
        case .created(let id):id.utf8.count
        case .renamed(let id,let name):id.utf8.count+name.utf8.count
        case .moved(let id,let parent):id.utf8.count+(parent?.utf8.count ?? 0)
        case .movedMany(let parents):parents.reduce(0) { $0+$1.0.utf8.count+($1.1?.utf8.count ?? 0) }
        case .removed(let nodes,_,_):nodes.reduce(0) { $0+$1.content.text.utf8.count+$1.output.utf8.count+256 }
        case .document(let document,let text):document.originalText.utf8.count+text.utf8.count
        case .binary(let document,let data):document.bytes.count+data.count
        }
    }
}
