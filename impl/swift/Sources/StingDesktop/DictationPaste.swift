import StingAppKit
import AppKit
import Carbon

/// A short-lived clipboard transaction for editors that support Paste but not
/// Accessibility selected-text replacement. Never overwrite a newer user copy.
@MainActor
final class DictationPaste {
    static let shared = DictationPaste()
    private let pasteboard: NSPasteboard
    private let sendPaste: @MainActor (pid_t) -> Bool
    private var savedItems: [[NSPasteboard.PasteboardType: Data]]?
    private var writtenChangeCount: Int?

    init(
        pasteboard: NSPasteboard = .general,
        sendPaste: @escaping @MainActor (pid_t) -> Bool = DictationPaste.postPaste
    ) {
        self.pasteboard = pasteboard
        self.sendPaste = sendPaste
    }

    func insert(
        _ text: String, into pid: pid_t, isFocused: () -> Bool,
        confirmInsertion: () -> Bool
    ) async -> Bool {
        guard savedItems == nil, isFocused() else { return false }
        restoreClipboard()
        savedItems = (pasteboard.pasteboardItems ?? []).map { item in
            Dictionary(
                uniqueKeysWithValues: item.types.compactMap { type in
                    item.data(forType: type).map { (type, $0) }
                })
        }
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            writtenChangeCount = pasteboard.changeCount
            restoreClipboard()
            return false
        }
        writtenChangeCount = pasteboard.changeCount
        guard isFocused(), sendPaste(pid) else {
            restoreClipboard()
            return false
        }
        // An event being posted is not a successful paste. Keep the full text
        // available until the target confirms it, rather than restoring on a
        // short fixed timer while a busy app is still reading the clipboard.
        defer { restoreClipboard() }
        for _ in 0..<30 {
            if confirmInsertion() { return true }
            guard !Task.isCancelled, isFocused(), pasteboard.changeCount == writtenChangeCount
            else { return false }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
        }
        return confirmInsertion()
    }

    func restoreClipboard() {
        defer {
            savedItems = nil
            writtenChangeCount = nil
        }
        guard let savedItems, pasteboard.changeCount == writtenChangeCount else { return }
        let items = savedItems.map { representations in
            let item = NSPasteboardItem()
            for (type, data) in representations { item.setData(data, forType: type) }
            return item
        }
        pasteboard.clearContents()
        if !items.isEmpty { pasteboard.writeObjects(items) }
    }

    private static func postPaste(to pid: pid_t) -> Bool {
        guard CGPreflightPostEventAccess(), !IsSecureEventInputEnabled(),
            let source = CGEventSource(stateID: .privateState),
            let down = CGEvent(
                keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
            let up = CGEvent(
                keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
        else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    }
}
