import Foundation

public enum ApprovalMode: String, Codable, CaseIterable, Sendable {
    case ask, automatic, yolo
    public var title: String {
        switch self {
        case .ask: "Ask for approval"
        case .automatic: "Approve for me"
        case .yolo: "YOLO"
        }
    }
    public var detail: String {
        switch self {
        case .ask: "Ask before the AI changes files or runs commands."
        case .automatic: "Approve routine work; ask about risky or uncertain actions."
        case .yolo: "Run all AI actions without approval, including destructive commands."
        }
    }
    /// Deliberately conservative. This is a policy gate, not a shell sandbox.
    public func requiresShellApproval(_ command: String, remote: Bool = false) -> Bool {
        if self == .yolo { return false }
        if self == .ask { return true }
        if !remote, ReadOnlyFindCommand.accepts(command) { return false }
        guard command.rangeOfCharacter(from: CharacterSet(charactersIn: ";|&<>`$\\\n\r(){}")) == nil
        else { return true }
        let parts = command.split(whereSeparator: { $0.isWhitespace })
        guard let first = parts.first else { return true }
        // date accepts clock-setting arguments on macOS and Linux; only its bare read is automatic.
        if first == "date" { return parts.count != 1 }
        return !["pwd", "ls", "uname", "whoami", "uptime"].contains(String(first))
    }
}
