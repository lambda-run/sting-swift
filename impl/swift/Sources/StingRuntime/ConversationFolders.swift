import Foundation
import CryptoKit
import StingProtocol

/// Portable documents beside the recovery snapshot. Owned by the WorkspaceEngine actor.
/// External edits are detected, never silently overwritten or imported into live state.
struct ConversationFolders {
    let directory:URL
    private struct Entry:Codable { var path:String; var digest:String }
    private struct Index:Codable { var version=1; var conversations:[String:Entry]=[:] }
    private func digest(_ data:Data)->String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
    private func safeURL(_ path:String) throws -> URL {
        let parts=path.split(separator:"/",omittingEmptySubsequences:false)
        guard !parts.isEmpty,parts.allSatisfy({!$0.isEmpty && $0 != "." && $0 != ".."}),!path.hasPrefix("/") else {
            throw WorkspaceError.invalid("Invalid conversation folder path")
        }
        return directory.appendingPathComponent(path,isDirectory:true)
    }
    func write(_ snapshot:WorkspaceSnapshot) throws { var ignored:[TrashedItem]=[]; try write(snapshot,trashed:&ignored) }
    func write(_ snapshot:WorkspaceSnapshot,trashed:inout [TrashedItem]) throws {
        let roots=ConversationDocument.roots(in:snapshot), fm=FileManager.default
        let indexURL=directory.appendingPathComponent("index.json")
        let previous:Index
        if fm.fileExists(atPath:indexURL.path) { previous=try WireCodec.decoder().decode(Index.self,from:Data(contentsOf:indexURL)) }
        else { previous=Index() }
        guard !roots.isEmpty || !previous.conversations.isEmpty else { return }
        try fm.createDirectory(at:directory,withIntermediateDirectories:true)
        var next=Index()
        struct Write { let file:URL; let data:Data; let oldFolder:URL? }
        var writes:[Write]=[]
        let encoder=WireCodec.encoder(); encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        for root in roots.sorted(by:{snapshot.ancestors(of:$0.id).count<snapshot.ancestors(of:$1.id).count}) {
            let document=ConversationDocument.make(root:root,snapshot:snapshot)
            let prior=previous.conversations[root.id]
            let slug=String(root.title.lowercased().map { $0.isLetter || $0.isNumber ? $0:"-" }.prefix(40)).trimmingCharacters(in:CharacterSet(charactersIn:"-"))
            let identity=digest(Data(root.id.utf8)).prefix(16)
            let component=prior?.path.split(separator:"/").last.map(String.init) ?? ((slug.isEmpty ? "chat":slug)+"--"+identity)
            let parent=document.parentConversationID.flatMap { next.conversations[$0]?.path }
            let relative=parent.map { $0+"/"+component } ?? component
            let folder=try safeURL(relative)
            let oldFolder=try prior.flatMap { $0.path != relative ? try safeURL($0.path):nil }
            let existingFolder=oldFolder.flatMap { fm.fileExists(atPath:$0.path) ? $0:nil } ?? folder
            let existingFile=existingFolder.appendingPathComponent("conversation.json")
            let file=folder.appendingPathComponent("conversation.json"), data=try encoder.encode(document)
            if let current=try? Data(contentsOf:existingFile) {
                guard current==data || prior?.digest==digest(current) else {
                    throw WorkspaceError.invalid("External edits found in \(existingFile.path). Saved workspace is intact; import or move this file before exporting again.")
                }
            }
            writes.append(Write(file:file,data:data,oldFolder:oldFolder))
            next.conversations[root.id]=Entry(path:relative,digest:digest(data))
        }
        // Validate all documents before any file is changed, so a conflict cannot partially export other chats.
        for write in writes {
            let folder=write.file.deletingLastPathComponent()
            if let old=write.oldFolder,fm.fileExists(atPath:old.path),!fm.fileExists(atPath:folder.path) {
                try fm.createDirectory(at:folder.deletingLastPathComponent(),withIntermediateDirectories:true)
                try fm.moveItem(at:old,to:folder)
            }
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            if (try? Data(contentsOf:write.file)) != write.data { try write.data.write(to:write.file,options:.atomic) }
        }
        // Removed chats leave the live hierarchy but remain recoverable in a dedicated trash folder.
        let removed=previous.conversations.filter { next.conversations[$0.key]==nil }
        for (_,entry) in removed.sorted(by:{$0.value.path.count<$1.value.path.count}) {
            let source=try safeURL(entry.path)
            guard fm.fileExists(atPath:source.path) else { continue }
            trashed.append(try LocalTrash.move(source))
        }
        try encoder.encode(next).write(to:indexURL,options:.atomic)
    }
}
