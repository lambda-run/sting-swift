import Foundation
import StingProtocol

/// All wire capabilities enter through the same actor engine used in-process.
public struct DaemonSession:Sendable {
    public let engine:WorkspaceEngine
    public init(engine:WorkspaceEngine) { self.engine=engine }
    public func handle(_ request:WireRequest) async -> WireReply {
        do {
            guard request.version==1 else { throw WorkspaceError.invalid("Unsupported protocol version") }
            guard request.command==nil || request.operation==nil else { throw WorkspaceError.invalid("Send one operation per request") }
            var id:String?,document:EditableDocument?,binary:BinaryDocument?
            if let command=request.command { id=try await engine.send(command) }
            if let operation=request.operation {
                switch operation {
                case .answerHostRequest(let id,let approved): try await engine.answerHostRequest(id:id,approved:approved)
                case .grantFileAccess(let bookmark): try await engine.grantFileAccess(bookmark)
                case .discover(let id): try await engine.discover(id)
                case .openBinary(let id): binary=try await engine.openBinary(id)
                case .saveBinary(let doc,let data): binary=try await engine.saveBinary(doc,data:data)
                case .openDocument(let id): document=try await engine.openDocument(id)
                case .saveDocument(let value,let text): document=try await engine.saveDocument(value,text:text)
                case .configureProxy(let id,let url,let model,let style,let key): try await engine.configureProxy(id:id,baseURL:url,model:model,style:style,key:key)
                case .connectChatGPT(let session): try await engine.connectChatGPT(session:session)
                }
            }
            return WireReply(id:request.id,snapshot:await engine.snapshot(),resourceID:id,document:document,binary:binary)
        } catch { return WireReply(id:request.id,error:error.localizedDescription,errorCode:WorkspaceError.isFileAccessDenied(error) ? "fileAccessDenied":nil) }
    }
}
