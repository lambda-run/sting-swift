import Foundation

/// A workspace link points at the original folder; it never moves filesystem entries.
public struct WorkspaceFolderReference: Sendable {
    public static func path(of node: ResourceNode) -> String? {
        switch node.content {
        case .directory(let path), .project(let path): path
        default: nil
        }
    }
    public let workspaceID: String
    public let path: String
    public let title: String
    public let existingID: String?

    public init(sourceID: String, workspaceID: String, snapshot: WorkspaceSnapshot) throws {
        guard let source = snapshot.node(sourceID), source.remoteFileSource == nil,
            snapshot.node(workspaceID)?.content == .workspace
        else { throw WorkspaceError.invalid("Select a local folder and a workspace.") }
        switch source.content {
        case .directory(let path), .project(let path): self.path = path
        default: throw WorkspaceError.invalid("Select a folder to add to the workspace.")
        }
        let location = CommandLocation.resolve(
            resourceID: sourceID, index: WorkspaceIndex(snapshot), localFallback: path)
        guard location.host == nil else {
            throw WorkspaceError.invalid("Only local folders can be linked to a workspace.")
        }
        self.workspaceID = workspaceID
        self.title =
            URL(fileURLWithPath: path).lastPathComponent.isEmpty
            ? "/" : URL(fileURLWithPath: path).lastPathComponent
        let folderPath = path
        self.existingID =
            snapshot.children(of: workspaceID).first {
                guard $0.remoteFileSource == nil else { return false }
                switch $0.content {
                case .directory(let value), .project(let value): return value == folderPath
                default: return false
                }
            }?.id
    }
}
