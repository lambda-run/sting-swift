import Foundation

public enum ConversationContinuation {
    /// A selected message chooses a branch. A conversation resumes its newest branch.
    /// Tool records and child shells never become conversational history.
    public static func parent(for id:String,snapshot:WorkspaceSnapshot)->String {
        guard let selected=snapshot.node(id) else { return id }
        if selected.content.kind == .process {
            if let root=SessionIdentity.root(for:id,snapshot:snapshot),root != id {
                return latestMessage(from:root,snapshot:snapshot)
            }
            if let sessionID=selected.execution?.sessionID,sessionID != id { return parent(for:sessionID,snapshot:snapshot) }
        }
        func messages(_ parent:String)->[ResourceNode] {
            snapshot.children(of:parent).filter {
                $0.content.kind == .message && $0.actionCall==nil
            }
        }
        if selected.content.kind == .conversation || selected.execution?.isSession==true {
            var current=id,seen=Set<String>()
            while seen.insert(current).inserted,let next=messages(current).max(by:{$0.createdAt<$1.createdAt}) {
                current=next.id
            }
            return current
        }
        guard case .message(.user,_)=selected.content else { return id }
        let answers=messages(id).filter {
            guard case .message(.assistant,_)=$0.content else { return false }
            return $0.status != .running
        }
        guard answers.count==1 else { return id }
        return answers[0].id
    }

    private static func latestMessage(from root:String,snapshot:WorkspaceSnapshot)->String {
        var current=root,seen=Set<String>()
        while seen.insert(current).inserted,let next=snapshot.children(of:current).filter({
            $0.content.kind == .message && $0.actionCall == nil
        }).max(by:{$0.createdAt<$1.createdAt}) { current=next.id }
        return current
    }
}
