import StingProtocol

/// Derived snapshot work stays off the main actor. Metrics do not invalidate row order.
actor WorkspaceIndexBuilder {
    private struct Shape:Equatable {
        let id:String
        let parent:String?
        let title:String
        let kind:NodeKind
        let hidden:Bool?
        let local:Bool
    }
    private var previous:[Shape]=[]
    private var structureRevision=0
    func prepare(_ snapshot:WorkspaceSnapshot)->(index:WorkspaceIndex,structureRevision:Int) {
        let shape=snapshot.nodes.map { Shape(id:$0.id,parent:$0.parentID,title:$0.title,kind:$0.content.kind,hidden:$0.isHidden,local:$0.content.isLocalMachine) }
        if shape != previous { structureRevision+=1; previous=shape }
        return (WorkspaceIndex(snapshot),structureRevision)
    }
}
