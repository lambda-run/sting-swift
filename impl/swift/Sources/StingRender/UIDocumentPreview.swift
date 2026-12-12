import OneShotUI
import Foundation

public enum UIDocumentControls {
    public static func identity(namespace: String, kind: String, index: Int) -> String? {
        namespace.isEmpty ? nil : "document.\(kind):\(namespace):\(index)"
    }
    public static func isCopy(_ hit: HitRegion) -> Bool {
        UISourcePreview.isCopy(hit)
            || (hit.action == .copyText && hit.keyboardID?.hasPrefix("document.") == true)
    }
    public static func isLink(_ hit: HitRegion) -> Bool {
        hit.action == .openLink && hit.keyboardID?.hasPrefix("document.link:") == true
    }
    public static func isNavigable(_ hit: HitRegion) -> Bool {
        isCopy(hit) || isLink(hit) || [.svgPresentation, .previewNavigation, .csvColumnMenu].contains(hit.action)
            || ChatPinLayout.isControl(hit.action)
    }
    public static func navigation(_ hits: [HitRegion]) -> [HitRegion] {
        var seen = Set<String>()
        let unique = hits.filter { hit in
            guard hit.acceptsInput else { return false }
            guard isLink(hit), let id = hit.keyboardID else { return true }
            return seen.insert(id).inserted
        }
        guard unique.contains(where: isLink) else { return unique }
        return unique.enumerated().sorted { a, b in
            if abs(a.element.rect.y - b.element.rect.y) > 0.01 {
                return a.element.rect.y < b.element.rect.y
            }
            if abs(a.element.rect.x - b.element.rect.x) > 0.01 {
                return a.element.rect.x < b.element.rect.x
            }
            return a.offset < b.offset
        }.map(\.element)
    }
    public static func focus(
        _ hit: HitRegion, among hits: [HitRegion] = [], into list: inout DisplayList
    ) {
        guard UIControls.showsFocusOutlines else { return }
        var bounds = hit.rect
        if isLink(hit), let id = hit.keyboardID {
            let parts = hits.filter { $0.action == .openLink && $0.keyboardID == id }
            if let first = parts.first {
                guard first.rect == hit.rect else { return }
                for part in parts.dropFirst() {
                    let left = min(bounds.x, part.rect.x), top = min(bounds.y, part.rect.y)
                    bounds = Rect(
                        left, top,
                        max(bounds.x + bounds.width, part.rect.x + part.rect.width) - left,
                        max(bounds.y + bounds.height, part.rect.y + part.rect.height) - top)
                }
            }
        }
        list.commands.append(
            .roundedStroke(bounds.inset(isLink(hit) ? -2 : -3), isLink(hit) ? 4 : 8, 2, .accent))
    }
    public static func copy(
        _ title: String = "Copy", label: String, value: String, id: String?, in rect: Rect,
        viewport: Rect, iconOnly: Bool = false, into list: inout DisplayList
    ) {
        let visible = rect.clipped(to: viewport).clipped(to: Rect(0, 0, list.width, list.height))
        guard rect.width >= (iconOnly ? 30 : 48), rect.height >= 24, visible.contains(rect) else {
            return
        }
        let first = list.hits.count
        UIControls.button(
            iconOnly ? "" : title, in: rect, variant: iconOnly ? .ghost : .secondary,
            state: value.isEmpty ? .disabled : .normal, icon: iconOnly ? .copy : nil,
            action: .copyText, value: value, accessibilityLabel: label, fillsBackground: false,
            into: &list)
        for index in first..<list.hits.count {
            list.hits[index].rect = visible
            list.hits[index].keyboardID = id
        }
    }
}

