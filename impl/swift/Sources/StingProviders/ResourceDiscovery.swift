import Foundation
import CryptoKit
import Darwin
import StingProtocol

public protocol ResourceProvider:Sendable {
    func children(of resource:ResourceNode) async throws -> [ResourceNode]
}

public struct LocalMachineDiscovery: Sendable {
    public init() {}
    public func machine(parentID: String) -> ResourceNode {
        ResourceNode(parentID: parentID, title: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
                     content: .machine(host: .local))
    }
}

public struct LocalFilesProvider:ResourceProvider {
    public init() {}
    public func children(of resource:ResourceNode) async throws -> [ResourceNode] {
        let path:String
        switch resource.content {
        case .project(let value),.directory(let value): path=value
        default: return []
        }
        let urls=try FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:path),includingPropertiesForKeys:[.isDirectoryKey,.isSymbolicLinkKey,.isHiddenKey])
        return urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.map { url in
            let values=try? url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey,.isHiddenKey])
            var directory=ObjCBool(values?.isDirectory==true)
            if values?.isSymbolicLink==true { _=FileManager.default.fileExists(atPath:url.path,isDirectory:&directory) }
            let content:NodeContent=directory.boolValue ? .directory(path:url.path):.artifact(path:url.path)
            // Browsing a mount is a projection of the filesystem, distinct from project shortcuts.
            let id=resource.id.hasPrefix("filesystem:") ? "filesystem:"+Self.id(resource.id+"\0"+url.path):Self.id(url.path)
            var node=ResourceNode(id:id,parentID:resource.id,title:url.lastPathComponent,content:content)
            node.isHidden=values?.isHidden==true || url.lastPathComponent.hasPrefix(".")
            return node
        }
    }
    public static func roots(home:URL,parentID:String)->[ResourceNode] {
        let volume=URL(fileURLWithPath:"/")
        let name=(try? volume.resourceValues(forKeys:[.volumeNameKey]))?.volumeName ?? "Macintosh HD"
        return [(home,"Home"),(volume,name)].map { url,title in
            ResourceNode(id:"filesystem:"+id(url.path),parentID:parentID,title:title,content:.directory(path:url.path))
        }
    }
    public static func id(_ path:String)->String { "file:"+SHA256.hash(data:Data(path.utf8)).prefix(12).map { String(format:"%02x",$0) }.joined() }
    public static func projects(home:URL,parentID:String)->[ResourceNode] {
        var candidates=Set<URL>()
        for folder in ["Developer","Projects","Code","Desktop"] {
            let root=home.appendingPathComponent(folder)
            let children=(try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:[.isDirectoryKey],options:[.skipsHiddenFiles])) ?? []
            for child in children.prefix(100) {
                if [".git","Package.swift","go.mod","package.json","pyproject.toml","Cargo.toml"].contains(where:{ FileManager.default.fileExists(atPath:child.appendingPathComponent($0).path) }) { candidates.insert(child) }
            }
        }
        return candidates.sorted { $0.path < $1.path }.prefix(50).map {
            ResourceNode(id:Self.id($0.path),parentID:parentID,title:$0.lastPathComponent,content:.project(path:$0.path))
        }
    }
}

public struct SSHDiscovery:ResourceProvider {
    public let config:URL
    public init(config:URL=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")) { self.config=config }
    public func children(of resource:ResourceNode) async throws -> [ResourceNode] {
        guard resource.content.isLocalMachine else { return [] }
        return try aliases().map { ResourceNode(id:"ssh:"+$0,parentID:resource.id,title:$0,content:.machine(host:MachineAddress(rawValue:$0))) }
    }
    public func aliases() throws -> [String] {
        var visited=Set<String>(),hosts=Set<String>()
        let base=config.deletingLastPathComponent()
        func visit(_ url:URL,depth:Int) throws {
            guard depth<8,visited.count<32,visited.insert(url.standardizedFileURL.path).inserted,
                  FileManager.default.fileExists(atPath:url.path) else { return }
            let data=try Data(contentsOf:url)
            guard data.count<1_048_576,let text=String(data:data,encoding:.utf8) else { return }
            let expression=try NSRegularExpression(pattern:"\"[^\"]*\"|'[^']*'|[^\\s]+")
            for raw in text.components(separatedBy:.newlines) {
                let line=String(raw.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false).first ?? "")
                let ns=line as NSString
                let tokens=expression.matches(in:line,range:NSRange(location:0,length:ns.length)).map { ns.substring(with:$0.range).trimmingCharacters(in:CharacterSet(charactersIn:"\"'")) }
                guard let directive=tokens.first?.lowercased() else { continue }
                if directive=="host" {
                    for host in tokens.dropFirst() where !host.hasPrefix("-") && host.rangeOfCharacter(from:CharacterSet(charactersIn:"*?[]!"))==nil { hosts.insert(host) }
                } else if directive=="include" {
                    for pattern in tokens.dropFirst() {
                        let expanded=(pattern as NSString).expandingTildeInPath
                        let target=expanded.hasPrefix("/") ? URL(fileURLWithPath:expanded):base.appendingPathComponent(expanded)
                        let entries=(try? FileManager.default.contentsOfDirectory(at:target.deletingLastPathComponent(),includingPropertiesForKeys:nil)) ?? []
                        for entry in entries where fnmatch(target.lastPathComponent,entry.lastPathComponent,0)==0 { try visit(entry,depth:depth+1) }
                    }
                }
            }
        }
        try visit(config,depth:0); return hosts.sorted()
    }
}

public struct SSHCommandProvider:CommandProvider {
    public let alias:String
    public init(alias:String) { self.alias=alias }
    public func execute(command:String,directory:String)->AsyncThrowingStream<ProcessEvent,Error> {
        let reuse=(try? Self.connectionOptions()) ?? []
        let arguments=["-T","-o","BatchMode=yes","-o","ConnectTimeout=8","-o","StrictHostKeyChecking=yes"]+reuse+["--",alias,Self.remoteScript(command:command,directory:directory)]
        let invocation="exec /usr/bin/ssh "+arguments.map(Self.quote).joined(separator:" ")
        return LocalProcessProvider().execute(command:invocation,directory:"/")
    }
    /// OpenSSH owns connection sharing. Keep sockets short, private and outside the workspace.
    /// A failed check falls back to a fresh connection, never to an untrusted shared socket.
    public static func connectionOptions(directory:URL=URL(fileURLWithPath:"/tmp/sting-ssh-\(getuid())")) throws -> [String] {
        let fm=FileManager.default
        if !fm.fileExists(atPath:directory.path) {
            do { try fm.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700]) }
            catch { if !fm.fileExists(atPath:directory.path) { throw error } }
        }
        let attributes=try fm.attributesOfItem(atPath:directory.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              (attributes[.ownerAccountID] as? NSNumber)?.uint32Value==getuid(),
              let mode=attributes[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0,
              directory.path.utf8.count+44<104 else { throw WorkspaceError.invalid("SSH socket directory is not private") }
        return ["-o","ControlMaster=auto","-o","ControlPersist=60","-o","ControlPath="+directory.appendingPathComponent("%C").path]
    }
    public static func remoteScript(command:String,directory:String)->String {
        let target:String
        if directory=="." || directory=="~" { target="\"$HOME\"" }
        else if directory.hasPrefix("~/") { target="\"$HOME\"/"+quote(String(directory.dropFirst(2))) }
        else { target=quote(directory) }
        return "cd -- "+target+" && "+command
    }
    public static func quote(_ value:String)->String { "'"+value.replacingOccurrences(of:"'",with:"'\\''")+"'" }
}
