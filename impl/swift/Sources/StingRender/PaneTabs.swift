import Foundation
import StingProtocol

public enum TabPlacement: String, Codable, Sendable { case horizontal, vertical }

public struct PaneTab: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var resourceID: String?
    public var content: PaneContent = .resource
    public var navigationMode: NavigationPresentation?
    public var view: ResourceViewKind
    public var isPreview: Bool
    public var scroll: Double
    public init(
        id: String = UUID().uuidString, resourceID: String?, view: ResourceViewKind = .automatic,
        isPreview: Bool = false, scroll: Double = 0, content: PaneContent = .resource,
        navigationMode: NavigationPresentation? = nil
    ) {
        self.id = id
        self.resourceID = resourceID
        self.view = view
        self.isPreview = isPreview
        self.scroll = scroll
        self.content = content
        self.navigationMode = navigationMode
    }
    public func title(in index: WorkspaceIndex) -> String {
        switch content {
        case .resource:
            return resourceID.flatMap { index.node($0)?.displayTitle } ?? "Unavailable view"
        case .tree: return (navigationMode ?? .tree).title
        case .navigation: return "Navigation"
        case .inspector: return "Inspector"
        }
    }
    private enum CodingKeys: String, CodingKey {
        case id, resourceID, view, isPreview, scroll, content, navigationMode
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        resourceID = try values.decodeIfPresent(String.self, forKey: .resourceID)
        view = try values.decodeIfPresent(ResourceViewKind.self, forKey: .view) ?? .automatic
        isPreview = try values.decodeIfPresent(Bool.self, forKey: .isPreview) ?? false
        scroll = try values.decodeIfPresent(Double.self, forKey: .scroll) ?? 0
        content = try values.decodeIfPresent(PaneContent.self, forKey: .content) ?? .resource
        navigationMode = try values.decodeIfPresent(
            NavigationPresentation.self, forKey: .navigationMode)
    }
}

