import Foundation
import StingProtocol

/// The actor owns the process and pending RPCs. Blocking pipe reads run off the actor.
private actor StdioTransport {
    private var process:Process?
    private var input:FileHandle?
    private var reader:Task<Void,Never>?
    private var pending:[String:CheckedContinuation<WireReply,Error>]=[:]
    func start(executable:URL,arguments:[String]) throws {
        let process=Process(),stdin=Pipe(),stdout=Pipe()
        process.executableURL=executable; process.arguments=arguments
        process.standardInput=stdin; process.standardOutput=stdout; process.standardError=FileHandle.standardError
        try process.run(); self.process=process; input=stdin.fileHandleForWriting
        let output=stdout.fileHandleForReading
        reader=Task.detached { [weak self] in
            var buffer=Data()
            do {
                while true {
                    let chunk=output.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    guard buffer.count<=16*1024*1024 else { throw WorkspaceError.invalid("Daemon response exceeded 16 MiB") }
                    while let newline=buffer.firstIndex(of:10) {
                        let line=Data(buffer.prefix(upTo:newline)); buffer.removeSubrange(...newline)
                        await self?.received(line)
                    }
                }
                await self?.failed("The daemon connection closed.")
            } catch { await self?.failed(error.localizedDescription) }
        }
    }
    func request(_ request:WireRequest) async throws -> WireReply {
        guard let input,process?.isRunning==true else { throw WorkspaceError.invalid("The daemon is not running") }
        let data=try WireCodec.encoder().encode(request)+Data([10])
        let timeout=Task { try? await Task.sleep(for:.seconds(15)); if !Task.isCancelled { self.expire(request.id) } }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending[request.id]=continuation
            do { try input.write(contentsOf:data) }
            catch { pending.removeValue(forKey:request.id)?.resume(throwing:error) }
        }
    }
    private func expire(_ id:String) { pending.removeValue(forKey:id)?.resume(throwing:WorkspaceError.invalid("The daemon did not respond within 15 seconds.")) }
    private func received(_ line:Data) {
        do {
            let reply=try WireCodec.decoder().decode(WireReply.self,from:line)
            pending.removeValue(forKey:reply.id)?.resume(returning:reply)
        } catch { failed("The daemon sent an invalid response.") }
    }
    private func failed(_ message:String) {
        let waiters=pending; pending.removeAll()
        for continuation in waiters.values { continuation.resume(throwing:WorkspaceError.invalid(message)) }
    }
    func stop() {
        try? input?.close(); input=nil
        if process?.isRunning==true { process?.terminate() }
        reader?.cancel(); reader=nil; process=nil
        failed("The daemon was stopped.")
    }
}

public actor StdioWorkspaceClient:WorkspaceClient {
    private let transport=StdioTransport()
    private var polling:Task<Void,Never>?
    private var listeners:[UUID:AsyncStream<WorkspaceSnapshot>.Continuation]=[:]
    private var latest:WorkspaceSnapshot?
    private var failure:String?
    public init() {}
    public func start(executable:URL,arguments:[String]) async throws { try await transport.start(executable:executable,arguments:arguments) }
    private func call(command:WorkspaceCommand?=nil,operation:RuntimeOperation?=nil) async throws -> WireReply {
        let reply=try await transport.request(WireRequest(id:UUID().uuidString,command:command,operation:operation))
        if let error=reply.error {
            if reply.errorCode == .fileAccessDenied { throw WorkspaceError.fileAccessDenied(error) }; throw WorkspaceError.invalid(error)
        }
        if let snapshot=reply.snapshot,snapshot.revision >= (latest?.revision ?? -1) {
            latest=snapshot
            for listener in listeners.values { listener.yield(snapshot) }
        }
        return reply
    }
    public func send(_ command:WorkspaceCommand) async throws -> String? { try await call(command:command).resourceID }
    public func answerHostRequest(id:String,approved:Bool) async throws { _=try await call(operation:.answerHostRequest(id:id,approved:approved)) }
    public func grantFileAccess(_ bookmark:Data) async throws { _=try await call(operation:.grantFileAccess(bookmark:bookmark)) }
    public func discover(_ id:String) async throws { _ = try await call(operation:.discover(id:id)) }
    public func openBinary(_ id:String) async throws -> BinaryDocument {
        guard let value=try await call(operation:.openBinary(id:id)).binary else { throw WorkspaceError.invalid("No binary document returned") }; return value
    }
    public func saveBinary(_ document:BinaryDocument,data:Data) async throws -> BinaryDocument {
        guard let value=try await call(operation:.saveBinary(document:document,data:data)).binary else { throw WorkspaceError.invalid("No binary document returned") }; return value
    }
    public func openDocument(_ id:String) async throws -> EditableDocument? { try await call(operation:.openDocument(id:id)).document }
    public func saveDocument(_ document:EditableDocument,text:String) async throws -> EditableDocument {
        guard let result=try await call(operation:.saveDocument(document:document,text:text)).document else { throw WorkspaceError.invalid("Daemon did not return the saved document") }; return result
    }
    public func configureProxy(id:String,baseURL:String,model:String,style:ProviderFormat,key:String) async throws { _ = try await call(operation:.configureProxy(id:id,baseURL:baseURL,model:model,style:style,key:key)) }
    public func connectChatGPT(session:ChatGPTSession) async throws { _ = try await call(operation:.connectChatGPT(session:session)) }
    public func lastError() -> String? { failure }
    public func snapshots()->AsyncStream<WorkspaceSnapshot> {
        let id=UUID()
        let stream=AsyncStream<WorkspaceSnapshot>(bufferingPolicy:.bufferingNewest(1)) { continuation in
            listeners[id]=continuation; if let latest { continuation.yield(latest) }
            continuation.onTermination={ @Sendable [weak self] _ in Task { await self?.remove(id) } }
        }
        if polling==nil { polling=Task { [weak self] in
            while !Task.isCancelled {
                do { _ = try await self?.call() }
                catch { await self?.record(error.localizedDescription); break }
                try? await Task.sleep(for:.milliseconds(300))
            }
        } }
        return stream
    }
    private func record(_ error:String) { failure=error }
    private func remove(_ id:UUID) { listeners.removeValue(forKey:id) }
    public func shutdown() async {
        polling?.cancel(); polling=nil
        for listener in listeners.values { listener.finish() }; listeners.removeAll()
        await transport.stop()
    }
}
