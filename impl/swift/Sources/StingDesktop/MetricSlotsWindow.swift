import AppKit
import StingProtocol
import StingRender

@MainActor
final class MetricSlotsWindow:SurfaceWindowController {
    let store:WorkspaceStore
    private let resourceID:String?
    private var columns:[MetricColumn]
    init(store:WorkspaceStore) throws {
        self.store=store; resourceID=store.selectedID
        columns=store.metricSlots.resolve(store.selected,snapshot:store.snapshot)
        try super.init(title:"Metric slots",width:480,height:640)
    }
    required init?(coder:NSCoder) { fatalError() }
    override func render(_ list:inout DisplayList,width:Double,height:Double) {
        list.text("Choose slots for this resource. Arrows change their order.",22,62,width-44,size:12,ink:.muted)
        let ordered=columns+MetricColumn.allCases.filter { !columns.contains($0) }
        for (i,column) in ordered.enumerated() {
            let y=95+Double(i)*34,active=columns.contains(column)
            list.text((active ? "✓  ":"+  ")+column.title,26,y+8,230,size:12,ink:active ? .accent:.muted)
            list.hits.append(HitRegion(Rect(22,y,250,32),"toggle",column.rawValue))
            if active {
                list.text("↑",310,y+8,25,size:13); list.text("↓",356,y+8,25,size:13)
                list.hits.append(HitRegion(Rect(294,y,44,32),"up",column.rawValue))
                list.hits.append(HitRegion(Rect(340,y,44,32),"down",column.rawValue))
            }
        }
        button(&list,Rect(22,height-56,180,34),"Use automatic slots","auto")
        button(&list,Rect(width-122,height-56,100,34),"Apply","apply",primary:true)
    }
    override func handle(_ hit:HitRegion) {
        guard store.selectedID==resourceID else { close(); return }
        if hit.action=="auto" { store.setSlots(nil); close(); return }
        if hit.action=="apply" { store.setSlots(columns); close(); return }
        guard let column=MetricColumn(rawValue:hit.value) else { return }
        if hit.action=="toggle" { if columns.contains(column) { columns.removeAll { $0==column } } else { columns.append(column) } }
        else if let index=columns.firstIndex(of:column) {
            let next=index+(hit.action=="up" ? -1:1)
            if columns.indices.contains(next) { columns.swapAt(index,next) }
        }
        invalidate()
    }
}
