import OneShotUI
import Foundation
import StingProtocol

public struct OpenViewsProjection: Sendable {
    public struct Key: Equatable, Sendable {
        private struct Tab: Equatable, Sendable {
            let id: String
            let resourceID: String?
            let content: PaneContent
            let mode: NavigationPresentation?
            let preview: Bool
            init(_ tab: PaneTab) {
                id = tab.id
                resourceID = tab.resourceID
                content = tab.content
                mode = tab.navigationMode
                preview = tab.isPreview
            }
        }
        private struct Group: Equatable, Sendable {
            let id: String
            let tabs: [Tab]
        }
        private let panes: [Group]
        let query: String
        let revision: Int
        public init(state: CanvasState, revision: Int) {
            panes = state.panes.leaves.map { Group(id: $0.id, tabs: $0.tabs.map(Tab.init)) }
            query = state.openViewsQuery
            self.revision = revision
        }
    }
    public struct Entry: Sendable {
        public enum Kind: Sendable { case heading, tab, empty }
        public let id, paneID, title: String
        public let kind: Kind
        public let target: PaneControlTarget?
        public let icon: IconName?
        public let preview: Bool
        public let y, height: Double
        public let paneNumber: Int
    }
    public let entries: [Entry]
    public let tabs: [Entry]
    public let byID: [String: Int]
    public let height: Double
    public init(state: CanvasState, index: WorkspaceIndex) {
        let search = SearchQuery(state.openViewsQuery)
        var entries: [Entry] = [], y = 8.0
        for (i, pane) in state.panes.leaves.enumerated() {
            let matches = pane.tabs.filter {
                search.score(
                    title: $0.title(in: index),
                    keywords: ["Pane \(i+1)", $0.content.rawValue, $0.isPreview ? "preview" : ""])
                    != nil
            }
            if !search.isEmpty, matches.isEmpty { continue }
            let title = "Pane \(i+1) · \(matches.count) view\(matches.count == 1 ? "":"s")"
            entries.append(
                Entry(
                    id: "heading:" + pane.id, paneID: pane.id, title: title, kind: .heading,
                    target: nil, icon: nil, preview: false, y: y, height: 30, paneNumber: i + 1))
            y += 30
            if matches.isEmpty {
                entries.append(
                    Entry(
                        id: "empty:" + pane.id, paneID: pane.id, title: "No open views",
                        kind: .empty, target: nil, icon: nil, preview: false, y: y, height: 34,
                        paneNumber: i + 1))
                y += 34
            }
            for tab in matches {
                let target = PaneControlTarget(pane.id, tab.id)
                let icon: IconName
                switch tab.content {
                case .resource:
                    icon =
                        tab.resourceID.flatMap { index.node($0) }.map {
                            IconName(kind: $0.content.kind)
                        } ?? .warning
                case .tree: icon = .workspace
                case .navigation: icon = .folder
                case .inspector: icon = .information
                }
                entries.append(
                    Entry(
                        id: target.encoded, paneID: pane.id, title: tab.title(in: index),
                        kind: .tab, target: target, icon: icon, preview: tab.isPreview, y: y,
                        height: 34, paneNumber: i + 1))
                y += 34
            }
        }
        self.entries = entries
        tabs = entries.filter { $0.target != nil }
        height = y + 8
        byID = Dictionary(
            uniqueKeysWithValues: entries.enumerated().map { ($0.element.id, $0.offset) })
    }
    public func moved(from cursor: String?, by delta: Int) -> String? {
        guard !tabs.isEmpty else { return nil }
        let current =
            cursor.flatMap { id in tabs.firstIndex { $0.id == id } }
            ?? (delta < 0 ? tabs.count : -1)
        return tabs[min(tabs.count - 1, max(0, current + min(tabs.count, max(-tabs.count, delta))))]
            .id
    }
    public func visibleIndices(scroll: Double, height: Double) -> Range<Int> {
        guard height > 0 else { return 0..<0 }
        var low = 0, high = entries.count
        while low < high {
            let mid = (low + high) / 2
            if entries[mid].y + entries[mid].height <= scroll { low = mid + 1 } else { high = mid }
        }
        let first = low
        high = entries.count
        while low < high {
            let mid = (low + high) / 2
            if entries[mid].y < scroll + height { low = mid + 1 } else { high = mid }
        }
        return first..<low
    }
    public func clampedScroll(_ proposed: Double, in body: Rect) -> Double {
        min(max(0, proposed.isFinite ? proposed : 0), max(0, height - body.height))
    }
    public func revealing(_ id: String, scroll: Double, in body: Rect) -> Double {
        guard let i = byID[id] else { return clampedScroll(scroll, in: body) }
        let entry = entries[i]
        return clampedScroll(
            max(min(scroll, entry.y), entry.y + entry.height - body.height), in: body)
    }
}

