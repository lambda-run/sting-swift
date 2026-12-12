import Foundation
@preconcurrency import Dispatch
#if canImport(Darwin)
import Darwin
#endif

/// Watches one browsed directory, without recursively indexing its contents.
public enum LocalDirectoryChanges {
    public static func events(at path: String) throws -> AsyncStream<Void> {
        #if canImport(Darwin)
        let descriptor = open(path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .delete, .rename, .revoke, .link],
                queue: .global(qos: .utility))
            source.setEventHandler { [weak source] in
                continuation.yield(())
                if let source, !source.data.intersection([.delete, .rename, .revoke]).isEmpty {
                    continuation.finish()
                }
            }
            source.setCancelHandler { close(descriptor) }
            continuation.onTermination = { _ in source.cancel() }
            source.resume()
        }
        #else
        // Dispatch filesystem sources are unavailable on Linux. Check only the
        // directory metadata, not every descendant or file body.
        return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task.detached {
                func signature() -> String {
                    let attributes = try? FileManager.default.attributesOfItem(atPath: path)
                    return "\(attributes?[.systemFileNumber] ?? ""):\(attributes?[.modificationDate] ?? "")"
                }
                var previous = signature()
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { break }
                    let current = signature()
                    if current != previous { continuation.yield(()); previous = current }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        #endif
    }
}
