import Foundation
import Testing
import StingProtocol
import StingRender
import StingRuntime
import StingProviders

struct SelectionAndBrowseTests {
    @Test func sourceSelectionKeepsTabsUnicodeAndFullDocumentWhileScrolled() throws {
        let text="\tlet face = \"🗡️\"\n"+String(repeating:"next line\n",count:100)
        var list=DisplayList(width:700,height:100)
        SourceTextRenderer().draw(text:text,path:"a.swift",in:Rect(0,0,700,100),scroll:300,into:&list)
        let document=try #require(list.textDocuments.first)
        #expect(document.text==text)
        #expect(document.lines.first!.start>0)
        var selection=TextSelection(document:document,offset:0); selection.focus=text.utf16.count
        #expect(selection.selectedText==text)
        selection.anchor=6; selection.focus=0
        #expect(selection.selectedText=="\tlet f")
        let expanded=SourceTextRenderer.expandedSelectionLine("\ta🗡️")
        #expect(expanded.text=="    a🗡️")
        let line=SelectableLine(rect:Rect(0,0,100,20),text:expanded.text,start:0,size:12,mono:true,offsets:expanded.offsets)
        #expect(line.documentOffset(at:4)==1)
        #expect(line.documentOffset(at:expanded.text.utf16.count)=="\ta🗡️".utf16.count)
    }
    @Test func renderedMarkdownHasCopyableTextAndPaneSpecificIdentity() throws {
        let node=ResourceNode(id:"note",title:"Note",content:.note(body:"# Hello\n\n- world"))
        var state=CanvasState(); state.sidebar=false
        state.panes = .split(.horizontal,0.5,.leaf(Pane(id:"one",resourceID:node.id)),.leaf(Pane(id:"two",resourceID:node.id)))
        let frame=WorkspaceLayout().draw(snapshot:.init(nodes:[node]),state:state,width:900,height:400,frames:[:])
        #expect(frame.textDocuments.count==2)
        #expect(Set(frame.textDocuments.map(\.id)).count==2)
        #expect(frame.textDocuments[0].text.contains("Hello\n\n• world"))
    }
    @Test func hiddenToggleFiltersFilesystemRowsWithoutRemovingData() {
        let root=ResourceNode(id:"root",title:"Root",content:.workspace)
        var hidden=ResourceNode(id:"hidden",parentID:root.id,title:".env",content:.artifact(path:"/tmp/.env")); hidden.isHidden=true
        let visible=ResourceNode(id:"visible",parentID:root.id,title:"main.swift",content:.artifact(path:"/tmp/main.swift"))
        let snapshot=WorkspaceSnapshot(nodes:[root,hidden,visible])
        var state=CanvasState()
        #expect(WorkspaceLayout().rows(snapshot:snapshot,state:state).map{ $0.0.id }==["root","visible"])
        state.showHiddenFiles=true
        #expect(WorkspaceLayout().rows(snapshot:snapshot,state:state).count==3)
        #expect(snapshot.nodes.count==3)
    }
    @Test func filesystemProjectionDoesNotCollideWithProjectShortcut() async throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        try "hello".write(to:directory.appendingPathComponent("file.txt"),atomically:true,encoding:.utf8)
        let root=LocalFilesProvider.roots(home:directory,parentID:"machine")[0]
        let project=ResourceNode(id:"project",title:"Project",content:.project(path:directory.path))
        let mountChildren=try await LocalFilesProvider().children(of:root)
        let projectChildren=try await LocalFilesProvider().children(of:project)
        #expect(mountChildren[0].id != projectChildren[0].id)
        #expect(mountChildren[0].filePath==projectChildren[0].filePath)
    }
    @Test func globalDraftHasNoReferenceAndLsRemainsShell() throws {
        var context=ComposerDraftContext()
        let first=context.follow(parentID:"old",reference:.init(id:"old",title:"Old chat"),draft:NSAttributedString(string:""),hasAttachments:false)
        let initial=try #require(first)
        let empty=context.follow(parentID:nil,reference:nil,draft:initial,hasAttachments:false)
        let global=try #require(empty)
        #expect(global.string.isEmpty && context.parentID==nil)
        #expect(InputRouter.route("ls",directory:"/") == .shell)
        #expect(InputRouter.route("what is this?",directory:"/") == .model)
    }
    @Test func resourceDropRejectsCyclesAndPhysicalFileMoves() {
        let root=ResourceNode(id:"root",title:"Workspace",content:.workspace)
        let chat=ResourceNode(id:"chat",parentID:root.id,title:"Chat",content:.conversation)
        let child=ResourceNode(id:"child",parentID:chat.id,title:"Reply",content:.message(role:"assistant",body:"Hello"))
        let other=ResourceNode(id:"other",parentID:root.id,title:"Other",content:.conversation)
        let file=ResourceNode(id:"file",parentID:root.id,title:"File",content:.artifact(path:"/tmp/file"))
        let snapshot=WorkspaceSnapshot(nodes:[root,chat,child,other,file])
        #expect(ResourceDrop.canMove(chat.id,under:other.id,in:snapshot))
        #expect(!ResourceDrop.canMove(chat.id,under:child.id,in:snapshot))
        #expect(!ResourceDrop.canMove(chat.id,under:chat.id,in:snapshot))
        #expect(!ResourceDrop.canMove(chat.id,under:root.id,in:snapshot))
        #expect(!ResourceDrop.canMove(file.id,under:chat.id,in:snapshot))
        #expect(!ResourceDrop.canMove(root.id,under:other.id,in:snapshot))
    }
}