public struct Pane: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var content: PaneContent { activeTab?.content ?? .resource }
    public var tabs: [PaneTab]
    fileprivate var previousTabID: String?
    public var activeTabID: String? {
        didSet {
            guard activeTabID != oldValue else { return }
            if tabs.contains(where: { $0.id == oldValue }) { previousTabID = oldValue }
            else if previousTabID == activeTabID { previousTabID = nil }
        }
    }
    public var alternateTabID: String? {
        tabs.first { $0.id == previousTabID && $0.id != activeTabID }?.id
    }
    public var tabPlacement: TabPlacement = .horizontal
    public var isAutomaticPreviewPane = false
    /// Nil follows the user's default until this navigator chooses its own view.
    public var navigationMode: NavigationPresentation? {
        get { activeTab?.navigationMode }
        set {
            guard let newValue else { return }
            if let found = tabs.first(where: {
                $0.content == .tree && $0.navigationMode == newValue
            }) {
                activeTabID = found.id
            } else {
                let tab = PaneTab(resourceID: nil, content: .tree, navigationMode: newValue)
                tabs.append(tab)
                activeTabID = tab.id
            }
        }
    }
    public var activeTab: PaneTab? { tabs.first { $0.id == activeTabID } }
    public var resourceID: String? {
        get { activeTab?.resourceID }
        set {
            if let index = tabs.firstIndex(where: { $0.id == activeTabID }) {
                tabs[index].resourceID = newValue
            } else if let newValue {
                open(newValue)
            }
        }
    }
    public var view: ResourceViewKind {
        get { activeTab?.view ?? .automatic }
        set {
            if let index = tabs.firstIndex(where: { $0.id == activeTabID }) {
                tabs[index].view = newValue
            }
        }
    }
    public init(
        id: String = UUID().uuidString, resourceID: String? = nil, content: PaneContent = .resource
    ) {
        self.id = id
        self.tabs = []
        if let resourceID {
            let tab = PaneTab(id: id + "-initial", resourceID: resourceID)
            tabs = [tab]
            activeTabID = tab.id
        } else if content == .tree {
            tabs = NavigationPresentation.allCases.map {
                PaneTab(
                    id: id + "-" + $0.rawValue, resourceID: nil, content: .tree, navigationMode: $0)
            }
            activeTabID = tabs.first?.id
        } else if content != .resource {
            let tab = PaneTab(id: id + "-" + content.rawValue, resourceID: nil, content: content)
            tabs = [tab]
            activeTabID = tab.id
        }
    }
    public init(id: String = UUID().uuidString, tab: PaneTab) {
        self.id = id
        tabs = [tab]
        activeTabID = tab.id
    }
    public mutating func open(
        _ resourceID: String, view: ResourceViewKind = .automatic, preview: Bool = false
    ) {
        if let index = tabs.firstIndex(where: { $0.resourceID == resourceID && $0.view == view }) {
            activeTabID = tabs[index].id
            if !preview { keepTab(tabs[index].id) }
            return
        }
        guard tabs.count < 128 || (preview && tabs.contains(where: { $0.isPreview })) else {
            return
        }
        if !preview { isAutomaticPreviewPane = false }
        let tab = PaneTab(resourceID: resourceID, view: view, isPreview: preview)
        if preview, let index = tabs.firstIndex(where: { $0.isPreview }) {
            if tabs[index].id == previousTabID { previousTabID = nil }
            tabs[index] = tab
        } else {
            tabs.append(tab)
        }
        activeTabID = tab.id
    }
    public mutating func closeTab(_ id: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: index)
        if previousTabID == id { previousTabID = nil }
        if activeTabID == id {
            activeTabID = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)].id
        }
    }
    /// Deleted resources must not leave an active tab pointing at missing data.
    @discardableResult
    public mutating func removeUnavailableResources(in index: WorkspaceIndex) -> Bool {
        let previous = tabs
        let position = previous.firstIndex { $0.id == activeTabID } ?? 0
        let available = previous.filter { $0.content != .resource || index.node($0.resourceID) != nil }
        guard available.count != previous.count else { return false }
        tabs = available
        if !available.contains(where: { $0.id == previousTabID }) { previousTabID = nil }
        if !available.contains(where: { $0.id == activeTabID }) {
            activeTabID = previous.dropFirst(position).first { candidate in
                available.contains { $0.id == candidate.id }
            }?.id ?? available.last?.id
        }
        return true
    }
    public mutating func activateTab(_ id: String) {
        if tabs.contains(where: { $0.id == id }) { activeTabID = id }
    }
    public mutating func keepTab(_ id: String) {
        if let index = tabs.firstIndex(where: { $0.id == id }) {
            tabs[index].isPreview = false
            isAutomaticPreviewPane = false
        }
    }
    public mutating func saveScroll(_ scroll: Double) {
        if let index = tabs.firstIndex(where: { $0.id == activeTabID }) {
            tabs[index].scroll = max(0, scroll.isFinite ? scroll : 0)
        }
    }
    private enum CodingKeys: String, CodingKey {
        case id, content, resourceID, view, tabs, activeTabID, tabPlacement, navigationMode,
            isAutomaticPreviewPane, previousTabID
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        isAutomaticPreviewPane = try values.decodeIfPresent(Bool.self, forKey: .isAutomaticPreviewPane) ?? false
        let legacyContent =
            try values.decodeIfPresent(PaneContent.self, forKey: .content) ?? .resource
        tabs = try values.decodeIfPresent([PaneTab].self, forKey: .tabs) ?? []
        activeTabID = try values.decodeIfPresent(String.self, forKey: .activeTabID)
        tabPlacement =
            try values.decodeIfPresent(TabPlacement.self, forKey: .tabPlacement) ?? .horizontal
        let legacyMode = try values.decodeIfPresent(
            NavigationPresentation.self, forKey: .navigationMode)
        if !values.contains(.tabs),
            let resource = try values.decodeIfPresent(String.self, forKey: .resourceID)
        {
            let tab = PaneTab(
                id: id + "-initial", resourceID: resource,
                view: try values.decodeIfPresent(ResourceViewKind.self, forKey: .view) ?? .automatic
            )
            tabs = [tab]
            activeTabID = tab.id
        }
        if tabs.isEmpty, legacyContent != .resource {
            let migrated = Pane(id: id, content: legacyContent)
            tabs = migrated.tabs
            activeTabID = migrated.activeTabID
            if let legacyMode { navigationMode = legacyMode }
        }
        if !tabs.contains(where: { $0.id == activeTabID }) { activeTabID = tabs.first?.id }
        let previous = try values.decodeIfPresent(String.self, forKey: .previousTabID)
        previousTabID = tabs.first { $0.id == previous && $0.id != activeTabID }?.id
    }
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(content, forKey: .content)
        try values.encode(tabs, forKey: .tabs)
        try values.encodeIfPresent(activeTabID, forKey: .activeTabID)
        try values.encodeIfPresent(alternateTabID, forKey: .previousTabID)
        if isAutomaticPreviewPane { try values.encode(true, forKey: .isAutomaticPreviewPane) }
        try values.encode(tabPlacement, forKey: .tabPlacement)
        try values.encodeIfPresent(navigationMode, forKey: .navigationMode)
        try values.encodeIfPresent(resourceID, forKey: .resourceID)
        try values.encode(view, forKey: .view)
    }
}

