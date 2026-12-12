import Foundation

public extension NSAttributedString.Key {
    static let stingResourceID = NSAttributedString.Key("sting.resourceID")
    static let stingAutomaticReference = NSAttributedString.Key("sting.scopeReference")
    static let stingComposerAttachment = NSAttributedString.Key("sting.composerAttachment")
}

/// Presentation state shared by composer hosts. Only an untouched draft follows selection.
public struct ComposerDraftContext {
    public struct Reference: Equatable {
        public var id: String
        public var title: String
        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    public private(set) var parentID: String?
    private var reference: Reference?
    private var initialized = false
    public private(set) var isPinned = false

    public init() {}

    public static func promptText(in draft: NSAttributedString) -> String {
        let text = removingAutomaticReference(from: draft)
        var previews: [NSRange] = []
        text.enumerateAttribute(
            .stingComposerAttachment, in: NSRange(location: 0, length: text.length)
        ) {
            value, range, _ in
            if value != nil { previews.append(range) }
        }
        for range in previews.reversed() { text.deleteCharacters(in: range) }
        return text.string.trimmingCharacters(
            in: .whitespacesAndNewlines)
    }

    public static func attachmentIDs(in draft: NSAttributedString) -> [String] {
        var ids: [String] = []
        draft.enumerateAttribute(
            .stingComposerAttachment, in: NSRange(location: 0, length: draft.length)
        ) {
            value, _, _ in
            if let id = value as? String, !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    /// Explicit Reply/Ask switches the destination even when a draft is already written.
    /// Passive selection changes still use follow(), which preserves an authored draft.
    public mutating func retarget(
        parentID: String?, reference: Reference?, draft: NSAttributedString,
        hasAttachments: Bool, pin: Bool = false, attributes: [NSAttributedString.Key: Any] = [:]
    ) -> NSAttributedString {
        var hadAutomaticReference = false
        draft.enumerateAttribute(
            .stingAutomaticReference, in: NSRange(location: 0, length: draft.length)
        ) { value, _, _ in
            if value != nil { hadAutomaticReference = true }
        }
        let result = Self.removingAutomaticReference(from: draft)
        self.parentID = parentID
        self.reference = reference
        initialized = true
        isPinned = pin
        if let reference,
            hadAutomaticReference
                || (result.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !hasAttachments)
        {
            var style = attributes
            style[.stingResourceID] = reference.id
            style[.stingAutomaticReference] = "@" + reference.title + " "
            result.insert(
                NSAttributedString(string: "@" + reference.title + " ", attributes: style), at: 0)
        }
        return result
    }

    /// nil means leave both the draft and its send destination unchanged.
    public mutating func follow(
        parentID: String?, reference: Reference?, draft: NSAttributedString,
        hasAttachments: Bool, force: Bool = false,
        attributes: [NSAttributedString.Key: Any] = [:]
    ) -> NSAttributedString? {
        guard !hasAttachments, Self.promptText(in: draft).isEmpty else { return nil }
        guard !isPinned || self.parentID == parentID else { return nil }
        guard force || !initialized || self.parentID != parentID || self.reference != reference
        else { return nil }
        self.parentID = parentID
        self.reference = reference
        initialized = true
        let result = Self.removingAutomaticReference(from: draft)
        if let reference {
            var style = attributes
            style[.stingResourceID] = reference.id
            style[.stingAutomaticReference] = "@" + reference.title + " "
            result.insert(
                NSAttributedString(string: "@" + reference.title + " ", attributes: style), at: 0)
        }
        return result
    }

    private static func removingAutomaticReference(from draft: NSAttributedString)
        -> NSMutableAttributedString
    {
        let result = NSMutableAttributedString(attributedString: draft)
        var ranges: [NSRange] = []
        draft.enumerateAttribute(
            .stingAutomaticReference, in: NSRange(location: 0, length: draft.length)
        ) { value, range, _ in
            // AppKit can carry a chip’s attributes onto text typed beside or over it.
            // Strip only the original chip, even if its attributed range has grown.
            guard let label = value as? String else { return }
            let visible = (result.string as NSString).substring(with: range)
            if visible.hasPrefix(label) {
                ranges.append(NSRange(location: range.location, length: (label as NSString).length))
            }
        }
        for range in ranges.reversed() { result.deleteCharacters(in: range) }
        return result
    }
}
