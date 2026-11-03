import AppKit
import StingProtocol

@MainActor
private final class EditingTextView:NSTextView {
    var escape:(()->Void)?
    override func keyDown(with event:NSEvent) {
        if event.keyCode==53 { escape?(); return }
        super.keyDown(with:event)
    }
}

@MainActor
final class DocumentEditor {
    var document:EditableDocument
    let paneID:String
    let scroll=NSScrollView()
    private let text=EditingTextView()
    private let store:WorkspaceStore
    private let closed:()->Void
    private var confirmation:NoticeWindow?
    init(document:EditableDocument,paneID:String,store:WorkspaceStore,closed:@escaping ()->Void) {
        self.document=document; self.paneID=paneID; self.store=store; self.closed=closed
        scroll.hasVerticalScroller=true; scroll.autohidesScrollers=true; scroll.drawsBackground=false
        text.identifier=NSUserInterfaceItemIdentifier("sting.document")
        text.isRichText=false; text.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        text.drawsBackground=false; text.textColor = .labelColor; text.insertionPointColor = .systemTeal
        text.string=document.originalText; text.isVerticallyResizable=true; text.isHorizontallyResizable=false
        text.textContainer?.widthTracksTextView=true; text.textContainerInset=NSSize(width:16,height:12)
        text.allowsUndo=true; text.isAutomaticQuoteSubstitutionEnabled=false; text.isAutomaticDashSubstitutionEnabled=false
        scroll.documentView=text; text.escape={ [weak self] in self?.leave() }
    }
    func focus(in parent:NSView) { parent.window?.makeFirstResponder(text) }
    func layout(_ frame:NSRect) {
        scroll.frame=frame; text.frame.size.width=scroll.contentSize.width
        text.minSize=NSSize(width:0,height:scroll.contentSize.height)
    }
    var isDirty:Bool { text.string != document.originalText }
    func save(closeAfter:Bool=false,completion:(()->Void)?=nil) {
        let content=text.string
        Task {
            if document.path != nil && store.approvalMode == .ask {
                guard await store.approve(title:"Save file?",message:"Write your edits to \(document.path ?? "this file")?") else { return }
            }
            do { document=try await store.saveDocument(document,text:content); if closeAfter { close() }; completion?() }
            catch is CancellationError {} catch { store.error=error.localizedDescription }
        }
    }
    func prepareToClose(onReady:@escaping ()->Void)->Bool {
        guard isDirty else { return true }
        do {
            confirmation=try NoticeWindow(title:"Save changes?",message:"Your edits have not been saved.",choices:["Save","Keep editing","Discard"]) { [weak self] choice in
                if choice==0 { self?.save(closeAfter:true,completion:onReady) }
                else if choice==2 { self?.close(); onReady() }
            }
            confirmation?.showWindow(nil)
        } catch { store.error=error.localizedDescription }
        return false
    }
    func leave() {
        if text.string==document.originalText { close(); return }
        do {
            confirmation=try NoticeWindow(title:"Save changes?",message:"Your changes to \(store.snapshot.node(document.resourceID)?.title ?? "this document") have not been saved.",choices:["Save","Keep editing","Discard"]) { [weak self] choice in
                if choice==0 { self?.save(closeAfter:true) }
                else if choice==2 { self?.close() }
            }
            confirmation?.showWindow(nil)
        } catch { store.error=error.localizedDescription }
    }
    private func close() { scroll.removeFromSuperview(); closed() }
}
