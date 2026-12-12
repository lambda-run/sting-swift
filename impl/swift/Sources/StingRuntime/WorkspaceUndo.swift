import Foundation
import StingProtocol

enum ChangeOrigin {
    @TaskLocal static var current: ActionContext.Origin = .keyboard
}

struct PreviousParent: Codable, Sendable {
    let id: String
    let parent: String?
    init(_ id: String, _ parent: String?) { self.id = id; self.parent = parent }
}

/// Each stack holds the operation needed for the next transition, never a stale workspace.
enum WorkspaceUndo: Codable, Sendable {
    case created(String)
    case restoreCreation(String, [ResourceNode], [String: Int])
    case renamed(String, String)
    case moved(String, String?)
    case movedMany([PreviousParent])
    case fileTransfer([LocalFileChange])
    case removed([ResourceNode], [TrashedItem], positions: [String: Int], hiddenSSHHosts: Set<String>)
    case removeAgain([String], [String: FileStamp])
    case binary(BinaryDocument, Data)
    case document(EditableDocument, String)
    case messageEdited(ResourceNode, String)
    case messageDeleted(ResourceNode, Int, [String])
    case deleteAgain(String)
    case pin(String, ChatPin?, ChatPin?)

    var resourceIDs: Set<String> {
        switch self {
        case .created(let id), .renamed(let id, _), .moved(let id, _), .pin(let id, _, _), .deleteAgain(let id): [id]
        case .movedMany(let parents): Set(parents.map(\.id))
        case .fileTransfer(let changes): Set(changes.map(\.id))
        case .removed(let nodes, _, _, _), .restoreCreation(_, let nodes, _): Set(nodes.map(\.id))
        case .removeAgain(let ids, _): Set(ids)
        case .document(let document, _): [document.resourceID]
        case .binary(let document, _): [document.resourceID]
        case .messageEdited(let node, _), .messageDeleted(let node, _, _): [node.id]
        }
    }

    /// Also protect parents that a newer inverse needs to restore a moved child.
    var dependencies: Set<String> {
        switch self {
        case .moved(_, let parent): Set([parent].compactMap { $0 })
        case .movedMany(let parents): Set(parents.compactMap(\.parent))
        case .fileTransfer(let changes): Set(changes.compactMap(\.originalParent) + changes.map(\.folderID))
        case .removed(let nodes, _, _, _): Set(nodes.compactMap(\.parentID))
        case .messageDeleted(let node, _, let children): Set(children + [node.parentID].compactMap { $0 })
        default: []
        }
    }

    var retainedBytes: Int {
        switch self {
        case .created(let id), .deleteAgain(let id), .pin(let id, _, _): id.utf8.count + 64
        case .renamed(let id, let name): id.utf8.count + name.utf8.count
        case .moved(let id, let parent): id.utf8.count + (parent?.utf8.count ?? 0)
        case .movedMany(let parents): parents.count * 128
        case .fileTransfer(let changes):
            changes.reduce(0) { $0 + $1.source.path.utf8.count + $1.destination.path.utf8.count + 256 }
        case .removed(let nodes, _, _, _), .restoreCreation(_, let nodes, _):
            nodes.reduce(0) { $0 + $1.content.text.utf8.count + $1.output.utf8.count + 256 }
        case .removeAgain(let ids, let stamps): ids.count * 64 + stamps.count * 256
        case .document(let document, let text): document.originalText.utf8.count + text.utf8.count
        case .binary(let document, let data): document.bytes.count + data.count
        case .messageEdited(let node, let text): node.content.text.utf8.count + text.utf8.count + 256
        case .messageDeleted(let node, _, let children): node.content.text.utf8.count + children.count * 64 + 256
        }
    }

