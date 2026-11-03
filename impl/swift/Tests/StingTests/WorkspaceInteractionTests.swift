import Foundation
import Testing
import StingProtocol
import StingRender
import StingProviders

struct WorkspaceInteractionTests {
    @Test func notebookClipsHugeCommandBeforeBuildingSelectionGeometry() {
        let root=ResourceNode(id:"chat",title:"Chat",content:.conversation)
        var command=ResourceNode(id:"command",parentID:root.id,title:"large output",content:.process(command:"generate"))
        command.output=(0..<50_000).map { "row \($0)" }.joined(separator:"\n")
        let snapshot=WorkspaceSnapshot(nodes:[root,command])
        let notebook=Notebook(root:root,snapshot:snapshot)
        var list=DisplayList(width:600,height:120)
        notebook.draw(snapshot:snapshot,in:Rect(0,0,600,120),scroll:500_000,into:&list)
        let documents=list.textDocuments
        #expect(documents.count==1)
        #expect(documents[0].lines.count<=7)
        #expect(documents[0].lines.first?.text=="row 24999")
        #expect(documents[0].text.hasSuffix("row 49999"))
        let start=documents[0].lines[0].start
        #expect((documents[0].text as NSString).substring(from:start).hasPrefix("row 24999"))
    }
    @Test func longSourceLineKeepsCopyTextButBoundsVisibleWork() {
        let text=String(repeating:"x",count:1_000_000)
        var list=DisplayList(width:300,height:100)
        SourceTextRenderer().draw(layout:SourceTextLayout(text),path:nil,in:Rect(0,0,300,100),into:&list)
        #expect(list.textDocuments[0].text==text)
        #expect(list.textDocuments[0].lines[0].text.count<60)
    }
    @Test func resizeOnlyChangesTheNearestMatchingDividerAndClamps() throws {
        let tree=PaneTree.split(.horizontal,0.6,.split(.vertical,0.5,.leaf(Pane(id:"a")),.leaf(Pane(id:"b"))),.leaf(Pane(id:"c")))
        let bounds=Rect(0,0,1000,800)
        let original=tree.frames(in:bounds)
        let changed=tree.resizing(paneID:"b",axis:.vertical,by:32,in:bounds)
        let after=changed.frames(in:bounds)
        #expect(after["c"]==original["c"])
        #expect(after["a"]!.height>original["a"]!.height)
        #expect(after["b"]!.height<original["b"]!.height)
        let divider=try #require(changed.dividers(in:bounds).last)
        let dragged=changed.resizing(path:divider.path,fraction:2)
        #expect(dragged.dividers(in:bounds).last?.fraction==0.8)
        #expect(tree.resizing(paneID:"missing",axis:.horizontal,by:32,in:bounds)==tree)
        #expect(tree.resizing(path:[],fraction:.nan)==tree)
    }
    @Test func notificationRangeUsesTheSameSelectionAndBatchesOnlySelectedRows() throws {
        var inbox=NotificationInbox()
        let ids=(0..<4).map { inbox.record(key:String($0),kind:.finished,title:String($0)) }
        var selection=RowSelection(); selection.replace(ids[0]); selection.toggleVisualRows()
        selection.select(ids[2],gesture:.extend,visible:ids)
        inbox.markRead(selection.ids)
        #expect(inbox.unreadCount==1)
        inbox.dismiss(selection.ids)
        #expect(inbox.notices.map(\.id)==[ids[3]])
        let registry=try CommandRegistry(definitions:CommandRegistry.catalog)
        #expect(registry.resolve("n",scope:.normal)=="notifications")
        #expect(registry.resolve("n",scope:.notifications)==NotificationAction.decline.rawValue)
        #expect(registry.resolve("y",scope:.notifications)==NotificationAction.approve.rawValue)
        #expect(registry.resolve("cmd+ctrl+left",scope:.normal)==PaneResizeCommand.left.rawValue)
    }
    @Test func treeNavigationCollapsesThenMovesToParentAtEveryDepth() {
        let root=ResourceNode(id:"root",title:"Root",content:.workspace)
        let branch=ResourceNode(id:"folder",parentID:"root",title:"Folder",content:.directory(path:"/tmp"))
        let leaf=ResourceNode(id:"leaf",parentID:"folder",title:"File",content:.note(body:"text"))
        let rows=[(root,0),(branch,1),(leaf,2)]
        #expect(TreeNavigation.action(forward:false,node:leaf,expanded:false,rows:rows) == .select("folder"))
        #expect(TreeNavigation.action(forward:false,node:branch,expanded:true,rows:rows) == .collapse)
        #expect(TreeNavigation.action(forward:false,node:branch,expanded:false,rows:rows) == .select("root"))
        #expect(TreeNavigation.action(forward:true,node:branch,expanded:false,rows:rows) == .expand)
        #expect(TreeNavigation.action(forward:true,node:branch,expanded:true,rows:rows) == .select("leaf"))
        #expect(TreeNavigation.action(forward:false,node:root,expanded:false,rows:rows) == .none)
    }
    @Test func directoryDiscoveryRetainsFilesHiddenItemsAndBrokenLinks() async throws {
        let fm=FileManager.default,root=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:root) }
        try Data("text".utf8).write(to:root.appendingPathComponent("file.txt"))
        try Data().write(to:root.appendingPathComponent(".hidden"))
        try fm.createSymbolicLink(at:root.appendingPathComponent("missing"),withDestinationURL:root.appendingPathComponent("absent"))
        let resource=ResourceNode(id:"downloads",title:"Downloads",content:.directory(path:root.path))
        let children=try await LocalFilesProvider().children(of:resource)
        #expect(children.count==3)
        #expect(children.first(where:{$0.title==".hidden"})?.isHidden==true)
        #expect(children.allSatisfy{$0.parentID==resource.id})
        do {
            _=try await LocalFilesProvider().children(of:ResourceNode(title:"Absent",content:.directory(path:root.appendingPathComponent("absent").path)))
            Issue.record("A failed directory read must not report an empty directory")
        } catch { }
    }

}
