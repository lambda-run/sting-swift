import Foundation

/// Tokens in the user-editable shortcut grammar. Printable keys remain text.
public enum KeyModifier: String, CaseIterable, Sendable {
    case command = "cmd"
    case control = "ctrl"
    case option = "alt"
    case shift
    public init?(token: String) {
        switch token.lowercased() {
        case "cmd", "command": self = .command
        case "ctrl", "control": self = .control
        case "alt", "option": self = .option
        case "shift": self = .shift
        default: return nil
        }
    }
}
public enum NamedKey: String, CaseIterable, Sendable {
    case escape, `return`, tab, up, down, left, right, space, backspace, plus
    public init?(token: String) {
        switch token.lowercased() {
        case "esc": self = .escape
        case "enter": self = .return
        default: self.init(rawValue: token.lowercased())
        }
    }
}

/// Shared representation for JSON bindings and incoming key chords.
struct KeyChord: Hashable, Sendable {
    let modifiers: Set<KeyModifier>
    let key: String

    init(_ text: String) throws {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let rawKey = parts.last, !rawKey.isEmpty else {
            throw WorkspaceError.invalid("Invalid shortcut: \(text)")
        }
        var modifiers = Set<KeyModifier>()
        for token in parts.dropLast() {
            guard let modifier = KeyModifier(token: token) else {
                throw WorkspaceError.invalid("Unknown modifier in \(text)")
            }
            modifiers.insert(modifier)
        }
        let key = NamedKey(token: rawKey)?.rawValue ?? rawKey
        guard key.count == 1 || NamedKey(rawValue: key) != nil else {
            throw WorkspaceError.invalid("Invalid shortcut: \(text)")
        }
        self.modifiers = modifiers
        self.key = key
    }

    var canonical: String {
        (KeyModifier.allCases.filter { modifiers.contains($0) }.map(\.rawValue) + [key])
            .joined(separator: "+")
    }

    var isCount: Bool { modifiers.isEmpty && key.count == 1 && key.first?.isNumber == true }
}

struct KeySequence: Hashable, Sendable {
    let chords: [KeyChord]

    init(_ text: String) throws {
        let parts = text.split(whereSeparator: { $0.isWhitespace })
        guard (1...3).contains(parts.count) else {
            throw WorkspaceError.invalid("Invalid key sequence: \(text)")
        }
        chords = try parts.map { try KeyChord(String($0)) }
    }

    var canonical: String { chords.map(\.canonical).joined(separator: " ") }

    func conflicts(with other: Self) -> Bool {
        // A complete shortcut must not swallow another shortcut's prefix.
        zip(chords, other.chords).allSatisfy { $0 == $1 }
    }
}
