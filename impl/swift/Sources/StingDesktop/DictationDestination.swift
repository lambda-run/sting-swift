import StingAppKit
import AppKit
import ApplicationServices
import StingRender
import StingSpeech

/// A reused editor changes this identity when it starts representing another draft.
@MainActor
protocol DictationDraftOwner: AnyObject {
    var dictationDraftID: UUID { get }
    func previewDictation(_ text: String, levels: [Float]) -> Bool
    func endDictationPreview()
}

/// Capture the draft before menus or overlays take focus. Keep that draft as
/// the destination until it is hidden, replaced, or another workspace is active.
@MainActor
final class DictationDestination {
    private static let accessibilityTimeout: Float = 0.12
    private static weak var lastComposer: NSTextView?
    static func rememberComposer(_ editor: NSTextView) {
        guard editor.identifier == composerIdentifier else { return }
        lastComposer = editor
    }
    static let composerIdentifier = NSUserInterfaceItemIdentifier("sting.composer")
    static var hasVisibleComposer: Bool {
        if let active = NSApp.keyWindow?.firstResponder as? NSTextView,
            active.identifier == composerIdentifier, active.isEditable {
            return true
        }
        guard let window = lastComposer?.window, window.isVisible else { return false }
        return window === NSApp.keyWindow || NSApp.keyWindow?.identifier == .stingCommands
    }
    var isComposer: Bool { editor?.identifier == Self.composerIdentifier }
    var isExternalTextTarget: Bool { element != nil }
    var hasEditableTarget: Bool { editor != nil || element != nil }
    private(set) var insertionAttempted = false
    private(set) var externalCaptureProblem: String?
    private(set) var blockedTypingAccess: DictationTypingAccess?
    private weak var editor: NSTextView?
    private let draftID: UUID?
    private let element: AXUIElement?
    private let application: AXUIElement?
    private var externalTarget: DictationExternalTarget?

    /// Menus and command palettes may take key focus while the captured draft
    /// remains the owner. A different workspace window must not receive it.
    private var capturedComposerIsAvailable: Bool {
        guard isComposer, let editor, editor.window?.isVisible == true, NSApp.isActive,
            let owner = editor as? any DictationDraftOwner, owner.dictationDraftID == draftID
        else { return false }
        guard let key = NSApp.keyWindow else { return true }
        return key === editor.window || key.identifier == .stingCommands
    }
    var keepsInlinePresentation: Bool { capturedComposerIsAvailable }

    func preview(_ text: String, levels: [Float]) -> Bool {
        guard let editor, NSApp.isActive,
            capturedComposerIsAvailable || (editor.window === NSApp.keyWindow && editor.window?.firstResponder === editor),
            let owner = editor as? any DictationDraftOwner,
            owner.dictationDraftID == draftID
        else {
            endPreview()
            return false
        }
        return owner.previewDictation(text, levels: levels)
    }

    func endPreview() {
        guard let owner = editor as? any DictationDraftOwner,
            owner.dictationDraftID == draftID
        else { return }
        owner.endDictationPreview()
    }

