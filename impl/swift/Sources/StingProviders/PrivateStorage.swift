import Foundation
import StingProtocol
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// Private daemon-owned state, not user document editing. Writes start with mode
/// 0600 and rename within an open directory so no temporary public copy exists.
public enum PrivateStorage {
    public static func protectIfPresent(_ url: URL) throws {
        let parent: Int32
        do { parent = try openDirectory(url.deletingLastPathComponent()) } catch let error
            as POSIXError where error.code == .ENOENT
        { return }
        defer { _ = close(parent) }
        if let descriptor = try openExisting(url.lastPathComponent, in: parent) {
            _ = close(descriptor)
        }
    }
    public static func prepareDirectory(_ url: URL, tightenExisting: Bool = false) throws {
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let descriptor = try openDirectory(url)
        defer { _ = close(descriptor) }
        if tightenExisting {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw failure() }
            guard info.st_uid == geteuid() else {
                throw WorkspaceError.invalid("State directory belongs to another account.")
            }
            guard fchmod(descriptor, 0o700) == 0 else { throw failure() }
        }
    }

    public static func readIfPresent(_ url: URL) throws -> Data? {
        let parent: Int32
        do { parent = try openDirectory(url.deletingLastPathComponent()) } catch let error
            as POSIXError where error.code == .ENOENT
        { return nil }
        defer { _ = close(parent) }
        guard let descriptor = try openExisting(url.lastPathComponent, in: parent) else {
            return nil
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        return try handle.readToEnd() ?? Data()
    }

    public static func write(_ data: Data, to url: URL) throws {
        try prepareDirectory(url.deletingLastPathComponent())
        let parent = try openDirectory(url.deletingLastPathComponent())
        defer { _ = close(parent) }
        if let existing = try openExisting(url.lastPathComponent, in: parent) {
            _ = close(existing)
        }
        try AtomicFileWriter.replace(
            data, in: parent, name: url.lastPathComponent, permissions: 0o600)
    }

    private static func openDirectory(_ url: URL) throws -> Int32 {
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw failure() }
        return descriptor
    }

    private static func openExisting(_ name: String, in directory: Int32) throws -> Int32? {
        let descriptor = openat(directory, name, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        if descriptor < 0, errno == ENOENT { return nil }
        guard descriptor >= 0 else { throw failure() }
        do {
            var info = stat()
            guard fstat(descriptor, &info) == 0 else { throw failure() }
            guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
                info.st_uid == geteuid(), info.st_nlink == 1
            else {
                throw WorkspaceError.invalid(
                    "Private state must be an ordinary, single-link file owned by this account.")
            }
            guard fchmod(descriptor, 0o600) == 0 else { throw failure() }
            return descriptor
        } catch {
            _ = close(descriptor)
            throw error
        }
    }

    private static func failure() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
