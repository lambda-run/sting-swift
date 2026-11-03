// Render fixtures through the production Metal backend; no live account or workspace access.
import AppKit
import MetalKit
import StingProtocol
import StingRender

@main enum ActivityPreview {
    @MainActor static func main() throws {
        guard let device=MTLCreateSystemDefaultDevice() else { fatalError("Metal unavailable") }
        let machine=ResourceNode(id:"machine",title:"This Mac",content:.machine(host:"localhost"))
        let project=ResourceNode(id:"project",title:"Sting",content:.project(path:"/tmp/sting"))
        let terminal=ResourceNode(id:"terminal",title:"Bash",content:.process(command:"Bash"),status:.running)
        var action=ResourceNode(id:"action",title:"resource_list",content:.message(role:"tool",body:"resource_list"),status:.complete)
        action.actionCall=ActionCall(id:"preview",name:"resource_list",arguments:[:])
        action.actionResult=ActionResult(callID:"preview",content:.object(["children":.array([machine,project,terminal].map {
            .object(["id":.string($0.id),"title":.string($0.title),"kind":.string($0.content.kind.rawValue),"status":.string($0.status.rawValue)])
        })]))
        let snapshot=WorkspaceSnapshot(nodes:[machine,project,terminal,action])
        let renderer=try MetalBackend(device:device)
        var list=DisplayList(width:620,height:270)
        list.fill(Rect(0,0,620,270),.panel)
        ActionRenderer().draw(node:action,snapshot:snapshot,in:Rect(8,8,604,254),scroll:0,into:&list)
        renderer.frame=list
        let image=try renderer.image(size:CGSize(width:620,height:270),scale:2)
        let output=URL(fileURLWithPath:"dist/previews/tool-result.png")
        try FileManager.default.createDirectory(at:output.deletingLastPathComponent(),withIntermediateDirectories:true)
        try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!.write(to:output)
        print(output.path)
        let root=ResourceNode(id:"notebook",title:"Notebook",content:.conversation)
        var shell=ResourceNode(id:"shell",parentID:root.id,title:"Bash",content:.process(command:"Bash"),status:.running)
        shell.execution=ProcessExecution(targetID:nil,directory:"/tmp",isSession:true)
        var command=ResourceNode(id:"command",parentID:shell.id,title:"pwd",content:.process(command:"pwd"),status:.complete)
        command.output="/tmp\n"; command.createdAt=Date(timeIntervalSince1970:1)
        var request=ResourceNode(id:"request",parentID:root.id,title:"Explain",content:.message(role:"user",body:"Explain that directory, please."))
        request.createdAt=Date(timeIntervalSince1970:2)
        var response=ResourceNode(id:"response",parentID:request.id,title:"Assistant",content:.message(role:"assistant",body:"You’re working in `/tmp`. Your shell stays open, so the next command uses the same directory and environment."),status:.complete)
        response.createdAt=Date(timeIntervalSince1970:3)
        var next=ResourceNode(id:"next",parentID:shell.id,title:"printf",content:.process(command:"printf 'still here'"),status:.complete)
        next.output="still here\n"; next.createdAt=Date(timeIntervalSince1970:4)
        let sessionSnapshot=WorkspaceSnapshot(nodes:[root,shell,command,request,response,next])
        var sessionFrame=DisplayList(width:700,height:450)
        sessionFrame.fill(Rect(0,0,700,450),.panel)
        Notebook(root:root,snapshot:sessionSnapshot).draw(snapshot:sessionSnapshot,in:Rect(16,16,668,418),scroll:0,into:&sessionFrame)
        renderer.frame=sessionFrame
        let sessionImage=try renderer.image(size:CGSize(width:700,height:450),scale:2)
        let sessionOutput=output.deletingLastPathComponent().appendingPathComponent("notebook.png")
        try NSBitmapImageRep(cgImage:sessionImage).representation(using:.png,properties:[:])!.write(to:sessionOutput)
        print(sessionOutput.path)
        var removal=ResourceNode(id:"removal",title:"resource_remove",content:.message(role:"tool",body:""),status:.complete)
        removal.actionCall=ActionCall(id:"remove-fixture",name:"resource_remove",arguments:[:])
        removal.actionResult=ActionResult(callID:"remove-fixture",content:.object([
            "removed":.array((1...8).map { .object(["id":.string("history-\($0)"),"title":.string("printf 'Connected to '; hostname; uname -s"),"kind":.string("process")]) }),
            "totalCount":.number(8),"undoable":.bool(true)
        ]))
        var removalFrame=DisplayList(width:700,height:540)
        removalFrame.fill(Rect(0,0,700,540),.panel)
        ActionRenderer().draw(node:removal,snapshot:.init(nodes:[removal]),in:Rect(8,8,684,524),scroll:0,into:&removalFrame)
        renderer.frame=removalFrame
        let removalImage=try renderer.image(size:CGSize(width:700,height:540),scale:2)
        let removalOutput=output.deletingLastPathComponent().appendingPathComponent("removed-history.png")
        try NSBitmapImageRep(cgImage:removalImage).representation(using:.png,properties:[:])!.write(to:removalOutput)
        print(removalOutput.path)
    }
}
