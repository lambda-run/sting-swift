import Foundation
import Testing
import StingProtocol
import StingRender
import StingRuntime

struct ActionPresentationTests {
    @Test func resourceResultRendersRowsAndKeepsJSONInExplicitRawView() throws {
        let machine=ResourceNode(id:"private-id",title:"This Mac",content:.machine(host:"localhost"))
        let chat=ResourceNode(id:"chat",title:"Chat",content:.conversation)
        var action=ResourceNode(id:"action",parentID:chat.id,title:"resource_list",content:.message(role:.tool,body:"resource_list"),status:.complete)
        action.actionCall=ActionCall(id:"call-secret-id",name:"resource_list",arguments:["resourceID":.string(machine.id)])
        action.actionResult=ActionResult(callID:"call-secret-id",content:.object(["children":.array([.object(["id":.string(machine.id),"title":.string(machine.title),"kind":.string("machine"),"status":.string("idle")])]),"truncated":.bool(false)]))
        action.output=ActionPresentation.raw(action)
        let snapshot=WorkspaceSnapshot(nodes:[chat,machine,action])
        var natural=DisplayList(width:600,height:500)
        RendererRegistry().draw(chat,snapshot:snapshot,in:Rect(0,0,600,500),scroll:0,into:&natural)
        let strings=natural.commands.compactMap { if case .text(_,let text,_,_,_)=$0 { return text }; return nil }
        #expect(strings.contains("List resources") && strings.contains("This Mac"))
        #expect(!strings.joined().contains("call-secret-id"))
        #expect(natural.hits.contains{$0.action == .actionResource && $0.value==machine.id})
        #expect(natural.hits.contains{$0.action == .actionRaw})
        #expect(ActionPresentation.raw(action).contains("call-secret-id"))
        var scrolled=DisplayList(width:600,height:120)
        RendererRegistry().draw(chat,snapshot:snapshot,in:Rect(0,0,600,120),scroll:95,into:&scrolled)
        #expect(scrolled.hits.allSatisfy{$0.rect.y>=0 && $0.rect.y+$0.rect.height<=120})
    }
    @Test func commandResultUsesExecutionStatusAndNaturalLanguageStaysAMessage() {
        var command=ResourceNode(id:"cmd",title:"ls",content:.process(command:"ls"),status:.running)
        var action=ResourceNode(title:"command_run",content:.message(role:.tool,body:""),status:.complete)
        action.actionCall=ActionCall(id:"call",name:"command_run",arguments:["command":.string("ls")])
        action.actionResult=ActionResult(callID:"call",content:.object(["operationID":.string(command.id)]))
        #expect(ActionPresentation(node:action,snapshot:.init(nodes:[command])).status == .operation(.running))
        command.status = .failed
        #expect(ActionPresentation(node:action,snapshot:.init(nodes:[command])).status == .operation(.failed))
        #expect(InputRouter.route("why di d thi sexit") == .model)
        #expect(InputRouter.route("ls") == .shell)
        #expect(InputRouter.route("!custom_alias") == .shell)
        #expect((try? CommandRegistry(definitions:CommandRegistry.catalog))?.resolve("n",scope:.normal) == .notifications)
    }
    @Test func sessionSurfaceKeepsInputWithItsHistoryAndReservesSpace() throws {
        let chat=ResourceNode(id:"chat",title:"Chat",content:.conversation)
        var shell=ResourceNode(id:"shell",parentID:chat.id,title:"Bash",content:.process(command:"Bash"),status:.running)
        shell.execution=ProcessExecution(targetID:nil,directory:"/tmp",isSession:true)
        var command=ResourceNode(id:"cmd",parentID:shell.id,title:"ls",content:.process(command:"ls"),status:.complete)
        command.execution=ProcessExecution(targetID:nil,directory:"/tmp",sessionID:shell.id)
        let user=ResourceNode(id:"user",parentID:chat.id,title:"Explain",content:.message(role:.user,body:"Explain"))
        let reply=ResourceNode(id:"reply",parentID:user.id,title:"Answer",content:.message(role:.assistant,body:"Answer"))
        let snapshot=WorkspaceSnapshot(nodes:[chat,shell,command,user,reply])
        let terminal=try #require(SessionSurface(submittedID:command.id,snapshot:snapshot))
        #expect(terminal.resourceID==chat.id && terminal.inputID==shell.id)
        let conversation=try #require(SessionSurface(submittedID:reply.id,snapshot:snapshot,continuing:terminal))
        #expect(conversation.resourceID==terminal.resourceID && conversation.inputID==reply.id)
        #expect(conversation.shellID==shell.id)
        var state=CanvasState(); state.inputHeights["main"]=142
        state.panes=state.panes.binding("main",to:shell.id)
        let frames=state.panes.frames(in:Rect(0,0,900,700))
        #expect(frames["inspector"]?.height==700)
        let list=WorkspaceLayout().draw(snapshot:snapshot,state:state,width:900,height:700,frames:frames)
        let content=WorkspaceStyle.content(try #require(frames["main"]))
        #expect(list.textDocuments.allSatisfy { $0.viewport.y+$0.viewport.height<=content.y+content.height-142 })
    }
}