public struct PaneControlTarget: ControlTargetValue, Equatable, Sendable {
    public let paneID: String
    public let itemID: String
    public init(_ paneID: String, _ itemID: String) {
        self.paneID = paneID
        self.itemID = itemID
    }

}

public extension PaneTree {
    func updating(_ id: String, _ change: (inout Pane) -> Void) -> PaneTree {
        switch self {
        case .empty: return self
        case .leaf(var pane):
            if pane.id == id { change(&pane) }
            return .leaf(pane)
        case .split(let axis, let ratio, let a, let b):
            return .split(axis, ratio, a.updating(id, change), b.updating(id, change))
        case .group(let group, let children):
            return .group(id: group, children: children.updating(id, change))
        }
    }
    func opening(
        _ id: String, resource: String, view: ResourceViewKind = .automatic, preview: Bool = false,
        activate: Bool = true
    ) -> PaneTree {
        updating(id) {
            let previous = $0.activeTabID
            let alternate = $0.previousTabID
            $0.open(resource, view: view, preview: preview)
            if !activate, let previous, $0.tabs.contains(where: { $0.id == previous }) {
                $0.activateTab(previous)
                $0.previousTabID = alternate
            }
        }
    }
}

public extension CanvasState {
    /// Snapshot the active tab's live position before detaching any tab. Background
    /// tabs keep their own saved position rather than inheriting the active view's.
    mutating func prepareTabTransfer(_ target: PaneControlTarget) -> PaneTab? {
        guard let pane = panes.leaves.first(where: { $0.id == target.paneID }),
            pane.tabs.contains(where: { $0.id == target.itemID })
        else { return nil }
        let liveScroll = paneScroll[pane.id] ?? pane.activeTab?.scroll ?? 0
        panes = panes.updating(pane.id) { $0.saveScroll(liveScroll) }
        return panes.leaves.first(where: { $0.id == pane.id })?.tabs.first(where: {
            $0.id == target.itemID
        })
    }

    /// When a transfer reveals another tab, install that tab's position in the
    /// live pane before drawing or persisting the layout again.
    mutating func restoreActiveTabScroll(in paneID: String) {
        guard let pane = panes.leaves.first(where: { $0.id == paneID }) else {
            paneScroll.removeValue(forKey: paneID)
            return
        }
        paneScroll[paneID] = pane.activeTab?.scroll ?? 0
    }
}

public extension PaneTree {
    func movingTab(
        _ tabID: String, from source: String, to destination: String, before: String? = nil
    ) -> PaneTree {
        guard let origin = leaves.first(where: { $0.id == source }),
            let target = leaves.first(where: { $0.id == destination }),
            var tab = origin.tabs.first(where: { $0.id == tabID }), before != tabID
        else { return self }
        guard destination == source || target.tabs.count < 128 else { return self }
        tab.isPreview = false
        var result = updating(source) { $0.closeTab(tabID) }
        result = result.updating(destination) { pane in
            let position =
                before.flatMap { id in pane.tabs.firstIndex(where: { $0.id == id }) }
                ?? pane.tabs.count
            pane.tabs.insert(tab, at: position)
            pane.activeTabID = tab.id
        }
        return result
    }
}
