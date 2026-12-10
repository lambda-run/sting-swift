import Foundation
import StingProviders

public enum InputRoute: String, Sendable { case shell, model }

/// Syntax alone is insufficient: "write a poem" is valid shell grammar too.
/// Resolve commands without executing the input; unmatched text belongs to the model.
public enum InputRouter {
    private static let keywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "case", "esac", "for", "select", "while",
        "until", "do", "done", "in", "function", "time", "coproc", "{", "}", "(", ")", "[[", "]]",
        "repeat", "foreach", "end", "nocorrect", "noglob",
    ]
    private static let builtins: Set<String> = [
        ":", ".", "alias", "bg", "bind", "break", "builtin", "caller", "cd", "command",
        "compgen", "complete", "compopt", "continue", "declare", "dirs", "disown", "echo",
        "enable", "eval", "exec", "exit", "export", "false", "fc", "fg", "getopts", "hash",
        "help", "history", "jobs", "kill", "let", "local", "logout", "mapfile", "popd",
        "printf", "pushd", "pwd", "read", "readarray", "readonly", "return", "set", "shift",
        "shopt", "source", "suspend", "test", "times", "trap", "true", "type", "typeset",
        "ulimit", "umask", "unalias", "unset", "wait", "which", "where", "whence", "[",
        "autoload", "disable", "emulate", "functions", "print", "rehash", "setopt",
        "unfunction", "unsetopt", "zle", "zmodload",
    ]
    public static func route(
        _ input: String,
        path: String = ProcessInfo.processInfo.environment["PATH"]
            ?? "/usr/bin:/bin:/usr/sbin:/sbin",
        directory: String = FileManager.default.currentDirectoryPath, prefersModel: Bool = false
    ) -> InputRoute {
        let intent = intent(for: input, prefersModel: prefersModel)
        guard case .lookup(let command) = intent else {
            return intent == .shell ? .shell : .model
        }
        if command.contains("/") {
            let expanded = (command as NSString).expandingTildeInPath
            let file = expanded.hasPrefix("/") ? expanded
                : URL(fileURLWithPath: directory).appendingPathComponent(expanded).path
            return isExecutable(file) ? .shell : .model
        }
        for folder in path.components(separatedBy: ":") {
            let base = folder.hasPrefix("/") ? folder
                : URL(fileURLWithPath: directory).appendingPathComponent(folder).path
            if isExecutable(URL(fileURLWithPath: base).appendingPathComponent(command).path) {
                return .shell
            }
        }
        return .model
    }

    private enum Intent: Equatable { case shell, model, lookup(String) }

    private static func intent(for input: String, prefersModel: Bool) -> Intent {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty, !input.contains("\0") else { return .model }
        // Preserve shell negation, rather than treating ! as an app-specific prefix.
        if input.hasPrefix("!") { return .shell }
        if prefersModel { return .model }
        let command = commandWord(in: input)
        if keywords.contains(command) || input.hasPrefix("#") || input.hasPrefix("(")
            || command.range(of: #"^[A-Za-z_][A-Za-z0-9_]*="#, options: .regularExpression) != nil
            || command.range(of: #"^[A-Za-z_][A-Za-z0-9_]*\(\)$"#, options: .regularExpression) != nil
            || ["command", "builtin", "exec", "eval"].contains(command)
        { return .shell }
        let lower = input.lowercased()
        if ["hi", "hello", "hey"].contains(where: { lower == $0 || lower.hasPrefix($0 + " ") || lower.hasPrefix($0 + ",") || lower.hasPrefix($0 + "!") }) {
            return .model
        }
        let naturalPrefixes = [
            "what ", "how ", "why ", "where is ", "where are ", "when ", "who ",
            "can you ", "could you ", "would you ", "please ", "tell me ", "explain ",
            "i want ", "i need ", "help me ", "write a story", "write a poem",
            "make me ", "show me ", "find me ", "create a ", "create an ", "fix this ",
            "fix the ", "add a ", "add an ", "build me ", "summarize ", "review the ",
        ]
        if naturalPrefixes.contains(where: {
            lower == $0.trimmingCharacters(in: .whitespaces) || lower.hasPrefix($0)
        }) { return .model }
        if asksForHelp(input, command: command) { return .model }
        if builtins.contains(command) { return .shell }
        return .lookup(command)
    }

    /// A bare name may be an alias, function, or executable on the target machine.
    public static func shellLookupName(_ input: String) -> String? {
        guard case .lookup(let name) = intent(for: input, prefersModel: false),
            !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) })
        else { return nil }
        return name
    }

    public static func isPartialCommand(_ text: String) -> Bool {
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace }) else { return false }
        return shellLookupName(text) != nil || text.hasPrefix("./") || text.hasPrefix("../")
            || text.hasPrefix("/") || text.hasPrefix("~/")
    }

    /// Syntax validation is parse-only and runs on submission, never on every keystroke.
    public static func resolvedRoute(
        _ input: String, configuration: ShellConfiguration = .user,
        path: String = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin",
        directory: String = FileManager.default.currentDirectoryPath, prefersModel: Bool = false
    ) async throws -> InputRoute {
        guard route(input, path: path, directory: directory, prefersModel: prefersModel) == .shell
        else { return .model }
        do {
            try await ShellSyntax.validate(input, configuration: configuration)
            return .shell
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return .model
        }
    }

    /// Direct terminal keystrokes require the user's explicit Shell mode.
    public static func acceptsTerminalInput(overrideRoute: InputRoute?) -> Bool {
        overrideRoute == .shell
    }

    private static func isExecutable(_ path: String) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &directory)
            && !directory.boolValue && FileManager.default.isExecutableFile(atPath: path)
    }

    private static func commandWord(in input: String) -> String {
        var word = "", quote: Character?, escaped = false
        for character in input {
            if escaped { word.append(character); escaped = false; continue }
            if character == "\\", quote != "'" { escaped = true; continue }
            if let current = quote {
                if character == current { quote = nil } else { word.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if character.isWhitespace || character == ";" || character == "|" || character == "&" {
                break
            } else {
                word.append(character)
            }
        }
        return word
    }
    /// Recognize request language outside quoted/escaped operands. This is intent
    /// detection, not a Bash validator: `ls please` is syntactically valid Bash.
    private static func asksForHelp(_ input: String, command: String) -> Bool {
        // These commands commonly take arbitrary text as their first argument.
        let textCommands: Set<String> = [
            "echo", "printf", "print", "grep", "egrep", "fgrep", "rg", "sed", "awk",
        ]
        guard !textCommands.contains(URL(fileURLWithPath: command).lastPathComponent) else {
            return false
        }
        var words: [String] = [], word = "", quoted = false, quote: Character?, escaped = false
        func finish() {
            if !word.isEmpty {
                words.append(
                    quoted
                        ? ""
                        : word.lowercased().trimmingCharacters(
                            in: CharacterSet(charactersIn: ".,!?")))
            }
            word = ""
            quoted = false
        }
        for character in input {
            if escaped {
                word.append(character)
                quoted = true
                escaped = false
                continue
            }
            if character == "\\", quote != "'" {
                escaped = true
                continue
            }
            if let current = quote {
                if character == current { quote = nil } else { word.append(character) }
                continue
            }
            if character == "'" || character == "\"" {
                quote = character
                quoted = true
                continue
            }
            if character.isWhitespace { finish() } else { word.append(character) }
        }
        finish()
        // `--` explicitly marks literal operands, including a file named please.
        guard !input.split(whereSeparator: { $0.isWhitespace }).contains("--") else {
            return false
        }
        if words.dropFirst().contains("please") { return true }
        let phrases = [
            ["can", "you"], ["could", "you"], ["would", "you"], ["for", "me"],
            ["and", "explain"], ["and", "tell"], ["and", "show"], ["why", "did"], ["what", "does"],
        ]
        return phrases.contains { phrase in
            words.count >= phrase.count
                && (0...words.count - phrase.count).contains {
                    Array(words[$0..<$0 + phrase.count]) == phrase
                }
        }
    }
}
