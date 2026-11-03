import Foundation

/// A directory belongs to the nearest machine, not to whichever UI opened the composer.
public struct CommandLocation:Sendable,Equatable {
    public let host:String?
    public let directory:String
    public var targetID:String?=nil
    public var isRemote:Bool { host != nil }
    public static func resolve(resourceID:String?,index:WorkspaceIndex,localFallback:String)->CommandLocation {
        var current=index.node(resourceID),directory:String?,seen=Set<String>()
        while let node=current,seen.insert(node.id).inserted {
            if let execution=node.execution {
                let host=index.node(execution.targetID).flatMap { node -> String? in
                    if case .machine(let host)=node.content,!host.isLocal { return host.rawValue }; return nil
                }
                return CommandLocation(host:host,directory:execution.directory,targetID:execution.targetID)
            }
            if directory==nil {
                switch node.content {
                case .project(let path),.directory(let path):directory=path
                case .artifact(let path),.textFile(let path,_):directory=URL(fileURLWithPath:path).deletingLastPathComponent().path
                default:break
                }
            }
            if case .machine(let host)=node.content {
                return CommandLocation(host:host.isLocal ? nil:host.rawValue,directory:directory ?? (host.isLocal ? localFallback:"."),targetID:node.id)
            }
            current=index.node(node.parentID)
        }
        return CommandLocation(host:nil,directory:directory ?? localFallback)
    }
}
