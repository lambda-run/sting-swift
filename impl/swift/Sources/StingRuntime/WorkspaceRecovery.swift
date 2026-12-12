import Foundation
import StingProtocol
import StingProviders

/// The snapshot remains readable by older clients. Inverses are present only
/// in this private on-disk envelope, never in WorkspaceSnapshot on the wire.
struct WorkspaceCheckpoint: Encodable, Sendable {
    let snapshot: WorkspaceSnapshot
    let journal: WorkspaceJournal

    enum Key: String, CodingKey { case changeJournal }
    func encode(to encoder: Encoder) throws {
        try snapshot.encode(to: encoder)
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(journal, forKey: .changeJournal)
    }

    static func journal(from data: Data) throws -> WorkspaceJournal {
        struct Header: Decodable { let changeJournal: WorkspaceJournal? }
        return try WireCodec.decoder().decode(Header.self, from: data).changeJournal ?? WorkspaceJournal()
    }

    func write(to file: URL) throws {
        try PrivateStorage.write(WireCodec.encoder().encode(self), to: file)
    }
}

enum HistoryDirection: Codable, Sendable {
    case original
    case undo(UUID)
    case redo(UUID)
}

struct DiskIntent: Codable, Sendable {
    enum Effect: Codable, Sendable {
        case transfer([LocalFileChange], undo: Bool)
        case save(WorkspaceUndo, before: FileStamp?)
        case trash([String])
    }
    let effect: Effect
    let direction: HistoryDirection
    let origin: ActionContext.Origin
}

extension WorkspaceJournal {
    /// Move only the completed part across stacks. If a batch stops mid-way
    /// the original row remains available for the untouched subset.
    mutating func complete(_ action: WorkspaceUndo, direction: HistoryDirection,
                           state: WorkspaceSnapshot, origin: ActionContext.Origin = ChangeOrigin.current) {
        pending = nil
        switch direction {
        case .original:
            record(action, in: state, origin: origin)
            return
        case .undo(let id):
            guard let i = undo.firstIndex(where: { $0.info.id == id }) else { return }
            let opposite = Self.transition(&undo, index: i, action: action, state: state)
            redo.append(opposite)
            trim(keeping: opposite.info.id)
        case .redo(let id):
            guard let i = redo.lastIndex(where: { $0.info.id == id }) else { return }
            let opposite = Self.transition(&redo, index: i, action: action, state: state)
            undo.append(opposite)
            trim(keeping: opposite.info.id)
        }
    }

    private static func transition(_ stack: inout [JournalEntry], index: Int, action: WorkspaceUndo,
                                   state: WorkspaceSnapshot) -> JournalEntry {
        let entry = stack[index]
        if case .fileTransfer(let changes) = entry.action, case .fileTransfer(let completed) = action,
            completed.count < changes.count {
            let ids = Set(completed.map(\.id))
            let rest = WorkspaceUndo.fileTransfer(changes.filter { !ids.contains($0.id) })
            stack[index] = JournalEntry(info: rest.summary(in: state, origin: entry.info.origin), action: rest)
            return JournalEntry(info: action.summary(in: state, origin: entry.info.origin), action: action)
        }
        stack.remove(at: index)
        return JournalEntry(info: entry.info, action: action)
    }

    mutating func followReplacement(id: String, before: FileStamp?, after: FileStamp?) {
        guard let before, let after else { return }
        for i in undo.indices {
            guard case .fileTransfer(var changes) = undo[i].action,
                let j = changes.firstIndex(where: { !$0.copy && $0.id == id }),
                changes[j].stamp?.identifies(before) == true else { continue }
            changes[j].stamp = after
            undo[i].action = .fileTransfer(changes)
        }
        for i in redo.indices {
            guard case .fileTransfer(var changes) = redo[i].action,
                let j = changes.firstIndex(where: { !$0.copy && $0.id == id }),
                changes[j].sourceStamp == before else { continue }
            changes[j].sourceStamp = after
            redo[i].action = .fileTransfer(changes)
        }
    }

    /// Restart reconciliation never performs a second file operation. Only
    /// adopt verifiable completed writes, leaving ambiguous paths for review.
    mutating func recover(in state: inout WorkspaceSnapshot) {
        guard let pending else { return }
        self.pending = nil
        var unresolved: [String] = []
        var recovered = 0
        switch pending.effect {
        case .transfer(let changes, let undoing):
            var completed: [LocalFileChange] = []
            for var change in changes {
                let source = FileStamp.read(change.source.path)
                let destination = FileStamp.read(change.destination.path)
                if undoing {
                    if let destination, change.stamp == destination { continue }
                    guard destination == nil, Self.missing(change.destination.path),
                        change.copy || (source != nil && source == change.stamp) else {
                        unresolved.append(change.destination.path)
                        continue
                    }
                    if !change.copy { change.sourceStamp = source }
                } else {
                    if destination == nil, source == change.sourceStamp, source != nil { continue }
                    // Copying creates a fresh inode. A matching name or size alone
                    // must never authorize deleting a file on a later Undo.
                    guard !change.copy, let destination, change.sourceStamp == destination,
                        Self.missing(change.source.path) else {
                        unresolved.append(change.destination.path)
                        continue
                    }
                    change.stamp = destination
                }
                completed.append(change)
            }
            if !completed.isEmpty {
                LocalFileTransfer.record(completed, in: &state, undo: undoing)
                complete(.fileTransfer(completed), direction: pending.direction, state: state, origin: pending.origin)
                recovered = completed.count
            }
        case .save(let inverse, let before):
            let id: String, path: String, old: Data, new: Data
            let content: NodeContent
            switch inverse {
            case .document(let doc, let saved):
                guard let file = doc.path else { return }
                id = doc.resourceID
                path = file
                old = doc.encoding.encode(doc.originalText)
                new = doc.encoding.encode(saved)
                content = .textFile(path: path, body: saved)
            case .binary(let doc, let saved):
                id = doc.resourceID
                path = doc.path
                old = doc.bytes
                new = saved
                content = .artifact(path: path)
            default: return
            }
            guard let i = state.nodes.firstIndex(where: { $0.id == id && $0.content.diskPath == path }),
                let stamp = FileStamp.read(path), stamp.size <= max(old.count, new.count),
                let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                unresolved.append(path)
                break
            }
            if data == new {
                state.nodes[i].content = content
                state.nodes[i].textPreviewTruncated = nil
                state.nodes[i].binaryPreviewConfirmed = nil
                followReplacement(id: id, before: before, after: stamp)
                complete(inverse, direction: pending.direction, state: state, origin: pending.origin)
                recovered = 1
            } else if data != old { unresolved.append(path) }
        case .trash(let paths):
            // macOS chooses the final Trash URL. Never guess it by filename.
            unresolved = paths
        }
        if !unresolved.isEmpty {
            recoveryNotice = "Interrupted change. Check these paths and Trash before retrying: "
                + unresolved.joined(separator: ", ")
        } else if recovered > 0 {
            recoveryNotice = "Recovered \(recovered) file change(s) after an interruption. Review Workspace History."
        }
    }

    private static func missing(_ path: String) -> Bool {
        do { _ = try FileManager.default.attributesOfItem(atPath: path); return false }
        catch {
            let error = error as NSError
            return error.domain == NSCocoaErrorDomain &&
                [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code)
        }
    }
}
