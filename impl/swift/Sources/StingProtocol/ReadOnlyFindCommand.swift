import Foundation

/// Recognizes a deliberately limited, non-mutating find invocation. This is
/// not a general shell parser: expansion, pipelines and other commands fail closed.
public struct ReadOnlyFindCommand: Sendable {
    public let arguments: [String]
    public let discardsErrors: Bool
    private init(arguments: [String], discardsErrors: Bool) {
        self.arguments = arguments
        self.discardsErrors = discardsErrors
    }
    static func accepts(_ command: String) -> Bool {
        parse(command) != nil
    }
    public static func parse(_ command: String) -> Self? {
        guard command.utf8.count <= 16_384,
            !command.contains(where: {
                $0 == "\n" || $0 == "\r" || $0 == "\0" || $0 == "$" || $0 == "`"
            })
        else { return nil }
        // Discarding stderr is the only redirection this recognizer permits.
        let source = command.replacingOccurrences(
            of: #"\s+2\s*>\s*/dev/null\s*$"#, with: "", options: .regularExpression)
        guard let words = words(source), let executable = words.first,
            ["find", "/usr/bin/find"].contains(executable)
        else { return nil }
        var index = 1
        while index < words.count, ["-P", "-E", "-X"].contains(words[index]) { index += 1 }
        let paths = index
        while index < words.count, !words[index].hasPrefix("-"),
            !["(", ")", "!"].contains(words[index])
        {
            guard !words[index].isEmpty else { return nil }
            index += 1
        }
        guard index > paths else { return nil }
        let invocation = Self(
            arguments: Array(words.dropFirst()), discardsErrors: source != command)
        if index == words.count { return invocation }
        var expression = Expression(words: words, index: index)
        return expression.parseOr(depth: 0) && expression.index == words.count ? invocation : nil
    }

    private static func words(_ source: String) -> [String]? {
        var result: [String] = [], word = "", quote: Character?, escaped = false, started = false
        for char in source {
            if escaped {
                word.append(char)
                escaped = false
                started = true
                continue
            }
            if let active = quote {
                if char == active {
                    quote = nil
                } else if char == "\\", active == "\"" {
                    escaped = true
                } else {
                    word.append(char)
                }
                continue
            }
            if char == "\\" {
                escaped = true
                started = true
            } else if char == "'" || char == "\"" {
                quote = char
                started = true
            } else if char.isWhitespace {
                if started {
                    result.append(word)
                    word = ""
                    started = false
                }
            } else {
                // Unquoted globbing could expand into additional find actions.
                guard !";|&<>(){}*?[]~".contains(char) else { return nil }
                word.append(char)
                started = true
            }
        }
        guard quote == nil, !escaped else { return nil }
        if started { result.append(word) }
        return result
    }

    private struct Expression {
        let words: [String]
        var index: Int
        mutating func parseOr(depth: Int) -> Bool {
            guard parseAnd(depth: depth) else { return false }
            while index < words.count, ["-o", "-or"].contains(words[index]) {
                index += 1
                guard parseAnd(depth: depth) else { return false }
            }
            return true
        }
        mutating func parseAnd(depth: Int) -> Bool {
            guard parseTerm(depth: depth) else { return false }
            while index < words.count, ![")", "-o", "-or"].contains(words[index]) {
                if ["-a", "-and"].contains(words[index]) { index += 1 }
                guard parseTerm(depth: depth) else { return false }
            }
            return true
        }
        mutating func parseTerm(depth: Int) -> Bool {
            guard index < words.count, depth < 32 else { return false }
            let token = words[index]
            index += 1
            if ["!", "-not"].contains(token) { return parseTerm(depth: depth + 1) }
            if token == "(" {
                guard parseOr(depth: depth + 1), index < words.count, words[index] == ")" else {
                    return false
                }
                index += 1
                return true
            }
            if [
                "-print", "-print0", "-prune", "-ls", "-quit", "-true", "-false", "-depth", "-xdev",
                "-mount", "-empty",
            ].contains(token) {
                return true
            }
            guard index < words.count else { return false }
            let value = words[index]
            index += 1
            switch token {
            case "-name", "-iname", "-path", "-ipath", "-wholename", "-iwholename", "-regex",
                "-iregex":
                return true
            case "-type", "-xtype": return ["b", "c", "d", "f", "l", "p", "s"].contains(value)
            case "-maxdepth", "-mindepth": return !value.isEmpty && value.allSatisfy(\.isNumber)
            default: return false
            }
        }
    }
}
