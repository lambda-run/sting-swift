import StingProtocol
import OneShotUI

public typealias IconName = OneShotUI.IconName

public extension IconName {
    init(kind: NodeKind) {
        switch kind {
        case .workspace: self = .workspace
        case .project: self = .project
        case .machine: self = .machine
        case .folder: self = .folder
        case .agent: self = .agent
        case .conversation: self = .conversation
        case .message: self = .message
        case .process: self = .process
        case .artifact: self = .artifact
        case .note: self = .note
        }
    }
}
