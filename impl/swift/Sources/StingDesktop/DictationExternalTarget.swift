import StingAppKit
import AppKit
import ApplicationServices

/// Terminal's text area is a view of the terminal screen, not a writable text
/// buffer. Its selection is scrollback selection, not the shell's input cursor.
enum DictationExternalTarget: Equatable {
    case editor, terminal

    static func classify(
        bundleIdentifier: String?, role: String?, subrole: String?,
        enabled: Bool?, editable: Bool?, selectedTextWritable: Bool,
        valueWritable: Bool, readOnly: Bool? = nil
    ) -> Self? {
        guard subrole != kAXSecureTextFieldSubrole, enabled != false else { return nil }
        if bundleIdentifier == "com.apple.Terminal", role == kAXTextAreaRole {
            return .terminal
        }
        guard readOnly != true else { return nil }
        // Chat clients can support keyboard Paste in a focused contenteditable
        // while exposing neither AXEditable nor writable AX text attributes.
        // Require the actual text-area role; never paste into the web area.
        if ["com.anthropic.claudefordesktop", "com.openai.codex", "com.openai.chat"].contains(
            bundleIdentifier ?? ""), role == kAXTextAreaRole
        {
            return .editor
        }
        guard editable != false else { return nil }
        if selectedTextWritable { return .editor }
        guard let role, [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
            editable == true || valueWritable
        else { return nil }
        return .editor
    }
}

/// Some web editors support Paste and AXValue but omit AXSelectedTextRange.
/// Let the editor apply its own caret/selection, and confirm a new utterance.
struct WebDictationInsertion {
    let original: String
    let replacement: String
    func isConfirmed(by value: String) -> Bool {
        func normalized(_ text: String) -> String {
            text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        let words = normalized(replacement), before = normalized(original),
            after = normalized(value)
        guard !words.isEmpty, after != before else { return false }
        return after.components(separatedBy: words).count
            > before.components(separatedBy: words).count
    }
}

struct TerminalDictationInsertion {
    let original: String
    let replacement: String

    init(original: String, transcript: String) {
        self.original = original
        // Never submit a shell command as a side effect of dictation. Line
        // breaks and control characters become spaces; no Return is sent.
        replacement = transcript.components(separatedBy: .controlCharacters.union(.newlines))
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    func isConfirmed(by screen: String) -> Bool {
        guard !replacement.isEmpty, screen != original else { return false }
        // Prompts, wrapping, scrollback and the trailing blank rows belong to
        // Terminal. Confirm newly echoed text instead of predicting its entire
        // AXValue using an editor selection range.
        let before = Array(original)
        let after = Array(screen)
        var prefix = 0
        while prefix < min(before.count, after.count), before[prefix] == after[prefix] {
            prefix += 1
        }
        // Include overlap when insertion extends an existing matching prefix.
        let start = max(0, prefix - replacement.count + 1)
        let changed = String(after.dropFirst(start))
        return changed.contains(replacement)
            && screen.components(separatedBy: replacement).count
                > original.components(separatedBy: replacement).count
    }
}