    func summary(in state: WorkspaceSnapshot, origin: ActionContext.Origin) -> WorkspaceChange {
        func name(_ id: String?) -> String { state.node(id)?.title ?? "Workspace" }
        func entry(_ title: String, _ detail: String = "") -> WorkspaceChange {
            WorkspaceChange(origin: origin, title: String(title.prefix(180)), detail: String(detail.prefix(512)))
        }
        switch self {
        case .created(let id): return entry("Created " + name(id), name(state.node(id)?.parentID))
        case .renamed(let id, let old): return entry("Renamed " + name(id), old + " → " + name(id))
        case .moved(let id, let parent):
            return entry("Moved " + name(id), name(parent) + " → " + name(state.node(id)?.parentID))
        case .movedMany(let items):
            if items.count == 1, let item = items.first {
                return WorkspaceUndo.moved(item.id, item.parent).summary(in: state, origin: origin)
            }
            return entry("Moved \(items.count) items", items.prefix(6).map { name($0.id) }.joined(separator: ", "))
        case .fileTransfer(let changes):
            guard let first = changes.first else { return entry("File transfer") }
            let what = changes.count == 1 ? first.source.lastPathComponent : "\(changes.count) items"
            return entry((first.copy ? "Copied " : "Moved ") + what,
                         changes.prefix(4).map { $0.source.path + " → " + $0.destination.path }.joined(separator: " · "))
        case .removed(let nodes, _, _, _):
            return entry(nodes.count == 1 ? "Removed " + nodes[0].title : "Removed \(nodes.count) items",
                         nodes.prefix(6).map(\.title).joined(separator: ", "))
        case .document(let doc, let text):
            return entry("Edited " + name(doc.resourceID), (doc.path ?? "Note") + " · \(doc.originalText.utf8.count) → \(text.utf8.count) bytes")
        case .binary(let doc, _): return entry("Edited bytes in " + name(doc.resourceID), doc.path)
        case .messageEdited(let node, _): return entry("Edited message", node.title)
        case .messageDeleted(let node, _, _): return entry("Deleted message", node.title)
        case .pin(let id, _, let next): return entry((next?.isPinned == true ? "Pinned " : "Unpinned ") + name(id))
        case .restoreCreation, .removeAgain, .deleteAgain: return entry("Restored change")
        }
    }
}

struct JournalEntry: Codable, Sendable {
    var info: WorkspaceChange
    var action: WorkspaceUndo
}

struct WorkspaceJournal: Codable, Sendable {
    var undo: [JournalEntry] = []
    var redo: [JournalEntry] = []
    var pending: DiskIntent?
    var recoveryNotice: String?

    var summaries: [WorkspaceChange] {
        let next = redo.last?.info.id
        let reversed = redo.map { entry in
            var row = entry.info
            row.undone = true
            row.canRedo = row.id == next
            return row
        }
        return (undo.map(\.info) + reversed).sorted { $0.date > $1.date }
    }

    mutating func record(_ action: WorkspaceUndo, in state: WorkspaceSnapshot,
                         origin: ActionContext.Origin = ChangeOrigin.current) {
        redo.removeAll()
        let info = action.summary(in: state, origin: origin)
        undo.append(JournalEntry(info: info, action: action))
        trim(keeping: info.id)
    }

    mutating func trim(keeping id: UUID) {
        var bytes = (undo + redo).reduce(0) { $0 + $1.action.retainedBytes }
        while undo.count + redo.count > 1 && (undo.count + redo.count > 100 || bytes > 32 * 1024 * 1024) {
            // An undo can expand a small creation marker into a whole subtree.
            // Never discard the only route back from the just-applied change.
            let evicted = !undo.isEmpty && undo.first?.info.id != id ? undo.removeFirst() : redo.removeFirst()
            bytes -= evicted.action.retainedBytes
        }
    }

    func undoIndex(for command: WorkspaceCommand, in state: WorkspaceSnapshot) throws -> Int {
        let i: Int
        switch command {
        case .undoResource(let id):
            guard state.node(id) != nil, let found = undo.lastIndex(where: { $0.action.resourceIDs.contains(id) })
            else { throw WorkspaceError.resourceUndoUnavailable }
            i = found
        case .undoChange(let id):
            guard let found = undo.firstIndex(where: { $0.info.id == id }) else { throw WorkspaceError.undoUnavailable }
            i = found
        default:
            guard let last = undo.indices.last else { throw WorkspaceError.undoUnavailable }
            return last
        }
        let change = undo[i].action
        var affected = change.resourceIDs
        if case .created(let id) = change { affected.formUnion(state.descendants(of: id)) }
        for newer in undo.dropFirst(i + 1) {
            guard newer.action.resourceIDs.isDisjoint(with: affected.union(change.dependencies)),
                  newer.action.dependencies.isDisjoint(with: affected)
            else { throw WorkspaceError.newerChangeMustBeUndone }
        }
        return i
    }
}
