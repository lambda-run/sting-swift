import StingRender
import Foundation
import OneShotUI

/// Native clients consume these snapshots; portable gallery tests never create
/// text views or acknowledge OS focus merely because a request was emitted.
public struct UILibraryAIField: Sendable, Equatable {
    public var id: String, rect: Rect, text: String, label: String, placeholder: String,
        generation: UInt64, selection: NSRange
    public var clip: Rect?
    public var opacity: Double, multiline: Bool, fontSize: Double, enabled: Bool, overlay: Bool,
        editable: Bool
    public init(
        id: String, rect: Rect, text: String, label: String, placeholder: String = "",
        generation: UInt64, selection: NSRange? = nil, opacity: Double = 1, multiline: Bool = false,
        fontSize: Double = 13, enabled: Bool = true, overlay: Bool = false, editable: Bool = true,
        clip: Rect? = nil
    ) {
        self.id = id
        self.rect = rect
        self.text = text
        self.label = label
        self.placeholder = placeholder
        self.generation = generation
        self.selection = selection ?? NSRange(location: text.utf16.count, length: 0)
        self.opacity = opacity
        self.multiline = multiline
        self.fontSize = fontSize
        self.enabled = enabled
        self.overlay = overlay
        self.editable = editable
        self.clip = clip
    }
}