    init(accessibilityTimeout: Float = DictationDestination.accessibilityTimeout) {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let ownsFocus = frontmost?.processIdentifier == ProcessInfo.processInfo.processIdentifier
        var candidate = ownsFocus ? NSApp.keyWindow?.firstResponder as? NSTextView : nil
        if ownsFocus, NSApp.keyWindow?.identifier == .stingCommands,
            let composer = Self.lastComposer, composer.window?.isVisible == true {
            candidate = composer
        }
        if ownsFocus, candidate?.identifier != Self.composerIdentifier,
            let composer = Self.lastComposer, composer.window?.isVisible == true,
            composer.window === NSApp.keyWindow {
            candidate = composer
        }
        editor = candidate?.isEditable == true ? candidate : nil
        draftID = (editor as? any DictationDraftOwner)?.dictationDraftID
        guard editor == nil, !ownsFocus,
            let app = frontmost
        else {
            element = nil
            application = nil
            return
        }
        let access = DictationTypingPermissions.status
        guard access == .ready else {
            blockedTypingAccess = access
            element = nil
            application = nil
            return
        }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        // An unresponsive external app must not hold up the waveform for the
        // default multi-second accessibility timeout. Fall back to Sting.
        AXUIElementSetMessagingTimeout(application, accessibilityTimeout)
        if ["com.anthropic.claudefordesktop", "com.openai.codex", "com.openai.chat"].contains(
            app.bundleIdentifier ?? "")
        {
            // Electron documents this opt-in for third-party assistive tools.
            AXUIElementSetAttributeValue(
                application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(
                application, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(
                application, kAXFocusedUIElementAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            externalCaptureProblem =
                "Couldn’t read the focused field in \(app.localizedName ?? "this app"). Your text is kept in a Sting draft."
            element = nil
            self.application = nil
            return
        }
        let focused = value as! AXUIElement
        // AX timeouts are per object; the application's limit does not carry
        // over to the focused field returned by the accessibility service.
        AXUIElementSetMessagingTimeout(focused, accessibilityTimeout)
        guard let target = Self.externalTarget(focused, application: app) else {
            externalCaptureProblem =
                "Couldn’t read the focused field in \(app.localizedName ?? "this app"). Your text is kept in a Sting draft."
            element = nil
            self.application = nil
            return
        }
        element = focused
        self.application = application
        externalTarget = target
    }

    private static func externalTarget(_ element: AXUIElement, application: NSRunningApplication)
        -> DictationExternalTarget?
    {
        var role: CFTypeRef?, subrole: CFTypeRef?, enabled: CFTypeRef?, editable: CFTypeRef?,
            readOnly: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabled)
        AXUIElementCopyAttributeValue(element, kAXIsEditableAttribute as CFString, &editable)
        AXUIElementCopyAttributeValue(element, "AXReadOnly" as CFString, &readOnly)
        var selectedTextWritable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(
            element, kAXSelectedTextAttribute as CFString, &selectedTextWritable)
        var valueWritable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(element, kAXValueAttribute as CFString, &valueWritable)
        return DictationExternalTarget.classify(
            bundleIdentifier: application.bundleIdentifier,
            role: role as? String, subrole: subrole as? String, enabled: enabled as? Bool,
            editable: editable as? Bool, selectedTextWritable: selectedTextWritable.boolValue,
            valueWritable: valueWritable.boolValue, readOnly: readOnly as? Bool)
    }

    private func externalFieldIsFocused() -> Bool {
        guard let element, let application else { return false }
        var pid: pid_t = 0
        guard AXUIElementGetPid(application, &pid) == .success,
            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        else { return false }
        var focused: CFTypeRef?
        return AXUIElementCopyAttributeValue(
            application, kAXFocusedUIElementAttribute as CFString, &focused) == .success
            && focused.map { CFEqual(element, $0) } == true
    }

    private static func textValue(_ element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
                == .success
        else { return nil }
        return value as? String
    }

    private static func selectedRange(_ element: AXUIElement) -> NSRange? {
        var value: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(
                element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0,
            range.length >= 0
        else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    func insert(_ text: String) async -> Bool {
        if let editor, editor.isEditable, NSApp.isActive,
            capturedComposerIsAvailable || (editor.window === NSApp.keyWindow && editor.window?.firstResponder === editor),
            (editor as? any DictationDraftOwner)?.dictationDraftID == draftID
        {
            let insertion = DictationInsertion(
                original: editor.string, range: editor.selectedRange())
            insertionAttempted = true
            editor.insertText(insertion.replacement(for: text), replacementRange: insertion.range)
            return insertion.isConfirmed(by: editor.string, transcript: text)
        }
        guard let element, let application, let externalTarget else {
            return false
        }
        let access = DictationTypingPermissions.status
        guard access == .ready else {
            blockedTypingAccess = access
            return false
        }
        guard externalFieldIsFocused() else { return false }
        var pid: pid_t = 0
        guard AXUIElementGetPid(application, &pid) == .success,
            let app = NSRunningApplication(processIdentifier: pid),
            Self.externalTarget(element, application: app) == externalTarget
        else { return false }
        if externalTarget == .terminal {
            guard let original = Self.textValue(element) else { return false }
            let insertion = TerminalDictationInsertion(original: original, transcript: text)
            guard !insertion.replacement.isEmpty else { return false }
            insertionAttempted = true
            return await DictationPaste.shared.insert(
                insertion.replacement, into: pid, isFocused: externalFieldIsFocused
            ) {
                Self.textValue(element).map(insertion.isConfirmed) ?? false
            }
        }
        // Confirm the complete utterance after Paste, allowing the host editor
        // to normalize whitespace or update surrounding presentation text.
        guard let original = Self.textValue(element) else { return false }
        guard let range = Self.selectedRange(element) else {
            let insertion = WebDictationInsertion(original: original, replacement: text)
            insertionAttempted = true
            return await DictationPaste.shared.insert(
                text, into: pid, isFocused: externalFieldIsFocused
            ) {
                Self.textValue(element).map(insertion.isConfirmed) ?? false
            }
        }
        guard
            range.location <= (original as NSString).length,
            range.length <= (original as NSString).length - range.location
        else { return false }
        let insertion = DictationInsertion(original: original, range: range)
        let replacement = insertion.replacement(for: text)
        insertionAttempted = true
        return await DictationPaste.shared.insert(
            replacement, into: pid, isFocused: externalFieldIsFocused
        ) {
            Self.textValue(element).map { insertion.isConfirmed(by: $0, transcript: text) } ?? false
        }
    }
}
