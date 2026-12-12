import StingRender

public struct GalleryRenderOptions {
    public var nativeField = false
    public var nativeRowSearch = false
    public var nativeInputs: [GalleryOwnerID: Set<String>] = [:]
    public var ownerAvailability: [GalleryOwnerID: Bool] = [:]
    public var ghostHorizontalScroll = 0.0
    public var preparedDocuments: [String: MarkdownRenderer.Prepared] = [:]
    public var defersDocumentPreparation = false
    /// Owners already measured and placed for this frame's host viewport.
    package var preparedOwners: Set<GalleryOwnerID> = []

    public subscript(owner: GalleryOwnerID) -> Set<String> {
        nativeInputs[owner] ?? []
    }

    public init() {}
}

extension UILibrary {
    public struct PreparedFrame {
        let context: GalleryRenderContext
        public var geometry: GalleryGeometry { context.geometry }
    }
}
