import Foundation
import StingProtocol

struct TrashedItem: Codable, Sendable {
    let original: URL
    let trashed: URL
}
enum LocalTrash {
    static func moveAll(_ sources: [URL], moveItem: (URL) throws -> TrashedItem = move) throws
        -> [TrashedItem]
    {
        let fm = FileManager.default
        var existing: [URL] = []
        // Check the whole batch before moving anything. A denied read is not a missing file.
        for source in sources {
            do {
                _ = try fm.attributesOfItem(atPath: source.path)
                existing.append(source)
            } catch {
                let code = (error as NSError)
                if code.domain == NSCocoaErrorDomain && code.code == NSFileReadNoSuchFileError {
                    continue
                }
                if WorkspaceError.isFileAccessDenied(error) {
                    throw WorkspaceError.filePathAccessDenied(path: source.path, detail: error.localizedDescription)
                }
                throw error
            }
        }
        var moved: [TrashedItem] = []
        do {
            for source in existing {
                do { moved.append(try moveItem(source)) } catch {
                    if WorkspaceError.isFileAccessDenied(error) {
                        throw WorkspaceError.filePathAccessDenied(path: source.path, detail: error.localizedDescription)
                    }
                    throw error
                }
            }
            return moved
        } catch {
            do { try restore(moved) } catch let rollback {
                throw WorkspaceError.trashRollbackFailed(paths: moved.map { $0.original.path }.joined(separator:", "), detail: rollback.localizedDescription)
            }
            throw error
        }
    }
    static func move(_ source: URL) throws -> TrashedItem {
        #if os(macOS)
            var destination: NSURL?
            try FileManager.default.trashItem(at: source, resultingItemURL: &destination)
            guard let destination else {
                throw WorkspaceError.trashLocationMissing
            }
            return TrashedItem(original: source, trashed: destination as URL)
        #else
            throw WorkspaceError.systemTrashUnavailable
        #endif
    }
    static func restore(_ items: [TrashedItem]) throws {
        let fm = FileManager.default
        for item in items {
            guard !fm.fileExists(atPath: item.original.path) else {
                throw WorkspaceError.trashRestoreConflict(item.original.path)
            }
            guard fm.fileExists(atPath: item.trashed.path) else {
                throw WorkspaceError.trashedItemMissing
            }
        }
        var restored: [TrashedItem] = []
        do {
            for item in items {
                try fm.createDirectory(
                    at: item.original.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try fm.moveItem(at: item.trashed, to: item.original)
                restored.append(item)
            }
        } catch {
            for item in restored.reversed() {
                try? fm.moveItem(at: item.original, to: item.trashed)
            }
            throw error
        }
    }
}
