import OneShotUI
import Foundation

public struct InlineMediaRegion: Codable, Sendable {
    public var id: String
    public var source: String
    public var rect: Rect
    public var viewport: Rect
    public var kind: MediaPreviewKind?
    public var resourceID: String?
    public init(
        id: String, source: String, rect: Rect, viewport: Rect, kind: MediaPreviewKind? = nil,
        resourceID: String? = nil
    ) {
        self.id = id
        self.source = source
        self.rect = rect
        self.viewport = viewport
        self.kind = kind
        self.resourceID = resourceID
    }
}

/// Media has a visible fallback even when it cannot be previewed. Only supported
/// URL schemes reach the desktop opener; HTML is interpreted, never executed.
public struct MediaContent: Sendable {
    public enum Kind: String, Sendable { case image, video, audio, file }
    public let source: String
    public let title: String
    public let kind: Kind
    public let local: Bool
    public let available: Bool

    /// Availability comes from the host's prepared state; construction never probes the filesystem.
    public init?(source: String, title: String? = nil, kind: Kind? = nil, available: Bool = true) {
        let value = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL
        if value.hasPrefix("/") {
            url = URL(fileURLWithPath: value)
        } else if let parsed = URL(string: value),
            ["file", "https", "http"].contains(parsed.scheme?.lowercased() ?? "")
        {
            url = parsed
        } else {
            return nil
        }
        local = url.isFileURL
        self.source = local ? url.path : url.absoluteString
        self.title =
            (title?.isEmpty == false ? title! : url.lastPathComponent).isEmpty
            ? "Attachment" : (title?.isEmpty == false ? title! : url.lastPathComponent)
        let ext = url.pathExtension.lowercased()
        self.kind =
            kind
            ?? (["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp", "svg"].contains(ext)
                ? .image
                : ["mp4", "mov", "m4v", "webm"].contains(ext)
                    ? .video
                    : ["wav", "caf", "mp3", "m4a", "aif", "aiff", "ogg"].contains(ext)
                        ? .audio : .file)
        self.available = available
    }
    public static func safeLink(_ value: String) -> String? {
        UILinkTarget.safeLink(value)
    }
    public func height(width: Double) -> Double {
        guard available || (local && [.image, .audio, .video].contains(kind)) else { return 74 }
        if kind == .image && !local { return 104 }
        if kind == .audio { return 108 }
        return kind == .image || kind == .video
            ? min(260, max(120, (width - 36) * 9 / 16)) + 48 : 74
    }
    public func draw(
        in rect: Rect, viewport: Rect, id: String? = nil, audioResourceID: String? = nil,
        compactAudio: Bool = false, into list: inout DisplayList
    ) {
        if compactAudio, kind == .audio, local {
            let box = Rect(rect.x + 18, rect.y, min(440, max(0, rect.width - 36)), 58)
            list.commands.append(.rounded(box, 8, .raised))
            let content = Rect(box.x + 6, box.y + 3, max(0, box.width - 12), 52)
            list.commands.append(.mediaPreview(content, source, .audio))
            let layout = UIAudioLayout(in: content)
            list.hits.append(HitRegion(layout.play.clipped(to: viewport),
                audioResourceID == nil ? .playAudio : .audioPlayback, audioResourceID ?? source))
            if list.inlineMedia == nil { list.inlineMedia = [] }
            list.inlineMedia?.append(.init(id: id ?? source, source: source, rect: content,
                viewport: viewport, kind: .audio, resourceID: audioResourceID))
            return
        }
        guard rect.width >= ([.audio, .video].contains(kind) ? 100 : 37),
            rect.height >= ([.audio, .video].contains(kind) ? 94 : 56)
        else {
            UIContentState.draw(
                "Media preview", detail: "Expand the pane to view media controls.", icon: .artifact,
                in: rect, into: &list)
            return
        }
        let box = Rect(rect.x + 18, rect.y, max(0, rect.width - 36), rect.height - 8)
        list.commands.append(.rounded(box, 12, .raised))
        list.commands.append(.roundedStroke(box, 12, 1, .line))
        let label =
            kind.rawValue.capitalized
            + (available || (local && [.image, .audio, .video].contains(kind))
                ? "" : " unavailable")
        list.text(title, box.x + 14, box.y + box.height - 32, max(0, box.width - 110), size: 12)
        list.commands.append(
            .rightText(
                Rect(
                    box.x + max(14, box.width - 100), box.y + box.height - 32,
                    max(0, min(86, box.width - 28)), 20), label, 10, .muted, false))
        let content = Rect(box.x + 8, box.y + 8, max(0, box.width - 16), max(0, box.height - 48))
        if kind == .image, local {
            list.commands.append(.imagePreview(content, source, false))
            return
        }
        if kind == .audio, local {
            let layout = UIAudioLayout(in: content)
            list.commands.append(.mediaPreview(content, source, .audio))
            list.hits.append(
                HitRegion(
                    layout.play.clipped(to: viewport),
                    audioResourceID == nil ? .playAudio : .audioPlayback, audioResourceID ?? source)
            )
            if list.inlineMedia == nil { list.inlineMedia = [] }
            list.inlineMedia?.append(
                .init(
                    id: id ?? source, source: source, rect: content, viewport: viewport,
                    kind: .audio, resourceID: audioResourceID))
            return
        }
        guard available || kind == .video else {
            list.text(
                "The file could not be found.", box.x + 14, box.y + 12, max(0, box.width - 28),
                size: 12, ink: .muted)
            return
        }
        switch kind {
        case .image where local:
            break  // Local images use the shared asynchronous preview above.
        case .video:
            list.commands.append(.mediaPreview(content, source, .video))
            list.hits.append(HitRegion(content.clipped(to: viewport), .playVideo, id ?? source))
            if list.inlineMedia == nil { list.inlineMedia = [] }
            list.inlineMedia?.append(
                .init(
                    id: id ?? source, source: source, rect: content, viewport: viewport,
                    kind: .video))
        case .audio where local: break  // Local audio is emitted above.
        default:
            list.text(
                kind == .image ? "Open linked image ↗" : "Open attachment ↗", box.x + 14,
                box.y + 12, max(0, box.width - 28), size: 12, ink: .accent)
            list.hits.append(HitRegion(box.clipped(to: viewport), .openMedia, source))
        }
    }
}
