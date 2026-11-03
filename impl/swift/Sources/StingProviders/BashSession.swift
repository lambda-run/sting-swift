import Foundation
import StingProtocol
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum ShellEvent:Sendable {
    case started(String,String)
    case output(String?,Data)
    case completed(String,Int32,String)
    case ready(String)
    case exited(Int32,String?)
}

/// A real Bash process owns cwd, exports and functions. Commands are serialized;
/// random framed records separate output from completion without parsing prompts.
/// This is a command session, not a PTY: commands cannot read terminal input.
public actor BashSession {
    public nonisolated let events:AsyncStream<ShellEvent>
    private let continuation:AsyncStream<ShellEvent>.Continuation
    private let marker=UUID().uuidString
    private var process:Process?
    private var input:FileHandle?
    private var reader:Task<Void,Never>?
    private var pending:[(String,String)]=[]
    private var active:String?
    private var buffer=Data()
    private var closed=false
    private var ready=false
    private var directory="/"
    public init() {
        (events,continuation)=AsyncStream.makeStream(bufferingPolicy:.bufferingOldest(256))
    }
    public func start(host:String?,directory:String) throws {
        guard process==nil,!closed else { throw WorkspaceError.invalid("Shell has already started.") }
        let task=Process(),incoming=Pipe(),outgoing=Pipe()
        if let host {
            task.executableURL=URL(fileURLWithPath:"/usr/bin/ssh")
            task.arguments=["-T","-o","BatchMode=yes","-o","ConnectTimeout=8","-o","StrictHostKeyChecking=yes"]
                + ((try? SSHCommandProvider.connectionOptions()) ?? [])
                + ["--",host,SSHCommandProvider.remoteScript(command:"exec bash --noprofile --norc",directory:directory)]
        } else {
            task.executableURL=URL(fileURLWithPath:"/bin/bash")
            task.arguments=["--noprofile","--norc"]
            task.currentDirectoryURL=URL(fileURLWithPath:directory)
        }
        task.standardInput=incoming; task.standardOutput=outgoing; task.standardError=outgoing
        try task.run()
        process=task; input=incoming.fileHandleForWriting
        try incoming.fileHandleForReading.close(); try outgoing.fileHandleForWriting.close()
        let output=outgoing.fileHandleForReading
        reader=Task.detached { [weak self] in
            while true {
                let data=output.availableData
                if data.isEmpty { break }
                await self?.consume(data)
            }
            try? output.close()
            task.waitUntilExit()
            await self?.ended(task.terminationStatus)
        }
        try write(record(id:"ready",status:"0"))
    }
    public func enqueue(id:String,command:String) async throws {
        guard !closed else { throw WorkspaceError.invalid("Shell has ended. Open a new shell to continue.") }
        guard command.utf8.count<=65_536,!command.contains("\0") else { throw WorkspaceError.invalid("Shell command exceeds 64 KiB or contains NUL.") }
        guard pending.count<64 else { throw WorkspaceError.invalid("Shell queue is full. Wait for pending commands.") }
        pending.append((id,command)); try await advance()
    }
    private func advance() async throws {
        guard ready,active==nil,!pending.isEmpty,!closed else { return }
        let (id,command)=pending.removeFirst(); active=id
        await emit(.started(id,directory))
        guard !closed else { throw CancellationError() }
        // Redirect eval's stdin so a command cannot consume subsequent protocol frames.
        try write("eval "+SSHCommandProvider.quote(command)+" </dev/null\n"+record(id:id,status:"$?"))
    }
    private func record(id:String,status:String)->String {
        "builtin printf '\\036"+marker+"\\t"+id+"\\t%s\\t%s\\037' \""+status+"\" \"$PWD\"\n"
    }
    private func write(_ text:String) throws { try input?.write(contentsOf:Data(text.utf8)) }
    private func consume(_ data:Data) async {
        buffer.append(data)
        let prefix=Data(([0x1e]+Array((marker+"\t").utf8)))
        while !buffer.isEmpty {
            guard let range=buffer.range(of:prefix) else {
                // Retain only a possible split prefix, not an unbounded line.
                var retained=0
                for count in 1..<min(prefix.count,buffer.count+1) where buffer.suffix(count).elementsEqual(prefix.prefix(count)) { retained=count }
                let count=buffer.count-retained
                if count>0 { await emit(.output(active,Data(buffer.prefix(count)))); buffer=Data(buffer.dropFirst(count)) }
                return
            }
            if range.lowerBound>buffer.startIndex {
                await emit(.output(active,Data(buffer[..<range.lowerBound])))
                buffer=Data(buffer[range.lowerBound...])
            }
            guard let end=buffer.firstIndex(of:0x1f) else { return }
            let fields=String(decoding:buffer[prefix.count..<end],as:UTF8.self).split(separator:"\t",maxSplits:2,omittingEmptySubsequences:false)
            buffer=Data(buffer.dropFirst(end+1))
            guard fields.count==3,let status=Int32(fields[1]) else { continue }
            let id=String(fields[0]),directory=String(fields[2])
            if directory.hasPrefix("/") { self.directory=directory }
            if id=="ready" { ready=true; await emit(.ready(directory)) }
            else if id==active { await emit(.completed(id,status,directory)); active=nil }
            do { try await advance() } catch { close() }
        }
    }
    private func ended(_ status:Int32) async {
        if !buffer.isEmpty { await emit(.output(active,buffer)); buffer.removeAll() }
        closed=true; process=nil; try? input?.close(); input=nil
        await emit(.exited(status,active)); continuation.finish()
    }
    private func emit(_ event:ShellEvent) async {
        while case .dropped = continuation.yield(event) {
            if Task.isCancelled { return }
            try? await Task.sleep(for:.milliseconds(5))
        }
    }
    public func close() {
        guard !closed else { return }; closed=true
        pending.removeAll(); try? input?.close(); input=nil
        if let process,process.isRunning {
            let pid=process.processIdentifier
            // Foundation gives each spawned process a group. Verify ownership first;
            // never signal Sting's own group. The group includes foreground children.
            if getpgid(pid)==pid { _=kill(-pid,SIGTERM) }
            else { process.terminate() }
        }
    }
}
