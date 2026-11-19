import Foundation
import StingProtocol
import StingProviders

/// Portable documents beside the recovery snapshot. Owned by WorkspacePersistence.
/// External edits are detected, never silently overwritten or imported into live state.
struct ConversationFolders {
    let directory: URL
    private struct Entry: Codable {
        var path: String
        var digest: String
    }
    private struct Index: Codable {
        var version = 1
        var conversations: [String: Entry] = [:]
    }
    private func safeURL(_ path: String) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }),
            !path.hasPrefix("/")
        else {
            throw WorkspaceError.invalid("Invalid conversation folder path")
        }
        return directory.appendingPathComponent(path, isDirectory: true)
    }
    func write(_ snapshot: WorkspaceSnapshot) throws {
        var ignored: [TrashedItem] = []
        try write(snapshot, trashed: &ignored)
    }
    func write(_ snapshot: WorkspaceSnapshot, trashed: inout [TrashedItem]) throws {
        let index = WorkspaceIndex(snapshot)
        let roots = ConversationDocument.roots(in: snapshot, index: index), fm = FileManager.default
        let indexURL = directory.appendingPathComponent("index.json")
        let previous: Index
        try PrivateStorage.prepareDirectory(directory, tightenExisting: true)
        if let data = try PrivateStorage.readIfPresent(indexURL) {
            previous = try WireCodec.decoder().decode(Index.self, from: data)
        } else {
            previous = Index()
        }
        guard !roots.isEmpty || !previous.conversations.isEmpty else { return }
        var next = Index()
        struct Write {
            let file: URL
            let data: Data
            let oldFolder: URL?
            let messagesFile: URL
            let messages: Data
        }
        var writes: [Write] = []
        let encoder = WireCodec.encoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        for root in roots.sorted(by: {
            index.ancestors(of: $0.id).count < index.ancestors(of: $1.id).count
        }) {
            let document = ConversationDocument.make(
                root: root, snapshot: snapshot, index: index, roots: roots)
            let prior = previous.conversations[root.id]
            let slug = String(
                root.title.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }.prefix(40)
            ).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let identity = ContentDigest.sha256Hex(Data(root.id.utf8)).prefix(16)
            let component =
                prior?.path.split(separator: "/").last.map(String.init)
                ?? ((slug.isEmpty ? "chat" : slug) + "--" + identity)
            let parent = document.parentConversationID.flatMap { next.conversations[$0]?.path }
            let relative = parent.map { $0 + "/" + component } ?? component
            let folder = try safeURL(relative)
            let oldFolder = try prior.flatMap { $0.path != relative ? try safeURL($0.path) : nil }
            let existingFolder =
                oldFolder.flatMap { fm.fileExists(atPath: $0.path) ? $0 : nil } ?? folder
            let existingFile = existingFolder.appendingPathComponent("conversation.json")
            let file = folder.appendingPathComponent("conversation.json"),
                data = try encoder.encode(document)
            if let current = try PrivateStorage.readIfPresent(existingFile) {
                guard current == data || prior?.digest == ContentDigest.sha256Hex(current) else {
                    throw WorkspaceError.invalid(
                        "External edits found in \(existingFile.path). Saved workspace is intact; import or move this file before exporting again."
                    )
                }
            }
            let messagesFile = directory.deletingLastPathComponent()
                .appendingPathComponent("chats", isDirectory: true)
                .appendingPathComponent(
                    ConversationStorage.directoryName(for: root.id), isDirectory: true
                )
                .appendingPathComponent("msgs", isDirectory: true)
                .appendingPathComponent("messages.json")
            writes.append(
                Write(
                    file: file, data: data, oldFolder: oldFolder,
                    messagesFile: messagesFile, messages: try encoder.encode(document.messages)))
            next.conversations[root.id] = Entry(
                path: relative, digest: ContentDigest.sha256Hex(data))
        }
        // Validate all documents before any file is changed, so a conflict cannot partially export other chats.
        for write in writes {
            let folder = write.file.deletingLastPathComponent()
            if let old = write.oldFolder, fm.fileExists(atPath: old.path),
                !fm.fileExists(atPath: folder.path)
            {
                try PrivateStorage.prepareDirectory(
                    folder.deletingLastPathComponent(), tightenExisting: true)
                try fm.moveItem(at: old, to: folder)
            }
            try PrivateStorage.prepareDirectory(folder, tightenExisting: true)
            if try PrivateStorage.readIfPresent(write.file) != write.data {
                try PrivateStorage.write(write.data, to: write.file)
            }
            try PrivateStorage.prepareDirectory(write.messagesFile.deletingLastPathComponent())
            if try PrivateStorage.readIfPresent(write.messagesFile) != write.messages {
                try PrivateStorage.write(write.messages, to: write.messagesFile)
            }
        }
        // Removed chats leave the live hierarchy but remain recoverable in a dedicated trash folder.
        let removed = previous.conversations.filter { next.conversations[$0.key] == nil }
        for (id, entry) in removed.sorted(by: { $0.value.path.count < $1.value.path.count }) {
            let source = try safeURL(entry.path)
            if fm.fileExists(atPath: source.path) { trashed.append(try LocalTrash.move(source)) }
            let owned = directory.deletingLastPathComponent()
                .appendingPathComponent("chats", isDirectory: true)
                .appendingPathComponent(
                    ConversationStorage.directoryName(for: id), isDirectory: true)
            if fm.fileExists(atPath: owned.path) { trashed.append(try LocalTrash.move(owned)) }
        }
        try PrivateStorage.write(encoder.encode(next), to: indexURL)
    }
}
