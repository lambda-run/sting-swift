import AppKit
import ApplicationServices

@main
struct DictationPasteCheck {
    @MainActor
    static func main() async throws {
        func target(
            _ bundle: String = "com.apple.Terminal", role: String = kAXTextAreaRole,
            subrole: String? = nil, enabled: Bool? = true, editable: Bool? = false,
            selectedTextWritable: Bool = false, valueWritable: Bool = false
        ) -> DictationExternalTarget? {
            DictationExternalTarget.classify(
                bundleIdentifier: bundle, role: role, subrole: subrole,
                enabled: enabled, editable: editable, selectedTextWritable: selectedTextWritable,
                valueWritable: valueWritable)
        }
        precondition(
            target() == .terminal, "Terminal's read-only screen must still accept dictation")
        precondition(
            DictationExternalTarget.classify(
                bundleIdentifier: "com.apple.Terminal", role: kAXTextAreaRole, subrole: nil,
                enabled: true, editable: false, selectedTextWritable: false, valueWritable: false,
                readOnly: true) == .terminal)
        precondition(
            target(role: kAXButtonRole) == nil, "Do not paste into arbitrary Terminal controls")
        precondition(target(subrole: kAXSecureTextFieldSubrole) == nil)
        precondition(target(enabled: false) == nil)
        precondition(target("example.reader") == nil, "A read-only document is not a terminal")
        precondition(target("example.editor", editable: true) == .editor)
        precondition(target("example.editor", editable: nil, selectedTextWritable: true) == .editor)
        precondition(target("example.editor", editable: nil, valueWritable: true) == .editor)
        precondition(target("example.editor", editable: false, valueWritable: true) == nil)
        precondition(
            target("com.anthropic.claudefordesktop", editable: false, valueWritable: true)
                == .editor)
        precondition(
            target(
                "com.anthropic.claudefordesktop", role: "AXWebArea", editable: false,
                valueWritable: true) == nil)
        precondition(
            target(
                "com.anthropic.claudefordesktop", subrole: kAXSecureTextFieldSubrole,
                valueWritable: true) == nil)
        precondition(target("com.openai.codex", editable: false, valueWritable: true) == .editor)
        precondition(target("com.openai.chat", editable: false, valueWritable: true) == .editor)
        precondition(
            target("com.openai.codex", editable: false) == .editor,
            "Keyboard Paste does not require writable AXValue")
        precondition(target("com.openai.chat", editable: nil) == .editor)
        precondition(
            DictationExternalTarget.classify(
                bundleIdentifier: "com.openai.codex", role: kAXTextAreaRole, subrole: nil,
                enabled: true, editable: false, selectedTextWritable: false, valueWritable: false,
                readOnly: true) == nil)
        precondition(target("com.openai.codex", role: "AXWebArea", editable: nil) == nil)
        precondition(
            target("com.openai.codex", subrole: kAXSecureTextFieldSubrole, valueWritable: true)
                == nil)
        let web = WebDictationInsertion(original: "Existing draft", replacement: "Hello café 🐝")
        precondition(web.isConfirmed(by: "Existing draft Hello café 🐝"))
        precondition(!web.isConfirmed(by: "Existing draft Hello café"))
        precondition(!web.isConfirmed(by: web.original))
        let oldWeb = WebDictationInsertion(original: "Hello café 🐝", replacement: "Hello café 🐝")
        precondition(!oldWeb.isConfirmed(by: oldWeb.original + " unrelated"))

        let terminal = TerminalDictationInsertion(
            original: "Last login: Friday\nuser ~ % \n\n", transcript: "Hello, hello.")
        precondition(
            terminal.replacement == "Hello, hello.",
            "Do not derive spacing from scrollback selection")
        precondition(terminal.isConfirmed(by: "Last login: Friday\nuser ~ % Hello, hello.\n\n"))
        precondition(!terminal.isConfirmed(by: terminal.original))
        precondition(!terminal.isConfirmed(by: "Last login: Friday\nuser ~ % Hello, hel\n\n"))
        let existing = TerminalDictationInsertion(
            original: "Hello, hello.\nuser ~ % ", transcript: "Hello, hello.")
        precondition(
            !existing.isConfirmed(by: existing.original + "unrelated output"),
            "Old scrollback is not delivery")
        precondition(existing.isConfirmed(by: existing.original + "Hello, hello."))
        let unicode = TerminalDictationInsertion(original: "user ~ % café ", transcript: "🐝 hello")
        precondition(unicode.isConfirmed(by: unicode.original + unicode.replacement))
        let controls = TerminalDictationInsertion(
            original: "user ~ % ", transcript: "hello\r\nworld\tthere\u{03}")
        precondition(
            controls.replacement == "hello world there",
            "Dictation must not submit commands or control sequences")
        let prefix = TerminalDictationInsertion(original: "user ~ % hel", transcript: "hello")
        precondition(prefix.isConfirmed(by: prefix.original + "hello"))

        let board = NSPasteboard(name: .init("sting.dictation.check.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let custom = NSPasteboard.PasteboardType("run.lambda.sting.clipboard-fixture")
        let first = NSPasteboardItem(), second = NSPasteboardItem()
        first.setString("Original clipboard", forType: .string)
        first.setData(Data([0, 1, 2, 255]), forType: custom)
        second.setString("file:///tmp/sting-fixture.txt", forType: .fileURL)
        precondition(board.writeObjects([first, second]))
        func snapshot() -> [[NSPasteboard.PasteboardType: Data]] {
            (board.pasteboardItems ?? []).map { item in
                Dictionary(
                    uniqueKeysWithValues: item.types.compactMap { type in
                        item.data(forType: type).map { (type, $0) }
                    })
            }
        }
        let original = snapshot()
        let words = String(repeating: "A complete sentence with café and 🐝.\n", count: 100)
        var sends = 0
        let paste = DictationPaste(pasteboard: board) { pid in
            precondition(pid == 123)
            precondition(board.string(forType: .string) == words)
            sends += 1
            return true
        }
        let lostFocus = await paste.insert(
            words, into: 123, isFocused: { false }, confirmInsertion: { false })
        precondition(!lostFocus && sends == 0 && snapshot() == original)
        var focusChecks = 0
        let moved = await paste.insert(
            words, into: 123,
            isFocused: {
                focusChecks += 1
                return focusChecks == 1
            }, confirmInsertion: { false })
        precondition(!moved && sends == 0 && snapshot() == original)
        var checks = 0
        let slow = await paste.insert(
            words, into: 123, isFocused: { true },
            confirmInsertion: {
                precondition(
                    board.string(forType: .string) == words, "Clipboard must survive a slow reader")
                checks += 1
                return checks == 9
            })
        precondition(
            slow && sends == 1 && snapshot() == original,
            "Restore all items/formats after confirmed delivery")
        let timedOut = await paste.insert(
            words, into: 123, isFocused: { true }, confirmInsertion: { false })
        precondition(
            !timedOut && snapshot() == original,
            "Partial or unconfirmed delivery must not report success")
        let newCopy = await paste.insert(
            words, into: 123, isFocused: { true },
            confirmInsertion: {
                board.clearContents()
                board.setString("New user copy", forType: .string)
                return false
            })
        precondition(!newCopy && board.string(forType: .string) == "New user copy")
        let failed = DictationPaste(pasteboard: board) { _ in false }
        let failure = await failed.insert(
            words, into: 123, isFocused: { true }, confirmInsertion: { false })
        precondition(!failure && board.string(forType: .string) == "New user copy")
        let cancelled = Task { @MainActor in
            await paste.insert(words, into: 123, isFocused: { true }, confirmInsertion: { false })
        }
        try await Task.sleep(for: .milliseconds(150))
        let overlapping = await paste.insert(
            words, into: 123, isFocused: { true }, confirmInsertion: { true })
        precondition(!overlapping, "Do not overwrite a pending paste transaction")
        cancelled.cancel()
        let cancellationResult = await cancelled.value
        precondition(!cancellationResult && board.string(forType: .string) == "New user copy")
        var terminalScreen = terminal.original
        let terminalPaste = DictationPaste(pasteboard: board) { _ in
            precondition(board.string(forType: .string) == terminal.replacement)
            terminalScreen = "Last login: Friday\nuser ~ % Hello, hello.\n\n"
            return true
        }
        let terminalDelivered = await terminalPaste.insert(
            terminal.replacement, into: 123, isFocused: { true },
            confirmInsertion: { terminal.isConfirmed(by: terminalScreen) })
        precondition(terminalDelivered && board.string(forType: .string) == "New user copy")
        print(
            "Dictation paste passed: Terminal classification and echo confirmation, secure/read-only exclusions, control-character filtering, focus guards, long Unicode text, slow-reader confirmation, timeout, newer copies, failed dispatch, cancellation and overlapping delivery"
        )
    }
}
