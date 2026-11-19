import Foundation
import StingProtocol

/// A tab may describe a file itself, or a chat attached to one. Never interpret
/// a remote path as a local Finder location.
public struct TabFileLocation: Equatable, Sendable {
    public let resourceID: String
    public let url: URL

    public static func resolve(_ id: String, in index: WorkspaceIndex) -> Self? {
        guard let node = index.node(id) else { return nil }
        let chain = [node] + index.ancestors(of: id).reversed()
        guard let location = try? CommandLocation.validated(
            resourceID: id, index: index, localFallback: "/"), !location.isRemote,
            !chain.contains(where: { $0.remoteFileSource != nil })
        else { return nil }
        for candidate in chain {
            let path: String
            switch candidate.content {
            case .textFile(let value, _), .artifact(let value),
                .directory(let value), .project(let value): path = value
            default: continue
            }
            guard path.hasPrefix("/") else { return nil }
            return Self(resourceID: candidate.id, url: URL(fileURLWithPath: path))
        }
        return nil
    }
}
