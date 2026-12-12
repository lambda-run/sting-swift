/// Canonical wire names for built-in tools. Third-party tools remain open strings.
public enum BuiltinAction: String, CaseIterable, Sendable {
    case resourceList = "resource_list"
    case agentSend = "agent_send"
    case agentDelegate = "agent_delegate"
    case agentJoin = "agent_join"
    case taskStart = "task_start"
    case taskList = "task_list"
    case taskStatus = "task_status"
    case taskStop = "task_stop"
    case taskContinue = "task_continue"
    case webFetch = "web_fetch"
    case askLocalModel = "ask_local_model"
    case resourceRead = "resource_read"
    case resourceDiscover = "resource_discover"
    case resourceRename = "resource_rename"
    case chatPin = "chat_pin"
    case resourceRemove = "resource_remove"
    case fileEdit = "file_edit"
    case commandRun = "shell_run"
    case shellStart = "shell_start"
    case shellInput = "shell_input"
    case conversationCreate = "conversation_create"
    case sshConnect = "ssh_connect"
    case uiOpen = "ui_open"
    case uiArrange = "ui_arrange"
    case columnSet = "column_set"
    case columnRemove = "column_remove"
    private static let legacyShellRun = "command_run"

    public static func resolve(_ name: String) -> Self? {
        name == legacyShellRun ? .commandRun : Self(rawValue: name)
    }

    public enum Category: String, CaseIterable, Sendable {
        case shell = "Shell"
        case workspace = "Files and workspace"
        case network = "Network"
        case agents = "Agents and conversations"
        case interface = "Interface"
        case extensions = "Extensions"
    }

    public var category: Category {
        switch self {
        case .commandRun, .shellStart, .shellInput: .shell
        case .resourceRead, .resourceList, .resourceDiscover, .resourceRename, .resourceRemove, .fileEdit: .workspace
        case .webFetch, .sshConnect: .network
        case .agentSend, .agentDelegate, .agentJoin, .askLocalModel, .conversationCreate,
            .taskStart, .taskList, .taskStatus, .taskStop, .taskContinue: .agents
        case .chatPin, .uiOpen, .uiArrange, .columnSet, .columnRemove: .interface
        }
    }

    public var title: String {
        switch self {
        case .resourceList: "List resources"
        case .agentSend: "Send to agent"
        case .agentDelegate: "Delegate to agent"
        case .agentJoin: "Join delegations"
        case .taskStart: "Start task"
        case .taskList: "List tasks"
        case .taskStatus: "Check task status"
        case .taskStop: "Stop task"
        case .taskContinue: "Continue task"
        case .webFetch: "Fetch URL"
        case .askLocalModel: "Ask LocalModel"
        case .resourceRead: "Read resource"
        case .resourceDiscover: "Browse directory"
        case .resourceRename: "Rename resource"
        case .chatPin: "Pin chat output"
        case .resourceRemove: "Remove saved items"
        case .fileEdit: "Edit file"
        case .commandRun: "Run command"
        case .shellStart: "Start terminal"
        case .shellInput: "Send terminal input"
        case .conversationCreate: "Create conversation"
        case .sshConnect: "Connect SSH"
        case .uiOpen: "Open view"
        case .uiArrange: "Arrange panes"
        case .columnSet: "Configure column"
        case .columnRemove: "Remove column"
        }
    }
}
