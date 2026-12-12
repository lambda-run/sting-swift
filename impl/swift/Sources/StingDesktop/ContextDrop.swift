import StingAppKit
import AppKit
import StingProtocol

extension NSPasteboard.PasteboardType {
    static let stingTab = NSPasteboard.PasteboardType("run.lambda.sting.tab")
    static let stingResources = NSPasteboard.PasteboardType("run.lambda.sting.resources")
    static let stingResource = NSPasteboard.PasteboardType("run.lambda.sting.resource")
}

/// Shared payload decoder for workspace and composer drops.
@MainActor
enum ContextDrop {
    static let maximumFiles = LocalFileDrop.maximumFiles

    static func isExternalFileDrag(_ board: NSPasteboard) -> Bool {
        guard let types = board.types else { return false }
        return types.contains(.fileURL)
            && !types.contains(.stingResource) && !types.contains(.stingResources)
            && !types.contains(.stingTab)
    }

    static func isResourceDrag(_ board: NSPasteboard) -> Bool {
        board.availableType(from: [.stingResources, .stingResource]) != nil
    }

    struct Payload {
        var urls: [URL]
        var ids: [String]
        var count: Int { urls.count + ids.count }
    }
    static func payload(_ board: NSPasteboard) -> Payload {
        var seenIDs = Set<String>()
        let ids = (board.pasteboardItems ?? []).flatMap { item -> [String] in
            if let data = item.data(forType: .stingResources),
                let group = try? JSONDecoder().decode([String].self, from: data), !group.isEmpty {
                return group
            }
            return item.string(forType: .stingResource).map { [$0] } ?? []
        }.filter { seenIDs.insert($0).inserted }
        // A tree drag may also carry its file URL for other apps; attach it only once.
        let urls =
            ids.isEmpty
            ? board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
                as? [URL] ?? [] : []
        var seen = Set<URL>()
        return Payload(urls: urls.filter { seen.insert($0).inserted }, ids: ids)
    }
    static func hint(_ payload: Payload) -> String {
        if payload.count == 1, let url = payload.urls.first {
            return "Attach \(url.lastPathComponent)"
        }
        return payload.count == 1 ? "Attach resource" : "Attach \(payload.count) items"
    }
    static func dragPreview(title: String) -> NSImage {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.labelColor,
        ]
        let label = String(title.prefix(60))
        let width = min(
            320, max(110, (label as NSString).size(withAttributes: attributes).width + 46))
        let image = NSImage(size: NSSize(width: width, height: 34))
        image.lockFocus()
        NSColor.controlBackgroundColor.withAlphaComponent(0.96).setFill()
        NSBezierPath(
            roundedRect: NSRect(x: 0, y: 0, width: width, height: 34), xRadius: 9, yRadius: 9
        ).fill()
        NSImage(systemSymbolName: "doc", accessibilityDescription: nil)?.draw(
            in: NSRect(x: 10, y: 9, width: 16, height: 16))
        (label as NSString).draw(
            in: NSRect(x: 34, y: 8, width: width - 42, height: 19), withAttributes: attributes)
        image.unlockFocus()
        return image
    }
}
