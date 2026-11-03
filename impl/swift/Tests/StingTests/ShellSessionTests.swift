import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingRender
import StingProviders
import Darwin

private actor NotebookRequests {
    var turns:[[ChatTurn]]=[]
    func record(_ value:[ChatTurn]) { turns.append(value) }
}
private struct NotebookModel:ModelProvider {
    let requests:NotebookRequests
    func stream(_ messages:[ChatTurn])->AsyncThrowingStream<ModelEvent,Error> {
        AsyncThrowingStream { continuation in
            let task=Task {
                await requests.record(messages)
                continuation.yield(.text("The shell is ready for another command.")); continuation.finish()
            }
            continuation.onTermination={ _ in task.cancel() }
        }
    }
}

struct ShellSessionTests {
    @Test func messageFirstNotebookKeepsOneRootAndBackendWhenReopened() async throws {
        let engine=try WorkspaceEngine(),requests=NotebookRequests()
        let machine=try #require(await engine.snapshot().localMachine?.id)
        await engine.configureModel(id:"notebook-fixture",provider:NotebookModel(requests:requests))
        let reply=try #require(await engine.send(.send(parentID:machine,text:"Help me work here",providerID:"notebook-fixture")))
        _=try await finished(engine,reply)
        let before=try #require(SessionSurface(submittedID:reply,snapshot:await engine.snapshot()))
        let first=try #require(await engine.send(.shell(parentID:reply,command:"cd /tmp; export STING_REOPEN=one-notebook; printf saved-value",directory:"/")))
        let command=try await finished(engine,first)
        let after=try #require(SessionSurface(submittedID:first,snapshot:await engine.snapshot(),continuing:before))
        #expect(before.resourceID==after.resourceID)
        let shell=try #require(command.execution?.sessionID)
        // Reopen the original AI cell, rather than the latest command or shell.
        let reopened=try #require(SessionSurface(submittedID:reply,snapshot:await engine.snapshot()))
        #expect(reopened.shellID==shell)
        let second=try #require(await engine.send(.shell(parentID:reply,command:"printf '%s:%s' \"$STING_REOPEN\" \"$PWD\"",directory:"/")))
        let result=try await finished(engine,second)
        #expect(result.execution?.sessionID==shell && result.output.contains("one-notebook:/tmp"))
        // A plain daemon client also receives the session's shell context.
        let next=try #require(await engine.send(.send(parentID:second,text:"Explain the output",providerID:"notebook-fixture")))
        _=try await finished(engine,next)
        let history=await requests.turns
        #expect(history.last?.contains(where:{$0.content.contains("saved-value") && $0.content.contains("one-notebook:/tmp")})==true)
        let snapshot=await engine.snapshot()
        #expect(SessionIdentity.shells(for:next,snapshot:snapshot).count==1)
        let root=try #require(snapshot.node(before.resourceID))
        let cells=Notebook(root:root,snapshot:snapshot,includeRoot:true).cells
        #expect(cells.filter{if case .command = $0 {true} else {false}}.count==2)
        #expect(cells.contains{$0.node.id==reply} && cells.contains{$0.node.id==next})
        let nested=try #require(await engine.send(.create(parentID:root.id,title:"Separate subchat",content:.conversation)))
        let isolated=try #require(await engine.send(.shell(parentID:nested,command:"printf '%s' \"${STING_REOPEN-unset}\"",directory:"/tmp")))
        let isolatedResult=try await finished(engine,isolated)
        #expect(isolatedResult.execution?.sessionID != shell && isolatedResult.output.contains("unset"))
        #expect(SessionIdentity.shells(for:next,snapshot:await engine.snapshot()).count==1)
        await engine.shutdown()
    }
    private func finished(_ engine:WorkspaceEngine,_ id:String) async throws -> ResourceNode {
        for _ in 0..<300 {
            if let node=await engine.snapshot().node(id),node.status != .running { return node }
            try await Task.sleep(for:.milliseconds(10))
        }
        let state=await engine.snapshot()
        let node=state.node(id)
        throw WorkspaceError.invalid("Shell command did not finish: \(node?.title ?? id); output=\(node?.output ?? ""); session=\(state.node(node?.execution?.sessionID)?.output ?? "")")
    }
    @Test func chatOwnsLiveShellAndReopeningPreservesState() async throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let file=folder.appendingPathComponent("workspace.json")
        let engine=try WorkspaceEngine(file:file)
        let initial=await engine.snapshot(),machine=try #require(initial.localMachine?.id)
        let chat=try #require(await engine.send(.create(parentID:initial.primaryWorkspace?.id,title:"Work",content:.conversation)))
        let first=try #require(await engine.send(.shell(parentID:chat,command:"cd /tmp; export STING_SESSION_VALUE='remembered'; printf 'first'",directory:"/",executionTargetID:machine)))
        let done=try await finished(engine,first)
        #expect(done.status == .complete && done.output.contains("first"))
        let sessionID=try #require(done.execution?.sessionID)
        let session=try #require(await engine.snapshot().node(sessionID))
        #expect(session.parentID==chat && session.status == .running)
        #expect(session.execution?.targetID==machine)
        let second=try #require(await engine.send(.shell(parentID:first,command:"printf '%s:%s' \"$STING_SESSION_VALUE\" \"$PWD\"",directory:"/",executionTargetID:machine)))
        let result=try await finished(engine,second)
        #expect(result.output.contains("remembered:/tmp"))
        #expect(result.parentID==sessionID)
        _=try await engine.send(.cancel(id:sessionID))
        #expect(await engine.snapshot().node(sessionID)?.status == .cancelled)
        // A stopped shell starts fresh; it never pretends to restore its old environment.
        let fresh=try #require(await engine.send(.shell(parentID:first,command:"printf '%s' \"${STING_SESSION_VALUE-unset}\"",directory:"/",executionTargetID:machine)))
        let freshResult=try await finished(engine,fresh)
        #expect(freshResult.execution?.sessionID != sessionID && freshResult.output.contains("unset"))
        let exiting=try #require(await engine.send(.shell(parentID:fresh,command:"exit 0",directory:"/",executionTargetID:machine)))
        #expect(try await finished(engine,exiting).status == .complete)
        await engine.shutdown()
        let restored=try WorkspaceEngine(file:file)
        let history=await restored.snapshot()
        #expect(history.node(sessionID)?.output.contains("remembered:/tmp")==true)
        #expect(history.node(first)?.execution?.sessionID==sessionID)
        #expect(history.node(sessionID)?.status != .running)
        await restored.shutdown()
    }
    @Test func shellAndModelShareNotebookHistoryAndKeepShellState() async throws {
        let engine=try WorkspaceEngine(),initial=await engine.snapshot()
        let chat=try #require(await engine.send(.create(parentID:initial.primaryWorkspace?.id,title:"Notebook",content:.conversation)))
        let first=try #require(await engine.send(.shell(parentID:chat,command:"cd /tmp; export STING_NOTEBOOK_VALUE=retained; printf first-cell",directory:"/")))
        let firstResult=try await finished(engine,first)
        let shell=try #require(firstResult.execution?.sessionID)
        let requests=NotebookRequests()
        await engine.configureModel(id:"notebook-fixture",provider:NotebookModel(requests:requests))
        let reply=try #require(await engine.send(.send(parentID:shell,text:"ls please",providerID:"notebook-fixture",contextIDs:[shell])))
        _=try await finished(engine,reply)
        let second=try #require(await engine.send(.shell(parentID:reply,command:"printf '%s:%s' \"$STING_NOTEBOOK_VALUE\" \"$PWD\"",directory:"/")))
        let secondResult=try await finished(engine,second)
        #expect(secondResult.execution?.sessionID==shell)
        #expect(secondResult.output.contains("retained:/tmp"))
        let followup=try #require(await engine.send(.send(parentID:shell,text:"Explain that result",providerID:"notebook-fixture",contextIDs:[shell])))
        _=try await finished(engine,followup)
        let history=await requests.turns
        #expect(history.count==2)
        #expect(history[0].contains { $0.content.contains("first-cell") })
        #expect(history[1].contains { $0.role=="assistant" && $0.content.contains("shell is ready") })
        let snapshot=await engine.snapshot(),root=try #require(snapshot.node(chat))
        let notebook=Notebook(root:root,snapshot:snapshot)
        #expect(notebook.cells.filter { if case .command = $0 { true } else { false } }.count==2)
        #expect(notebook.cells.contains { $0.node.id==reply })
        let firstSurface=try #require(SessionSurface(submittedID:first,snapshot:snapshot))
        let replySurface=try #require(SessionSurface(submittedID:reply,snapshot:snapshot,continuing:firstSurface))
        #expect(firstSurface.resourceID==replySurface.resourceID && replySurface.shellID==shell)
        #expect(SessionSurface(submittedID:reply,snapshot:snapshot)?.shellID==shell)
        #expect(ConversationContinuation.parent(for:shell,snapshot:snapshot)==followup)
        await engine.shutdown()
    }
    @Test func toolCommandBelongsToCallingChatAndExecutionStaysSeparate() async throws {
        let engine=try WorkspaceEngine(),initial=await engine.snapshot()
        let workspace=try #require(initial.primaryWorkspace?.id),machine=try #require(initial.localMachine?.id)
        let chat=try #require(await engine.send(.create(parentID:workspace,title:"Caller",content:.conversation)))
        let registry=try await engine.actionRegistry(authorize:{_,_,_ in true})
        let result=await registry.invoke(.init(id:"call",name:"command_run",arguments:["resourceID":.string(machine),"command":.string("printf nested"),"directory":.string("/tmp")]),context:.init(workspaceID:workspace,origin:.model,ownerID:chat))
        #expect(!result.isError)
        guard case .object(let fields)=result.content else { Issue.record("Missing operation"); return }
        let id=try #require(fields["operationID"]?.string)
        let command=try await finished(engine,id),snapshot=await engine.snapshot()
        #expect(snapshot.ancestors(of:id).contains(where:{$0.id==chat}))
        #expect(command.execution?.targetID==machine)
        #expect(command.output.contains("nested"))
        // The next assistant turn shares this chat's shell while retaining its origin.
        let turn=try #require(await engine.send(.create(parentID:chat,title:"Next reply",content:.message(role:"assistant",body:"Continue"))))
        let next=await registry.invoke(.init(id:"call2",name:"command_run",arguments:["resourceID":.string(machine),"command":.string("pwd"),"directory":.string("/")]),context:.init(workspaceID:workspace,origin:.model,ownerID:turn))
        guard case .object(let nextFields)=next.content else { Issue.record("Missing next operation"); return }
        let nextID=try #require(nextFields["operationID"]?.string),nextCommand=try await finished(engine,nextID)
        #expect(nextCommand.execution?.sessionID==command.execution?.sessionID)
        #expect(nextCommand.execution?.originID==turn && nextCommand.output.contains("/tmp"))
        await engine.shutdown()
    }
    @Test func runningShellStreamsAndCancellationStopsItsChildren() async throws {
        let engine=try WorkspaceEngine(),initial=await engine.snapshot()
        let id=try #require(await engine.send(.shell(parentID:initial.primaryWorkspace?.id,command:"printf 'streamed\\n'; sleep 30 & printf '%s\\n' \"$!\"; wait",directory:"/tmp")))
        var childPID:Int32?
        for _ in 0..<200 {
            let output=await engine.snapshot().node(id)?.output ?? ""
            let lines=output.split(separator:"\n")
            childPID=lines.compactMap { Int32($0) }.first
            if childPID != nil { #expect(output.contains("streamed")); break }
            try await Task.sleep(for:.milliseconds(10))
        }
        let pid=try #require(childPID)
        _=try await engine.send(.cancel(id:id))
        #expect(await engine.snapshot().node(id)?.status == .cancelled)
        for _ in 0..<100 {
            if kill(pid,0) != 0 { break }
            try await Task.sleep(for:.milliseconds(10))
        }
        #expect(kill(pid,0) != 0)
        await engine.shutdown()
    }
    @Test func replyBranchAndExplicitDraftTargetAreIndependentOfNavigation() throws {
        let chat=ResourceNode(id:"chat",title:"Chat",content:.conversation)
        let user=ResourceNode(id:"u",parentID:"chat",title:"Question",content:.message(role:"user",body:"Hi"))
        let answer=ResourceNode(id:"a",parentID:"u",title:"Answer",content:.message(role:"assistant",body:"Hello"))
        let later=ResourceNode(id:"next",parentID:"a",title:"Later",content:.message(role:"user",body:"Next"))
        var state=WorkspaceSnapshot(nodes:[chat,user,answer,later])
        #expect(ConversationContinuation.parent(for:"u",snapshot:state)=="a")
        #expect(ConversationContinuation.parent(for:"a",snapshot:state)=="a")
        #expect(ConversationContinuation.parent(for:"chat",snapshot:state)=="next")
        state.nodes.append(.init(id:"alternative",parentID:"u",title:"Alternative",content:.message(role:"assistant",body:"Other")))
        #expect(ConversationContinuation.parent(for:"u",snapshot:state)=="u")
        var context=ComposerDraftContext()
        let draft=context.retarget(parentID:"a",reference:.init(id:"a",title:"Answer"),draft:NSAttributedString(string:"Existing draft"),hasAttachments:false)
        #expect(context.parentID=="a" && draft.string=="Existing draft")
        #expect(context.follow(parentID:"next",reference:nil,draft:draft,hasAttachments:false)==nil)
        #expect(context.parentID=="a")
    }
}