public struct OpenViewsLayout: Sendable {
    public let toolbar, search, body: Rect
    public init(in rect: Rect) {
        let height = min(48, max(0, rect.height))
        toolbar = Rect(rect.x, rect.y, rect.width, height)
        search = Rect(rect.x + 8, rect.y + 6, max(0, rect.width - 16), min(36, max(0, height - 12)))
        body = Rect(rect.x, rect.y + height, rect.width, max(0, rect.height - height))
    }
    public static func height(state: CanvasState) -> Double {
        state.openViewsProjection?.height
            ?? state.panes.leaves.reduce(16) { $0 + 30 + Double(max(1, $1.tabs.count)) * 34 }
    }
    public static func draw(
        state: CanvasState, index: WorkspaceIndex, paneID: String = "", in rect: Rect,
        scroll: Double, into list: inout DisplayList
    ) {
        let geometry = Self(in: rect),
            projection =
                state.openViewsProjection ?? OpenViewsProjection(state: state, index: index)
        let firstHit = list.hits.count
        list.commands.append(.clip(rect))
        defer {
            list.commands.append(.unclip)
            list.clipHits(from: firstHit, to: rect)
        }
        let editor = UIControls.search(
            in: geometry.search, hasQuery: !state.openViewsQuery.isEmpty,
            focused: state.openViewsSearchFocused == paneID,
            fillsBackground: false, clearAction: .openViewsClear, clearValue: paneID, into: &list)
        let focus = Rect(
            geometry.search.x, geometry.search.y,
            max(0, geometry.search.width - (!state.openViewsQuery.isEmpty ? 34 : 0)),
            geometry.search.height)
        list.hits.append(
            HitRegion(
                focus, .openViewsSearch, paneID, accessibility: .init(label: "Find an open view",
                hidden: state.nativeOpenViewsSearch.contains(paneID))))
        if !state.nativeOpenViewsSearch.contains(paneID) {
            list.text(
                state.openViewsQuery.isEmpty ? "Find an open view…" : state.openViewsQuery,
                editor.x, editor.y + 2, editor.width, size: 13,
                ink: state.openViewsQuery.isEmpty ? .muted : .text)
        }
        list.commands.append(.clip(geometry.body))
        defer { list.commands.append(.unclip) }
        if projection.tabs.isEmpty, !SearchQuery(state.openViewsQuery).isEmpty {
            UIControls.emptyState(
                "No matching views", detail: "Try another name or pane number.", in: geometry.body,
                actionTitle: "Clear search", action: .openViewsClear, value: paneID, into: &list)
            return
        }
        let offset = projection.clampedScroll(scroll, in: geometry.body)
        let moving = state.openViewsRowPositions.contains { id, y in
            projection.byID[id].map { abs(projection.entries[$0].y - y) > 0.01 } ?? false
        }
        var candidates = Set(
            projection.visibleIndices(scroll: offset, height: geometry.body.height))
        for id in state.openViewsRowPositions.keys {
            if let i = projection.byID[id] { candidates.insert(i) }
        }
        for i in candidates.sorted() {
            let entry = projection.entries[i]
            let y = geometry.body.y + (state.openViewsRowPositions[entry.id] ?? entry.y) - offset
            let row = Rect(rect.x + 8, y, max(0, rect.width - 16), entry.height - 2)
            guard row.y + row.height > geometry.body.y,
                row.y < geometry.body.y + geometry.body.height
            else { continue }
            if moving { list.fill(Rect(rect.x, y, rect.width, entry.height), .opaquePanel) }
            switch entry.kind {
            case .heading:
                list.text(
                    entry.title, row.x + 6, row.y + 8, max(0, row.width - 12), size: 10, ink: .muted
                )
                let hit = row.clipped(to: geometry.body)
                list.hits.append(
                    HitRegion(
                        hit, .focusPane, entry.paneID, accessibility: .init(label: "Focus " + entry.title)))
            case .empty:
                list.text(
                    entry.title, row.x + 18, row.y + 8, max(0, row.width - 30), size: 11,
                    ink: .muted)
                list.hits.append(
                    HitRegion(
                        row.clipped(to: geometry.body), .feedbackStatus, entry.title,
                        accessibility: .init(label: entry.title)))
            case .tab:
                let selected =
                    state.activePane == entry.paneID
                    && state.panes.leaves.first(where: { $0.id == entry.paneID })?.activeTabID
                        == entry.target?.itemID
                let focused = state.activePane == paneID && state.openViewsCursor == entry.id
                UIControls.listRow(
                    in: row, selected: selected || focused,
                    hovered: state.openViewsHovered == entry.id,
                    focused: focused && state.openViewsSearchFocused != paneID, into: &list)
                if let icon = entry.icon {
                    list.commands.append(.icon(Rect(row.x + 9, row.y + 9, 14, 14), icon, .muted))
                }
                list.text(
                    entry.title + (entry.preview ? " · Preview" : ""), row.x + 32, row.y + 8,
                    max(0, row.width - 64), size: 12)
                let select = Rect(row.x, row.y, max(0, row.width - 30), row.height).clipped(
                    to: geometry.body)
                list.hits.append(
                    HitRegion(
                        select, .tabSelect, entry.id,
                        accessibility: .init(label: "Open \(entry.title) in pane \(entry.paneNumber)"
                            + (entry.preview ? ", preview" : "")
                            + (selected ? ", current view" : ""))))
                let close = Rect(row.x + max(0, row.width - 28), row.y + 3, min(24, row.width), 26)
                list.commands.append(.icon(close.inset(6), .close, .muted))
                list.hits.append(
                    HitRegion(
                        close.clipped(to: geometry.body), .tabClose, entry.id,
                        accessibility: .init(label: "Close view of " + entry.title)))
            }
        }
    }
}
