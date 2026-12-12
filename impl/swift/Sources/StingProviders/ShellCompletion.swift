import Foundation
import StingProtocol

/// Parses only shell words; user input is never evaluated to ask for matches.
public struct ShellCompletion: Sendable {
    public let start: Int
    public let length: Int
    public let prefix: String
    private let command: Bool
    private let directoriesOnly: Bool

    public init?(text: String, cursor: Int) {
        let source = text as NSString
        guard text.utf8.count <= 65_536, cursor >= 0, cursor <= source.length, !text.contains("\0")
        else { return nil }
        let before = source.substring(to: cursor)
        var offset = 0, start = 0, word = "", words: [String] = [], quote: Character?,
            escaped = false
        for character in before {
            defer { offset += String(character).utf16.count }
            if escaped {
                word.append(character)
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
                continue
            }
            if character.isWhitespace || ";|&()<>".contains(character) {
                if !word.isEmpty {
                    words.append(word)
                    word = ""
                }
                if ";|&()".contains(character) || character == "\n" { words = [] }
                start = offset + String(character).utf16.count
            } else {
                word.append(character)
            }
        }
        if words.isEmpty, word.hasPrefix("!") {
            word.removeFirst()
            start += 1
        }
        self.start = start
        length = cursor - start
        prefix = word
        command = words.isEmpty
        directoriesOnly = words.first == "cd" || words.first == "pushd"
    }

    public var script: String {
        let value = SSHCommandProvider.quote(prefix)
        return """
            (
            builtin set +f
            if [ -n "${ZSH_VERSION-}" ]; then
                builtin setopt NULL_GLOB
            else
                builtin shopt -u failglob
                builtin shopt -s nullglob
            fi
            prefix=\(value)
            lookup="$prefix"
            case "$prefix" in '~') lookup="$HOME/";; '~/'*) lookup="$HOME/${prefix#\\~/}";; esac
            builtin printf '\\0'
            for candidate in "$lookup"*; do
                if [[ -d "$candidate" ]]; then candidate="$candidate/"
                elif [[ \(directoriesOnly ? "1":"0") == 1 ]]; then continue
                elif [[ \(command ? "1":"0") == 1 && ( "$prefix" != */* || ! -x "$candidate" ) ]]; then continue
                fi
                case "$prefix" in '~'|'~/'*) candidate="~/${candidate#"$HOME/"}";; esac
                builtin printf '%s\\0' "$candidate"
            done
            \(command && !prefix.contains("/") ? commandCandidates : "")
            ) 2>/dev/null
            """
    }

    private var commandCandidates: String {
        """
        if [ -n "${ZSH_VERSION-}" ]; then
            builtin zmodload zsh/parameter
            builtin hash -f
            for candidate in "${(@k)commands}" "${(@k)aliases}" "${(@k)functions}" "${(@k)builtins}"; do
                case "$candidate" in "$prefix"*) builtin printf '%s\\0' "$candidate";; esac
            done
        else
            while IFS= builtin read -r candidate; do builtin printf '%s\\0' "$candidate"; done < <(builtin compgen -c -- \(SSHCommandProvider.quote(prefix)))
        fi
        """
    }

    public func result(_ data: Data) -> ShellCompletions {
        // The PTY also carries shell diagnostics. Only bytes between NULs are candidates.
        let records = data.split(separator: 0, omittingEmptySubsequences: false)
        let matches = Set(records.dropFirst().dropLast().compactMap { record in
            record.isEmpty ? nil : String(data: record, encoding: .utf8)
        }).sorted()
        let candidates = matches.map { Self.escape($0) + ($0.hasSuffix("/") ? "" : " ") }
        var common = matches.first ?? ""
        for match in matches.dropFirst() {
            common = String(zip(common, match).prefix { $0.0 == $0.1 }.map(\.0))
        }
        let replacement =
            matches.count == 1
            ? candidates.first : (common.count > prefix.count ? Self.escape(common) : nil)
        return ShellCompletions(
            start: start, length: length, replacement: replacement, candidates: candidates)
    }

    private static func escape(_ value: String) -> String {
        value.enumerated().map { index, character in
            if character.isLetter || character.isNumber || "/._-".contains(character)
                || (index == 0 && character == "~")
            {
                return String(character)
            }
            return "\\" + String(character)
        }.joined()
    }
}
