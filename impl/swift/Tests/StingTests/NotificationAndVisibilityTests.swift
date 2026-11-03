import Foundation
import Testing
import StingProtocol
import StingRender

struct NotificationAndVisibilityTests {
    @Test func composerHidesOnLeaveUnlessRecentlyEdited() {
        var state=ComposerVisibility()
        #expect(state.hideDelay(afterLeavingAt:100)==0)
        state.edited(at:100)
        #expect(state.hideDelay(afterLeavingAt:102)==6)
        #expect(state.hideDelay(afterLeavingAt:108)==0)
        state.edited(at:107)
        #expect(state.hideDelay(afterLeavingAt:109)==6)
        #expect(state.hideDelay(afterLeavingAt:120)==0)
    }
    @Test func inboxKeepsDistinctEventsAndDeduplicatesReplay() throws {
        var inbox=NotificationInbox()
        let first=inbox.record(key:"a",kind:.finished,title:"A")
        let second=inbox.record(key:"b",kind:.failed,title:"B")
        #expect(inbox.record(key:"a",kind:.finished,title:"Replay")==first)
        #expect(inbox.notices.map(\.id)==[second,first] && inbox.unreadCount==2)
        inbox.markRead(first)
        let restored=try JSONDecoder().decode(NotificationInbox.self,from:JSONEncoder().encode(inbox))
        #expect(restored.unreadCount==1 && restored==inbox)
        inbox.dismiss(second)
        #expect(inbox.unreadCount==0 && inbox.notices.count==1)
    }
    @Test func inboxBoundsHistoryAndPreservesNewest() {
        var inbox=NotificationInbox()
        for i in 0..<150 { inbox.record(key:NoticeKey(rawValue:String(i)),kind:.error,title:String(repeating:"x",count:200),detail:String(repeating:"a",count:3000)) }
        #expect(inbox.notices.count==100 && inbox.notices.first?.key=="149")
        #expect(inbox.notices.last?.key=="50")
        #expect(inbox.notices.first?.title.count==160 && inbox.notices.first?.detail.count==2048)
        inbox.markAllRead(); #expect(inbox.unreadCount==0)
    }
    @Test func transitionsTrackBackgroundCompletionAndResolveApprovals() {
        let running=ResourceNode(id:"job",title:"Build",content:.process(command:"test"),status:.running)
        var finished=running; finished.status = .complete
        var inbox=NotificationInbox()
        inbox.recordTransitions(from:WorkspaceSnapshot(nodes:[running]),to:WorkspaceSnapshot(nodes:[finished]))
        #expect(inbox.unreadCount==1 && inbox.notices.first?.resourceID=="job")
        inbox.recordTransitions(from:WorkspaceSnapshot(nodes:[finished]),to:WorkspaceSnapshot(nodes:[finished]))
        #expect(inbox.notices.count==1)
        inbox.markResourceRead("job"); #expect(inbox.unreadCount==0)
        let spec=ActionSpec(name:"test",description:"Run a test",effect:.process,fields:[:])
        var pending=WorkspaceSnapshot(nodes:[running])
        pending.hostRequests=[HostRequest(id:"request",operationID:"job",kind:.approval(spec:spec,call:ActionCall(id:"c",name:"test",arguments:[:]),workspaceID:"w"))]
        inbox.recordTransitions(from:WorkspaceSnapshot(),to:pending)
        #expect(inbox.unreadCount==1)
        inbox.recordTransitions(from:pending,to:WorkspaceSnapshot(nodes:[running]))
        #expect(inbox.unreadCount==0)
        #expect(inbox.notices.first?.resolved==true)
    }
    @Test func observedCompletionAndToolAuditsDoNotCreateUnreadNoise() {
        let parent=ResourceNode(id:"answer",title:"Model",content:.message(role:.assistant,body:""),status:.running)
        var tool=ResourceNode(id:"tool",parentID:"answer",title:"Read",content:.message(role:.tool,body:""),status:.running)
        tool.actionCall=ActionCall(id:"t",name:"resource_read",arguments:[:])
        var complete=parent; complete.status = .complete
        var completeTool=tool; completeTool.status = .complete
        var inbox=NotificationInbox()
        inbox.recordTransitions(from:WorkspaceSnapshot(nodes:[parent,tool]),to:WorkspaceSnapshot(nodes:[complete,completeTool]),viewedResourceID:"answer")
        #expect(inbox.unreadCount==0 && inbox.notices.count==1)
    }
    @Test func attentionBrandUsesOneInkAndCount() throws {
        var state=CanvasState(); state.avatarState = .attention; state.unreadCount=3
        let list=WorkspaceLayout().draw(snapshot:WorkspaceSnapshot(),state:state,width:1100,height:700,frames:[:])
        let brand=try #require(list.commands.compactMap { command -> (String,Ink)? in
            if case .wordmark(_,let text,let ink)=command { return (text,ink) }; return nil
        }.first)
        #expect(brand.0=="STING (3)" && brand.1==state.attentionInk)
        #expect(list.hits.contains { $0.action == .notifications })
        state.unreadCount=0; state.avatarState = .normal
        let normal=WorkspaceLayout().draw(snapshot:WorkspaceSnapshot(),state:state,width:1100,height:700,frames:[:])
        #expect(normal.commands.contains { if case .wordmark(_,let text,let ink)=$0 { return text=="STING" && ink == .text }; return false })
    }
}
