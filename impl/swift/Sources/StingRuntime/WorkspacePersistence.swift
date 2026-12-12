import Foundation
import StingProtocol
import StingProviders

struct PersistenceReceipt: Sendable {
    var archived: [TrashedItem] = []
    var error: String?
}

protocol WorkspaceStorage: Sendable {
    func write(_ snapshot: WorkspaceSnapshot, journal: WorkspaceJournal) async -> PersistenceReceipt
}

private struct DiskWorkspaceStorage: WorkspaceStorage {
    private enum Path { static let conversations = "conversations" }
    let file: URL
    let io: FileIO
    func write(_ snapshot: WorkspaceSnapshot, journal: WorkspaceJournal) async -> PersistenceReceipt {
        do {
            return try await io.run {
                try WorkspaceCheckpoint(snapshot: snapshot, journal: journal).write(to: file)
                // This barrier only records intent. Export the settled workspace
                // after the file operation, once its actual result is known.
                if journal.pending != nil { return PersistenceReceipt() }
                var archived: [TrashedItem] = []
                do {
                    try ConversationFolders(
                        directory: file.deletingLastPathComponent().appendingPathComponent(
                            Path.conversations)
                    ).write(snapshot, trashed: &archived)
                    return PersistenceReceipt(archived: archived)
                } catch {
                    return PersistenceReceipt(archived: archived, error: error.localizedDescription)
                }
            }
        } catch { return PersistenceReceipt(error: error.localizedDescription) }
    }
}

/// Serial durable commits. Routine updates may coalesce while I/O is in flight;
/// a user mutation is an ordering barrier and receives its own archive receipt.
actor WorkspacePersistence {
    private struct Job {
        let snapshot: WorkspaceSnapshot
        let journal: WorkspaceJournal
        let barrier: Bool
        let completion: CheckedContinuation<PersistenceReceipt, Never>
    }
    private let storage: any WorkspaceStorage
    private var pending: [Job] = []
    private var writing = false
    private var completedRevision = -1
    private var attemptedRevision = -1
    private var lastReceipt = PersistenceReceipt()

    init(file: URL, io: FileIO = FileIO(label: "sting.workspace.persistence")) {
        storage = DiskWorkspaceStorage(file: file, io: io)
    }
    init(storage: any WorkspaceStorage) { self.storage = storage }

    func commit(_ snapshot: WorkspaceSnapshot, journal: WorkspaceJournal = WorkspaceJournal(), barrier: Bool) async -> PersistenceReceipt {
        await withCheckedContinuation { completion in
            pending.append(Job(snapshot: snapshot, journal: journal, barrier: barrier, completion: completion))
            guard !writing else { return }
            writing = true
            Task { await drain() }
        }
    }

    private func drain() async {
        while !pending.isEmpty {
            var batch = [pending.removeFirst()]
            if !batch[0].barrier {
                while pending.first?.barrier == false { batch.append(pending.removeFirst()) }
            }
            let newest = batch.max(by: { $0.snapshot.revision < $1.snapshot.revision })!
            if newest.snapshot.revision >= attemptedRevision,
                newest.snapshot.revision > completedRevision
            {
                attemptedRevision = newest.snapshot.revision
                lastReceipt = await storage.write(newest.snapshot, journal: newest.journal)
                // Failed writes remain retryable, even at the same revision.
                if lastReceipt.error == nil { completedRevision = newest.snapshot.revision }
            } else {
                lastReceipt = PersistenceReceipt(error: lastReceipt.error)
            }
            for job in batch { job.completion.resume(returning: lastReceipt) }
        }
        writing = false
    }
}

/// User graph mutations stay ordered across file-I/O suspension points. Reads,
/// metrics and streamed output remain free to progress while a mutation waits.
actor MutationGate {
    private var occupied = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func acquire() async {
        if !occupied {
            occupied = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        if waiters.isEmpty { occupied = false } else { waiters.removeFirst().resume() }
    }
}
