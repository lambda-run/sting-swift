import Foundation

public enum TaskVMProvider: String, Codable, CaseIterable, Sendable {
    case freestyle, boat

    public var title: String {
        switch self {
        case .freestyle: "Freestyle"
        case .boat: "Boat"
        }
    }
}

public enum TaskChatCommand: Equatable, Sendable {
    case help, list
    case start(String, TaskVMProvider?)
    case status(String?), open(String?), stop(String?)
    case resume(String, String)
    case invalid

    public static func parse(_ input: String) -> Self? {
        let words = input.split(maxSplits: 2, whereSeparator: \.isWhitespace)
        guard words.first == "/task" else { return nil }
        let action = words.dropFirst().first ?? "help"
        let argument = String(words.dropFirst(2).first ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let id = argument.isEmpty ? nil : argument
        switch action {
        case "help" where id == nil: return .help
        case "list" where id == nil: return .list
        case "status": return .status(id)
        case "open": return .open(id)
        case "stop": return .stop(id)
        case "start":
            let parts = argument.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let first = parts.first else { return .invalid }
            if first == "--vm" {
                let fields = (parts.last ?? "").split(maxSplits: 1, whereSeparator: \.isWhitespace)
                guard fields.count == 2, let provider = TaskVMProvider(rawValue: String(fields[0])) else {
                    return .invalid
                }
                return .start(String(fields[1]), provider)
            }
            return .start(argument, nil)
        case "continue":
            let parts = argument.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { return .invalid }
            return .resume(String(parts[0]), String(parts[1]))
        default: return .invalid
        }
    }
}
