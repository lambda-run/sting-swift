import StingProtocol

/// The execution destination, independently of which service supplies the model.
public enum ExecutionStatus: Hashable, Sendable {
    case local
    case ssh(String)
    case multiple(Int)
    case unavailable

    public var label: String {
        switch self {
        case .local: "LOCAL · Sting daemon"
        case .ssh(let host): "SSH · " + host
        case .multiple(let count): "MULTIPLE · \(count) targets"
        case .unavailable: "Target unavailable"
        }
    }

    public static func resolve(
        resourceID: String?, snapshot: WorkspaceSnapshot,
        index: WorkspaceIndex
    ) -> ExecutionStatus {
        func destination(_ id: String?) -> ExecutionStatus {
            guard
                let location = try? CommandLocation.validated(
                    resourceID: id, index: index, localFallback: "")
            else {
                return .unavailable
            }
            return location.host.map { .ssh($0) } ?? .local
        }
        guard let resourceID else { return .local }
        let session = SessionIdentity.root(for: resourceID, snapshot: snapshot, index: index)
        let root = session ?? resourceID
        // Idle persistent shells stay .running too. Only an executing command
        // should override the conversation's destination.
        var pending = [root], seen = Set<String>(), destinations = Set<ExecutionStatus>()
        var actionDestinations = Set<ExecutionStatus>()
        while let id = pending.popLast() {
            guard seen.insert(id).inserted, let node = index.node(id) else { continue }
            if session != nil, id != root, node.content.kind == .conversation { continue }
            if node.status == .running, node.execution != nil, node.execution?.isSession != true {
                destinations.insert(destination(id))
            }
            if node.status == .running, let call = node.actionCall,
                let action = BuiltinAction(rawValue: call.name),
                [.resourceRead, .resourceDiscover, .sshConnect, .commandRun].contains(action),
                let target = call.arguments[ActionField.resourceID.rawValue]?.string
            {
                actionDestinations.insert(destination(target))
            }
            pending.append(contentsOf: index.children(of: id).map(\.id))
        }
        if destinations.isEmpty { destinations = actionDestinations }
        if destinations.count > 1 { return .multiple(destinations.count) }
        return destinations.first ?? destination(resourceID)
    }
}
