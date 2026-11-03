import AppKit
import StingProtocol
import StingRender

@MainActor
final class ResourceWindowController:SurfaceWindowController {
    private let store:WorkspaceStore
    private let resourceID:String
    private var offset=0.0
    init(store:WorkspaceStore,id:String) throws {
        self.store=store; resourceID=id
        try super.init(title:store.snapshot.node(id)?.title ?? "Resource",width:760,height:600)
        store.observe(self) { [weak self] in self?.invalidate() }
    }
    required init?(coder:NSCoder) { fatalError() }
    override func render(_ list:inout DisplayList,width:Double,height:Double) {
        guard let node=store.snapshot.node(resourceID) else { return }
        RendererRegistry().draw(node,snapshot:store.snapshot,in:Rect(0,44,width,height-44),scroll:offset,into:&list)
    }
    override func scroll(_ delta:Double) { offset=max(0,offset+delta) }
}
