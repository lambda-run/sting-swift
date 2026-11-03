import Foundation
import StingProtocol
import StingRender

@main enum ProfileNotebook {
    static func main() {
        let root=ResourceNode(id:"chat",title:"Profile",content:.conversation)
        var command=ResourceNode(id:"command",parentID:root.id,title:"Output",content:.process(command:"generate"))
        command.output=(0..<100_000).map { "line \($0): command output" }.joined(separator:"\n")
        let snapshot=WorkspaceSnapshot(nodes:[root,command])
        let notebook=Notebook(root:root,snapshot:snapshot)
        var samples:[Double]=[],maximumLines=0
        for frame in 0..<120 {
            let start=ContinuousClock.now
            var list=DisplayList(width:1000,height:800)
            notebook.draw(snapshot:snapshot,in:Rect(0,0,1000,800),scroll:Double(frame)*10_000,into:&list)
            maximumLines=max(maximumLines,list.textDocuments.reduce(0){$0+$1.lines.count})
            let duration=start.duration(to:.now).components
            samples.append(Double(duration.seconds)*1000+Double(duration.attoseconds)/1e15)
        }
        samples.sort()
        print(String(format:"100,000 output lines; cached CPU frame p50 %.3f ms, p95 %.3f ms; at most %d selectable lines/frame",samples[60],samples[114],maximumLines))
        precondition(maximumLines<=42,"Offscreen text reached the renderer")
    }
}
