import Foundation

/// A directory belongs to the nearest machine, not to whichever UI opened the composer.
public struct CommandLocation: Sendable, Equatable {
    public let host: String?
    public let directory: String
    public var targetID: String? = nil
    public var isRemote: Bool { host != nil }
    /// Resolve only live machine identities before executing anything. Display
    /// callers can use `resolve`, but execution must not reinterpret a removed
    /// SSH target as local merely because its host can no longer be found.
    public static func validated(resourceID: String?, index: WorkspaceIndex, localFallback: String)
        throws -> CommandLocation
    {
        if let resourceID, index.node(resourceID) == nil {
            throw WorkspaceError.invalid("The execution resource no longer exists.")
        }
        let location = resolve(resourceID: resourceID, index: index, localFallback: localFallback)
        guard let targetID = location.targetID else { return location }
        guard let target = index.node(targetID), case .machine(let host) = target.content else {
            throw WorkspaceError.invalid(
                "The execution machine no longer exists. Select a machine again.")
        }
        let expectedHost = host.isLocal ? nil : host.rawValue
        guard location.host == expectedHost else {
            throw WorkspaceError.invalid("The execution resource does not match its machine.")
        }
        return location
    }

    /// Explicitly addressed machines win. A machine-less group inherits the
    /// initiating chat's scope, even when the model passes the workspace ID.
    public static func actionTarget(
        resourceID: String, context: ActionContext, index: WorkspaceIndex, localFallback: String
    ) throws -> String? {
        let requested = try validated(
            resourceID: resourceID, index: index, localFallback: localFallback)
        if let target = requested.targetID { return target }
        if let target = context.executionTargetID {
            let location = try validated(
                resourceID: target, index: index, localFallback: localFallback)
            guard location.targetID == target else {
                throw WorkspaceError.invalid("Execution target must be a machine.")
            }
            return target
        }
        return try validated(
            resourceID: context.ownerID, index: index, localFallback: localFallback
        ).targetID
    }
    public static func resolve(resourceID: String?, index: WorkspaceIndex, localFallback: String)
        -> CommandLocation
    {
        var current = index.node(resourceID), directory: String?, seen = Set<String>()
        while let node = current, seen.insert(node.id).inserted {
            if let source = node.remoteFileSource {
                let path: String
                switch node.content {
                case .directory(let value), .project(let value): path = value
                case .artifact(let value), .textFile(let value, _):
                    path = URL(fileURLWithPath: value).deletingLastPathComponent().path
                default: path = "."
                }
                return CommandLocation(
                    host: source.host.rawValue, directory: path, targetID: source.machineID)
            }
            if let execution = node.execution {
                let host = index.node(execution.targetID).flatMap { node -> String? in
                    guard case .machine(let host) = node.content, !host.isLocal else { return nil }
                    return host.rawValue
                }
                return CommandLocation(
                    host: host, directory: execution.directory, targetID: execution.targetID)
            }
            if directory == nil {
                switch node.content {
                case .project(let path), .directory(let path): directory = path
                case .artifact(let path), .textFile(let path, _):
                    directory = URL(fileURLWithPath: path).deletingLastPathComponent().path
                default: break
                }
            }
            guard case .machine(let host) = node.content else {
                current = index.node(node.parentID)
                continue
            }
            return CommandLocation(
                host: host.isLocal ? nil : host.rawValue,
                directory: directory ?? (host.isLocal ? localFallback : "."), targetID: node.id)
        }
        return CommandLocation(host: nil, directory: directory ?? localFallback)
    }
}
