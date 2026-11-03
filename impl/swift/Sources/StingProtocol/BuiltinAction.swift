/// Canonical wire names for built-in tools. Third-party tools remain open strings.
public enum BuiltinAction:String,CaseIterable,Sendable {
    case resourceList="resource_list"
    case resourceRead="resource_read"
    case resourceRename="resource_rename"
    case resourceRemove="resource_remove"
    case fileEdit="file_edit"
    case commandRun="command_run"
    case sshConnect="ssh_connect"
    case uiOpen="ui_open"
    public var title:String {
        switch self {
        case .resourceList:"List resources"
        case .resourceRead:"Read resource"
        case .resourceRename:"Rename resource"
        case .resourceRemove:"Remove saved items"
        case .fileEdit:"Edit file"
        case .commandRun:"Run command"
        case .sshConnect:"Connect SSH"
        case .uiOpen:"Open view"
        }
    }
}
