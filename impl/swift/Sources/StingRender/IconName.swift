import StingProtocol

/// Semantic icons; the macOS adapter alone resolves system symbol names.
public enum IconName:String,Codable,CaseIterable,Sendable {
    case workspace
    case project
    case machine
    case folder
    case agent
    case conversation
    case message
    case process
    case artifact
    case note
    case send
    case stop
    case add
    case close
    case chevronDown
    case chevronRight
    case chart
    case shield
    case hand
    case check
    case microphone
    case search
    case settings
    case bell
    case refresh

    public init(kind:NodeKind) {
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
