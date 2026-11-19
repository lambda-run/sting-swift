import AppKit
import StingRender

/// Native typing, IME, selection and editing commands over shared chip chrome.
@MainActor package final class NativeTagInput {
    package let input: NativeSearchInput
    private weak var host: NSView?
    package private(set) var collection: UITagCollection
    package private(set) var status: String?
    package var changed: ((UITagCollection, String, String?) -> Void)?
    package var focusChanged: ((Bool) -> Void)?
    package var navigate: ((Bool) -> Void)?
    package init(in host: NSView, collection: UITagCollection) {
        self.host = host
        self.collection = collection
        input = NativeSearchInput(in: host, label: "Add tag", placeholder: "Add tag")
        input.changed = { [weak self] _ in
            self?.status = nil
            self?.notify()
        }
        input.focusChanged = { [weak self] in self?.focusChanged?($0) }
        input.command = { [weak self] in self?.command($0) ?? false }
    }
    package func place(in rect: Rect, hidden: Bool) { input.place(in: rect, hidden: hidden) }
    package func focus() { input.focus() }
    package func reset(to collection: UITagCollection) {
        self.collection = collection
        input.text = ""
        status = nil
        notify()
    }
    package func remove(_ tag: String) {
        guard collection.remove(tag) else { return }
        status = nil
        notify()
        focus()
    }
    private func notify() { changed?(collection, input.text, status) }
    private func command(_ selector: Selector) -> Bool {
        if (input.field.currentEditor() as? NSTextView)?.hasMarkedText() == true { return false }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            switch collection.insert(input.text) {
            case .added:
                input.text = ""
                status = nil
            case .empty: status = nil
            case .duplicate: status = "That tag is already added."
            case .tooLong: status = "Use up to \(collection.maximumLength) characters on one line."
            case .full: status = "You can add up to \(collection.maximumCount) tags."
            }
            notify()
            return true
        }
        if selector == #selector(NSResponder.deleteBackward(_:)), input.text.isEmpty {
            collection.removeLast()
            status = nil
            notify()
            return true
        }
        if selector == #selector(NSResponder.insertTab(_:))
            || selector == #selector(NSResponder.insertBacktab(_:))
        {
            host?.window?.makeFirstResponder(host)
            navigate?(selector == #selector(NSResponder.insertBacktab(_:)))
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            host?.window?.makeFirstResponder(host)
            return true
        }
        return false
    }
}
