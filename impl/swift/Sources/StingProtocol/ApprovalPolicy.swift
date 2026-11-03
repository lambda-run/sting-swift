import Foundation

public enum ApprovalMode:String,Codable,CaseIterable,Sendable {
    case ask,automatic
    public var title:String { self == .ask ? "Ask for approval":"Approve for me" }
    public var detail:String { self == .ask ? "Ask before the AI changes files or runs commands.":"Allow routine AI workspace actions; ask before file changes or commands." }
    /// Deliberately conservative. This is a policy gate, not a shell sandbox.
    public func requiresShellApproval(_ command:String,remote:Bool=false)->Bool {
        if self == .ask { return true }
        guard command.rangeOfCharacter(from:CharacterSet(charactersIn:";|&<>`$\\\n\r(){}")) == nil else { return true }
        let parts=command.split(whereSeparator:{$0.isWhitespace})
        guard let first=parts.first else { return true }
        // date accepts clock-setting arguments on macOS and Linux; only its bare read is automatic.
        if first=="date" { return parts.count != 1 }
        return !["pwd","ls","uname","whoami","uptime"].contains(String(first))
    }
}
