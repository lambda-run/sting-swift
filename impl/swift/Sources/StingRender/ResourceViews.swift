import OneShotUI
import Foundation
import StingProtocol

public enum MarkupFileFormat: String, Sendable {
    case markdown = "Markdown", html = "HTML"

    public func isRendered(in view: ResourceViewKind) -> Bool {
        self == .markdown && (view == .automatic || view == .markdown)
    }

    public func drawPreviewButton(in target: Rect, owner: PaneControlTarget, rendered: Bool,
        into list: inout DisplayList) {
        let icon = target.inset(max(0, (target.width - UISpacing.md.points) / 2))
        list.commands.append(.icon(icon, rendered ? .eyeSlash : .eye, rendered ? .accent : .muted))
        list.hits.append(HitRegion(target, .markupPreview, owner.encoded,
            accessibility: .init(label: rendered ? "Show Markdown source" : "Preview " + rawValue)))
    }

    public init?(path: String) {
        switch URL(fileURLWithPath: path).pathExtension.lowercased() {
        case "md", "markdown": self = .markdown
        case "html", "htm": self = .html
        default: return nil
        }
    }
}

public extension ResourceNode {
    var markupFormat: MarkupFileFormat? { filePath.flatMap(MarkupFileFormat.init(path:)) }
}

public extension ResourceViewKind {
    static func preferred(for node: ResourceNode) -> Self {
        if let path = node.filePath {
            let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
            if ext == "csv" { return .csv }
            if node.remoteFileSource != nil, case .artifact = node.content { return .markdown }
            if path.hasSuffix(".chart.json") { return .chart }
            if ["png", "jpg", "jpeg", "gif", "heic", "tiff", "webp", "svg"].contains(ext) {
                return .image
            }
            if ["wav", "caf", "mp3", "m4a", "aif", "aiff", "ogg", "mp4", "mov", "m4v", "webm"]
                .contains(ext)
            {
                return .markdown
            }
            if node.markupFormat == .markdown { return .markdown }
            if case .textFile = node.content { return .text }
            return node.binaryPreviewConfirmed == true ? .hex : .automatic
        }
        return .markdown
    }
}
public extension ResourceNode {
    var filePath: String? { content.filePath }

    func withFullPreviewText(_ text: String?) -> ResourceNode {
        guard let text, remoteFileSource == nil, textPreviewTruncated == true,
            case .textFile(let path, _) = content else { return self }
        var node = self
        node.content = .textFile(path: path, body: text)
        node.textPreviewTruncated = nil
        return node
    }
}

public struct HexRenderer: Sendable {
    public init() {}
    public static func byteLeading(width: Double) -> Double { width < 160 ? 58 : 98 }
    public static func columns(width: Double) -> Int {
        guard width.isFinite else { return 1 }
        return Int(max(1, min(16, (width - byteLeading(width: width) - 19) / 33)))
    }
    public func draw(
        _ data: Data, totalBytes: Int, selection: Int? = nil, in rect: Rect, scroll: Double,
        owner: PaneControlTarget? = nil, into list: inout DisplayList
    ) {
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else {
            return
        }
        guard !data.isEmpty || totalBytes > 0 else {
            UIContentState.draw(
                "Empty file", detail: "This file contains no bytes.", icon: .artifact, in: rect,
                into: &list)
            return
        }
        let firstHit = list.hits.count
        list.commands.append(.clip(rect))
        defer {
            list.commands.append(.unclip)
            let hits = list.hits.dropFirst(firstHit).map { hit in
                var hit = hit
                hit.rect = hit.rect.clipped(to: rect)
                return hit
            }.filter { $0.rect.width >= 18 && $0.rect.height >= 16 }
            list.hits = Array(list.hits.prefix(firstHit)) + hits
        }
        let columns = Self.columns(width: rect.width), leading = Self.byteLeading(width: rect.width)
        let rowCount = data.count / columns + (data.count % columns == 0 ? 0 : 1)
        let requestedRow = scroll.isFinite ? max(0, scroll / 22) : 0
        // Bound before converting or multiplying: persisted finite values may exceed Int.max.
        let firstRow = requestedRow < Double(rowCount) ? Int(requestedRow) : rowCount
        let rows = Int(min(Double(rowCount - firstRow), floor(rect.height / 22) + 1))
        for row in 0..<rows {
            let offset = (firstRow + row) * columns
            let y = rect.y + 12 + Double(row) * 22
            list.text(
                String(format: rect.width < 160 ? "%04X" : "%08X", offset), rect.x + 12, y,
                leading - 24, size: 10, ink: .muted, mono: true)
            var ascii = ""
            for j in 0..<columns where offset + j < data.count {
                let value = data[data.startIndex + offset + j], x = rect.x + leading + Double(j) * 24
                if selection == offset + j { list.fill(Rect(x - 3, y - 2, 23, 20), .selected) }
                list.text(
                    String(format: "%02X", value), x, y, 23, size: 11,
                    ink: selection == offset + j ? .accent : .text, mono: true)
                let address = offset + j
                let target =
                    owner.map { HexByteTarget(owner: $0, offset: address).encoded }
                    ?? String(address)
                list.hits.append(
                    HitRegion(
                        Rect(x - 3, y - 2, 24, 22), .hexSelect, target,
                        accessibility: .init(label: String(format: "Byte %08X, %02X", address, value)
                            + (selection == address ? ", selected" : ""))))
                ascii.append(value >= 32 && value < 127 ? Character(UnicodeScalar(value)) : "·")
            }
            if leading + Double(columns) * 33 + 19 <= rect.width {
                list.text(
                    ascii, rect.x + leading + 7 + Double(columns) * 24, y, Double(columns) * 9,
                    size: 11, ink: .muted, mono: true)
            }
        }
        if totalBytes > data.count {
            list.text(
                "Preview: first \(MetricFormatting.bytes(Double(data.count))) of \(MetricFormatting.bytes(Double(totalBytes)))",
                rect.x + 12, rect.y + rect.height - 24, rect.width - 24, size: 10, ink: .muted)
        }
    }
}

public extension ResourceViewKind {
    var commandID: CommandID {
        switch self {
        case .automatic: .viewAutomatic
        case .text: .viewText
        case .markdown: .viewMarkdown
        case .image: .viewImage
        case .hex: .viewHex
        case .chart: .viewChart
        case .csv: .viewCSV
        }
    }
    init?(commandID: CommandID) {
        guard let kind = Self.allCases.first(where: { $0.commandID == commandID }) else {
            return nil
        }
        self = kind
    }
}
