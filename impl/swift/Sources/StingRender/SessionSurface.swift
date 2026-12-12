import StingProtocol

/// The transcript being displayed and the branch accepting the next input are distinct.
public struct SessionSurface: Equatable, Sendable {
    public let resourceID: String
    public let inputID: String
    public let shellID: String?
    public init?(
        submittedID: String, snapshot: WorkspaceSnapshot, continuing previous: SessionSurface? = nil
    ) {
        self.init(submittedID: submittedID, index: WorkspaceIndex(snapshot), continuing: previous)
    }

    package init?(
        submittedID: String, index: WorkspaceIndex, continuing previous: SessionSurface? = nil
    ) {
        guard let node = index.node(submittedID) else { return nil }
        let chain = index.ancestors(of: submittedID) + [node]
        let root = SessionIdentity.root(in: chain)
        resourceID = root ?? submittedID
        let shell =
            node.execution?.sessionID
            ?? chain.last(where: { $0.execution?.isSession == true })?.id
            ?? chain.reversed().lazy.compactMap { entry in
                entry.contextIDs?.first { index.node($0)?.execution?.isSession == true }
            }.first
        inputID = node.content.kind == .process ? (shell ?? submittedID) : submittedID
        if let shell {
            shellID = shell
            return
        }
        let ownedShells = SessionIdentity.shells(ownedBy: root, index: index)
        shellID =
            ownedShells.last(where: { $0.status == .running })?.id
            ?? (previous?.resourceID == resourceID ? previous?.shellID : nil)
            ?? ownedShells.last?.id
    }
}
