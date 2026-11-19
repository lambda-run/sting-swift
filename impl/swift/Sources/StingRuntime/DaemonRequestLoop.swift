import Foundation
import StingProtocol

/// Requests retain their IDs and can finish independently while the engine is suspended on I/O.
public struct DaemonRequestLoop: Sendable {
    private static let maximumInFlight = 32
    private static let undecodableRequestID = "unknown"
    private let session: DaemonSession

    public init(session: DaemonSession) { self.session = session }

    public func run<Lines: AsyncSequence>(
        lines: Lines,
        connectionFailed: @escaping @Sendable () -> Void = {},
        reply: @escaping @Sendable (WireReply) async throws -> Void
    ) async throws where Lines.Element == String {
        try await withThrowingTaskGroup(of: Void.self) { group in
            var inFlight = 0
            for try await line in lines {
                if inFlight == Self.maximumInFlight {
                    try await group.next()
                    inFlight -= 1
                }
                group.addTask {
                    let response: WireReply
                    do {
                        let request = try WireCodec.decoder().decode(
                            WireRequest.self, from: Data(line.utf8))
                        response = await session.handle(request)
                    } catch {
                        response = WireReply(
                            id: Self.undecodableRequestID, error: error.localizedDescription)
                    }
                    do { try await reply(response) } catch {
                        connectionFailed()
                        throw error
                    }
                }
                inFlight += 1
            }
            try await group.waitForAll()
        }
    }
}
