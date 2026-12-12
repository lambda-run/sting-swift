import Foundation

public enum FailureDiagnostic {
    /// Prefer a reported cause over a trailing cleanup or progress message.
    public static func excerpt(from output: String, preferFirst: Bool) -> String? {
        let lines = output.split(whereSeparator: \.isNewline)
        let markers = ["error:", "exception:", "command not found", "no such file", "permission denied", "cannot execute"]
        let cause = lines.last { line in
            markers.contains { line.localizedCaseInsensitiveContains($0) }
        }
        let fallback = preferFirst ? lines.first(where: { !$0.allSatisfy(\.isWhitespace) })
                                   : lines.last(where: { !$0.allSatisfy(\.isWhitespace) })
        return (cause ?? fallback).map { String($0.trimmingCharacters(in: .whitespaces).prefix(300)) }
    }
}