/// Shared block chrome for literal code and document tables. Text rows retain
/// their measured layout; buttons use the same native copy adapter as sources.
public enum UIDocumentBlock {
    public static func draw(
        title: String, copyTitle: String = "Copy", copyLabel: String, text: String, id: String?,
        in rect: Rect, viewport: Rect, into list: inout DisplayList
    ) {
        guard rect.clipped(to: viewport).width > 0, rect.clipped(to: viewport).height > 0 else {
            return
        }
        list.commands.append(.rounded(rect, 10, .raised))
        list.commands.append(.roundedStroke(rect, 10, 1, .line))
        let iconOnly = title == "LaTeX"
        let buttonWidth = iconOnly ? 30.0 : (copyTitle == "Copy" ? 76.0 : 98)
        let captionWidth = max(0, rect.width - buttonWidth - 36)
        if captionWidth >= 40 {
            list.text(
                title, rect.x + 12, rect.y + 11, captionWidth, size: 10, ink: .muted, mono: true)
        }
        UIDocumentControls.copy(
            copyTitle, label: copyLabel, value: text, id: id,
            in: Rect(rect.x + rect.width - buttonWidth - 10, rect.y + 5, buttonWidth, 30),
            viewport: viewport, iconOnly: iconOnly, into: &list)
    }
}

/// Readable document columns, a sticky partial-file notice and an owned empty
/// state. The notebook uses the same Markdown renderer for message bodies.
public enum UIDocumentPreview {
    public static func needsPreparation(_ source: String) -> Bool { source.utf8.count >= 8 * 1024 }
    public static func draw(
        _ markdown: String, resourceID: String = "document", partial: Bool = false,
        owner: PaneControlTarget? = nil, focused: Bool = false,
        prepared: MarkdownRenderer.Prepared? = nil, defersPreparation: Bool = false,
        preparationID: String? = nil, at time: Double = 0, reduceMotion: Bool = false,
        in rect: Rect, scroll: Double = 0, into list: inout DisplayList
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let width = min(820, rect.width),
            column = Rect(rect.x + (rect.width - width) / 2, rect.y, width, rect.height)
        let firstHit = list.hits.count
        list.commands.append(.clip(rect))
        defer {
            list.commands.append(.unclip)
            list.clipHits(from: firstHit, to: rect) { hit in
                hit.action == .resourceEdit ? (24, 24) : (1, 1)
            }
        }
        let notice = partial ? min(56, max(0, column.height)) : 0
        if partial {
            UIControls.inlineFeedback(
                "Partial file preview. The rest of this document is not loaded.", tone: .warning,
                in: Rect(column.x + 8, column.y + 4, max(0, column.width - 16), max(0, notice - 8)),
                into: &list)
        }
        let body = Rect(column.x, column.y + notice, column.width, max(0, column.height - notice))
        if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            UIContentState.draw(
                "Empty document",
                detail: owner == nil
                    ? "This document has no text to display." : "Open the editor to start writing.",
                icon: .note, in: body,
                action: owner.map { .init("Start writing", .resourceEdit, value: $0.encoded) },
                focused: focused, into: &list)
        } else {
            guard body.width > 0, body.height > 0 else { return }
            if defersPreparation, needsPreparation(markdown) {
                if list.documentPreparations == nil { list.documentPreparations = [] }
                list.documentPreparations?.append(
                    .init(
                        id: preparationID ?? resourceID, source: markdown, width: width,
                        viewport: body, anchor: list.commands.count))
                let previous =
                    prepared?.source == markdown && prepared?.presentationIsCurrent == true
                    ? prepared : nil
                let current =
                    previous?.width == width
                    ? previous : MarkdownRenderer.cached(markdown: markdown, width: width)
                if let current {
                    MarkdownRenderer().draw(
                        layout: current.layout, in: body, scroll: scroll, namespace: resourceID,
                        into: &list)
                } else if let previous {
                    let notice = min(32, max(0, body.height)),
                        reading = Rect(body.x, body.y, body.width, max(0, body.height - notice))
                    MarkdownRenderer().draw(
                        layout: previous.layout, in: reading, scroll: scroll, namespace: resourceID,
                        into: &list)
                    UIControls.inlineFeedback(
                        "Updating layout…", tone: .neutral,
                        in: Rect(
                            body.x + 8, body.y + body.height - notice, max(0, body.width - 16),
                            notice), into: &list)
                } else {
                    UIContentState.draw(
                        "Preparing document…", detail: "Formatting text, code and tables.",
                        kind: .loading, in: body, at: time, reduceMotion: reduceMotion, into: &list)
                }
            } else {
                MarkdownRenderer().draw(
                    markdown: markdown, in: body, scroll: scroll, namespace: resourceID, into: &list
                )
            }
        }
    }
}
