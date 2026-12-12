import Foundation
import Dispatch

/// Foundation file operations are blocking. Run them on a serial OS queue,
/// rather than occupying MainActor or a Swift cooperative-executor thread.
/// The owning actor still decides ordering, validation and commit semantics.
public struct FileIO: Sendable {
    private let queue: DispatchQueue
    public init(label: String) { queue = DispatchQueue(label: label, qos: .utility) }

    public func run<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value)
        async throws -> Value
    {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do { continuation.resume(returning: try operation()) } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
