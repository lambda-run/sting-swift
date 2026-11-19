import Foundation
import StingProtocol
#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// Descriptor-relative atomic replacement. Temporary contents remain private;
/// callers choose the final permissions immediately before the rename.
public enum AtomicFileWriter {
    public static func writePreservingMode(_ data: Data, to url: URL) throws {
        let parent = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard parent >= 0 else { throw failure() }
        defer { _ = close(parent) }
        var info = stat()
        guard fstatat(parent, url.lastPathComponent, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw failure()
        }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else {
            throw WorkspaceError.invalid("Only ordinary files can be replaced atomically.")
        }
        try replace(
            data, in: parent, name: url.lastPathComponent, permissions: info.st_mode & 0o777)
    }
    static func replace(_ data: Data, in parent: Int32, name: String, permissions: mode_t) throws {
        let temporary = ".sting-" + UUID().uuidString + ".tmp"
        let descriptor = openat(
            parent, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else { throw failure() }
        defer {
            _ = close(descriptor)
            _ = unlinkat(parent, temporary, 0)
        }
        try data.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                #if canImport(Darwin)
                    let count = Darwin.write(
                        descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                #elseif canImport(Glibc)
                    let count = Glibc.write(
                        descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                #else
                    let count = Musl.write(
                        descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                #endif
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw failure() }
                offset += count
            }
        }
        guard fchmod(descriptor, permissions) == 0 else { throw failure() }
        guard fsync(descriptor) == 0, renameat(parent, temporary, parent, name) == 0 else {
            throw failure()
        }
    }
    private static func failure() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
