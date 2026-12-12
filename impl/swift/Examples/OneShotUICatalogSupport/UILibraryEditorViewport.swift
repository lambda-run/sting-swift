import StingRender
import OneShotUI

/// Geometry for a growing native editor inside the catalog viewport. Its full
/// document keeps its own coordinates while only the intersecting host is shown.
public struct UILibraryEditorViewport: Sendable, Equatable {
    public let frame, documentFrame: Rect
    public var visible: Bool { frame.width > 0 && frame.height > 0 }
    public init(document: Rect, viewport: Rect) {
        let valid = [
            document.x, document.y, document.width, document.height, viewport.x, viewport.y,
            viewport.width, viewport.height,
        ].allSatisfy(\.isFinite)
        guard valid, document.width >= 0, document.height >= 0, viewport.width >= 0,
            viewport.height >= 0
        else {
            frame = Rect(0, 0, 0, 0)
            documentFrame = Rect(0, 0, 0, 0)
            return
        }
        frame = document.clipped(to: viewport)
        documentFrame = Rect(
            document.x - frame.x, document.y - frame.y, document.width, document.height)
    }
}
