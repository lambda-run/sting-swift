import StingProtocol

/// The transcript being displayed and the branch accepting the next input are distinct.
public struct SessionSurface: Equatable, Sendable {
    public let resourceID: String
    public let inputID: String
    public let shellID: String?
    public init?(
        submittedID: String, snapshot: WorkspaceSnapshot, continuing previous: SessionSurface? = nil
    ) {
        guard let node = snapshot.node(submittedID) else { return nil }
        let ancestors = snapshot.ancestors(of: node.id)
        let referencedShell = (ancestors + [node]).reversed().lazy.compactMap { entry in
            (entry.contextIDs ?? []).compactMap { snapshot.node($0) }.first(where: {
                $0.execution?.isSession == true
            })?.id
        }.first
        let shell =
            node.execution?.sessionID
            ?? (node.execution?.isSession == true
                ? node.id : ancestors.last(where: { $0.execution?.isSession == true })?.id)
            ?? referencedShell
        resourceID = SessionIdentity.root(for: node.id, snapshot: snapshot) ?? node.id
        let ownedShells = SessionIdentity.shells(for: node.id, snapshot: snapshot)
        shellID =
            shell ?? ownedShells.last(where: { $0.status == .running })?.id
            ?? (previous?.resourceID == resourceID ? previous?.shellID : nil)
            ?? ownedShells.last?.id
        if node.content.kind == .process {
            inputID = shell ?? node.id
        } else {
            inputID = node.id
        }
    }
}
