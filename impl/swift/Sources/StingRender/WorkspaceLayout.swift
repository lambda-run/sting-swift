import OneShotUI
import Foundation
import StingProtocol

public struct CanvasState: Sendable {
    public var selectedID: String? = nil
    public var executionResourceID: String?
    public var modelUsage: ModelUsageSummary?
    public var messageRunTarget: String?
    public var messageRunAnchor: Rect?
    public var messageRunScroll = 0.0
    public var selectedIDs: Set<String> = []
    public var visualRows = false
    public var highlightedID: String?
    public var expanded: Set<String> = []
    public var collapsed: Set<String> = []
    public func isExpanded(_ id: String) -> Bool {
        expanded.contains(id)
            || ((!query.isEmpty || [.running, .chats, .files].contains(quickView))
                && !collapsed.contains(id))
    }
    public func isExpanded(_ node: ResourceNode, rootID: String? = nil) -> Bool {
        guard !collapsed.contains(node.id) else { return false }
        return node.id == rootID || isExpanded(node.id)
            || node.content == .workspace || node.content.isLocalMachine
    }
    public var query = ""
    public var treeScroll = 0.0
    public var treeRowPositions: [String: Double] = [:]
    public var navigationPresentation: NavigationPresentation = .tree
    public var tabScroll: [String: Double] = [:]
    public var tabSelectionPositions: [String: Double] = [:]
    public var transcriptPointer: (x: Double, y: Double)?
    public var hoveredTab: PaneControlTarget?
    public var navigationSelectionPositions: [String: Double] = [:]
    public var navigationHoverPane: String?
    public var navigationHovered: QuickView?
    public var navigatorScroll: [String: Double] = [:]
    public var openViewsQuery = ""
    public var openViewsCursor: String?
    public var openViewsHovered: String?
    public var openViewsSearchFocused: String?
    public var nativeOpenViewsSearch: Set<String> = []
    public var openViewsProjection: OpenViewsProjection?
    public var openViewsRowPositions: [String: Double] = [:]
    public func navigationMode(for pane: Pane) -> NavigationPresentation {
        pane.navigationMode ?? navigationPresentation
    }
    public var tubeMap = TubeMapState()
    public var tubeGraphs: [String: AgentTubeGraph] = [:]
    public var tubeInspection: TubeInspection?
    public var selectedTaskID: String?
    public var tasksScroll = 0.0
    public var taskTraceVisible = true
    public var taskTraceCollapsed: Set<String> = []
    public var taskTraceScroll = 0.0
    public var taskTraceHorizontal = 0.0
    public var paneScroll: [String: Double] = [:]
    public var csvInlineScroll: [String: Double] = [:]
    public var csvHorizontalScroll: [String: Double] = [:]
    public var csvSelections: [String: CSVSelection] = [:]
    public var csvColumnWidths: [String: [Int: Double]] = [:]
    public var csvOptions: [String: CSVTableOptions] = [:]
    public var csvSourceTabs: Set<String> = []
    public var csvResizeGuide: (tab: String, x: Double)?
    public var inspectorContents: [String: ResourceInspectorContent] = [:]
    public var inputHeights: [String: Double] = [:]
    public var activityState = ActivityViewState()
    public var selectedChatPins: [String: String] = [:]
    public var notebooks: [String: Notebook] = [:]
    public var transcriptLineNumbers: LineNumberMode = .absolute
    public var workspaceLineNumbers: LineNumberMode = .absolute
    public var editorLineNumbers: LineNumberMode = .absolute
    public var transcriptCursors: [String: TranscriptCursor] = [:]
    public var sourceLines: [String: Int] = [:]
    public var defersNotebookPreparation = false
    public var playingAudioID: String?
    public var meetingPlayback: [String: MeetingPlaybackDisplay] = [:]
    public var meetingCapture: (id: String, display: MeetingCaptureDisplay)?
    public internal(set) var paneFocusHistory: [String] = []
    public private(set) var zoomedPaneID: String?
    public var paneIsZoomed: Bool { panes.leaves.contains { $0.id == zoomedPaneID } }
    public mutating func togglePaneZoom() {
        guard panes.leaves.contains(where: { $0.id == activePane }) else { return }
        zoomedPaneID = paneIsZoomed ? nil : activePane
    }
    public func paneFrames(in rect: Rect) -> [String: Rect] {
        if let zoomedPaneID, paneIsZoomed { return [zoomedPaneID: rect] }
        return panes.frames(in: rect)
    }
    public var activePane = "tree" {
        didSet {
            guard activePane != oldValue else { return }
            zoomedPaneID = nil
            let live = Set(panes.leaves.map(\.id))
            paneFocusHistory.removeAll { $0 == oldValue || $0 == activePane || !live.contains($0) }
            if live.contains(oldValue) { paneFocusHistory.insert(oldValue, at: 0) }
        }
    }
    public var sidebar = true
    public var quickView: QuickView = .all
    public var treeGuides = true
    public var treeColumnDividers = false
    public var showHiddenFiles = false
    public var avatarNormalPath: String?
    public var inscriptionPath: String?
    public var inscriptionHovered = false
    public var notificationBadge: NotificationBadge = .unread(0)
    public var attentionPulsing = false
    public var attentionInk = Ink(0.45, 0.8, 1)
    public var animationTime = 0.0
    public var reduceMotion = false
    public var glass = false
    public var roundedPanes = true
    public var paneGap = UISpacing.sm.points
    public var outerPadding = UISpacing.sm.points
    public var surfaceInsets: WorkspaceStyle.EdgeInsets {
        .init(
            left: sidebar && sidebarPlacement == .left ? paneGap : outerPadding,
            top: outerPadding,
            right: sidebar && sidebarPlacement == .right ? paneGap : outerPadding,
            bottom: paneGap)
    }
    public var sidebarWidth = WorkspaceStyle.sidebarWidth
    public var sidebarPlacement: SidebarPlacement = .left
    public var columns: [MetricColumn] = [.status, .tokens, .tps, .ram]
    public var slots = MetricSlots()
    public var sortColumn: MetricColumn?
    public var sortByName = false
    public var sortDescending = true
    public var resourceSortField: ResourceSortField {
        get { sortByName ? .name : sortColumn.map { .metric($0) } ?? .source }
        set {
            sortDescending = newValue.initialDescending
            sortByName = newValue == .name
            if case .metric(let metric) = newValue { sortColumn = metric } else { sortColumn = nil }
        }
    }
    public var panes: PaneTree = .split(
        .horizontal, 0.82,
        .split(
            .vertical, 0.55, .leaf(Pane(id: "tree", resourceID: nil, content: .tree)),
            .leaf(Pane(id: "main", resourceID: nil))),
        .leaf(Pane(id: "inspector", resourceID: nil, content: .inspector)))
    public var hiddenInspectors: [PaneAttachment] = []
    public var hiddenNavigation: [PaneAttachment] = []
    public var normalMode = true
    public var editing: [String: String] = [:]
    public var binary: [String: BinaryDocument] = [:]
    public var contentActionFocus: String?
    public var previewLoading: Set<String> = []
    public var previewFailures: [String: String] = [:]
    public var previewSyntax: [String: SourceSyntax] = [:]
    public var fullPreviewText: [String: String] = [:]
    public var preparedDocuments: [String: MarkdownRenderer.Prepared] = [:]
    public var defersDocumentPreparation = false
    public var binaryFailures: [String: String] = [:]
    public var hexEditorChrome: [String: UIHexEditorState] = [:]
    public var hexEditing: [String: String] = [:]
    public var hexBytes: [String: Data] = [:]
    public var hexSelections: [String: Int] = [:]
    public var pendingKeys = ""
    public init() {}
}

public struct TreeProjection: Sendable {
    public struct Row: Sendable {
        public let id: String
        public let depth: Int
    }
    public let rows: [Row]
    public let rowIndices: [String: Int]
    public let subtreeEnds: [String: Int]

    public init(rows: [(ResourceNode, Int)]) {
        self.init(entries: rows.map { Row(id: $0.0.id, depth: $0.1) })
    }

    fileprivate init(entries: [Row]) {
        rows = entries
        var indices: [String: Int] = [:], ends: [String: Int] = [:], stack: [Int] = []
        indices.reserveCapacity(rows.count)
        for (i, row) in rows.enumerated() {
            if indices[row.id] == nil { indices[row.id] = i }
            while let last = stack.last, rows[last].depth >= row.depth {
                ends[rows[last].id] = i - 1
                stack.removeLast()
            }
            stack.append(i)
        }
        for i in stack { ends[rows[i].id] = rows.count - 1 }
        rowIndices = indices
        subtreeEnds = ends
    }
}
public struct TreeProjectionKey: Equatable, Sendable {
    private let revision: Int
    private let query: String
    private let view: QuickView
    private let hidden: Bool
    private let expanded, collapsed: Set<String>
    private let column: MetricColumn?
    private let descending: Bool
    private let byName: Bool
    public init(revision: Int, state: CanvasState) {
        self.revision = revision
        query = state.query
        view = state.quickView
        hidden = state.showHiddenFiles
        expanded = state.expanded
        collapsed = state.collapsed
        column = state.sortColumn
        descending = state.sortDescending
        byName = state.sortByName
    }
}
public struct WorkspaceLayout: Sendable {
    public init() {}
    public func workspaceRect(
        width: Double, height: Double, sidebar: Bool = true,
        sidebarWidth: Double = WorkspaceStyle.sidebarWidth, paneGap: Double = 8,
        outerPadding: Double? = nil, sidebarPlacement: SidebarPlacement = .left
    ) -> Rect {
        let reserved = sidebar ? min(sidebarWidth, max(0, width - 240)) : 0
        let origin = sidebarPlacement == .left ? reserved : 0
        return Rect(
            origin, WorkspaceChrome.height, max(0, width - reserved),
            max(
                0,
                height - WorkspaceStyle.footerHeight - WorkspaceChrome.height
                    - (outerPadding ?? paneGap)))
    }
    public func sidebarRect(
        width: Double, height: Double, sidebarWidth: Double, paneGap: Double,
        outerPadding: Double? = nil, placement: SidebarPlacement
    ) -> Rect {
        let outer = outerPadding ?? paneGap
        let reserved = min(sidebarWidth, max(0, width - 240))
        let origin = placement == .left ? outer : width - reserved
        return Rect(
            origin, WorkspaceChrome.height + outer, max(0, reserved - outer),
            max(
                0,
                height - WorkspaceChrome.height - WorkspaceStyle.footerHeight - 2 * outer - paneGap)
        )
    }
    private func drawNavigation(
        state: CanvasState, paneID: String = "sidebar", in rect: Rect, into list: inout DisplayList
    ) {
        WorkspaceNavigation.draw(
            selected: state.quickView, in: rect,
            position: state.navigationSelectionPositions[paneID],
            hovered: state.navigationHoverPane == paneID ? state.navigationHovered : nil,
            scroll: state.navigatorScroll[paneID] ?? 0, into: &list)
    }
    public func rows(
        snapshot: WorkspaceSnapshot, state: CanvasState, index suppliedIndex: WorkspaceIndex? = nil,
        rootID: String? = nil
    ) -> [(ResourceNode, Int)] {
        let index = suppliedIndex ?? WorkspaceIndex(snapshot)
        return treeRows(snapshot: snapshot, state: state, index: index, rootID: rootID).compactMap { row in
            index.node(row.id).map { ($0, row.depth) }
        }
    }

    public func projection(snapshot: WorkspaceSnapshot, state: CanvasState, index: WorkspaceIndex,
        rootID: String? = nil) -> TreeProjection {
        TreeProjection(entries: treeRows(snapshot: snapshot, state: state, index: index, rootID: rootID))
    }

    private func treeRows(snapshot: WorkspaceSnapshot, state: CanvasState, index: WorkspaceIndex,
        rootID: String?) -> [TreeProjection.Row] {
        var result: [TreeProjection.Row] = []
        let query = SearchQuery(state.query)
        let filtering = state.quickView != .all || !query.isEmpty
        let matches =
            filtering
            ? Set(
                snapshot.nodes.filter {
                    state.quickView.includes($0, index: index)
                        && query.score(title: $0.displayTitle, keywords: [$0.content.text]) != nil
                }.map(\.id)) : []
        var visible = matches
        if state.quickView != .all || !state.query.isEmpty {
            for id in matches {
                var parent = index.node(id)?.parentID
                while let id = parent {
                    guard visible.insert(id).inserted else { break }
                    parent = index.node(id)?.parentID
                }
            }
        }
        func orderedChildren(_ parent: String?) -> [Int] {
            var children = index.childPositions(of: parent)
            if state.sortByName {
                children = children.enumerated().sorted { a, b in
                    let comparison = index.node(at: a.element).displayTitle.localizedStandardCompare(
                        index.node(at: b.element).displayTitle)
                    return comparison == .orderedSame
                        ? a.offset < b.offset
                        : (state.sortDescending
                            ? comparison == .orderedDescending : comparison == .orderedAscending)
                }.map(\.element)
            } else if let column = state.sortColumn {
                children = children.enumerated().sorted { a, b in
                    if column == .status {
                        let lhs = index.node(at: a.element).status.rawValue, rhs = index.node(at: b.element).status.rawValue
                        return lhs == rhs
                            ? a.offset < b.offset : (state.sortDescending ? lhs > rhs : lhs < rhs)
                    }
                    let lhs = column.number(in: index.aggregate(index.node(at: a.element).id)),
                        rhs = column.number(in: index.aggregate(index.node(at: b.element).id))
                    if lhs == rhs { return a.offset < b.offset }
                    if lhs == nil { return false }
                    if rhs == nil { return true }
                    return state.sortDescending ? lhs! > rhs! : lhs! < rhs!
                }.map(\.element)
            }
            return children
        }
        let roots = rootID.map { index.position(of: $0).map { [$0] } ?? [] } ?? orderedChildren(nil)
        var pending = roots.reversed().map { ($0, 0) }
        var seen = Set<String>()
        while let (position, depth) = pending.popLast() {
            let node = index.node(at: position)
            guard seen.insert(node.id).inserted else { continue }
            if node.task != nil { continue }
            guard !filtering || visible.contains(node.id) else { continue }
            if !state.showHiddenFiles
                && (node.isHidden == true || (node.filePath != nil && node.title.hasPrefix(".")))
            {
                continue
            }
            result.append(.init(id: node.id, depth: depth))
            if state.isExpanded(node, rootID: rootID) {
                pending.append(
                    contentsOf: orderedChildren(node.id).reversed().lazy.map { ($0, depth + 1) })
            }
        }
        return result
    }
    public func draw(
        snapshot: WorkspaceSnapshot, state: CanvasState, width: Double, height: Double,
        frames: [String: Rect], index suppliedIndex: WorkspaceIndex? = nil,
        projection suppliedProjection: TreeProjection? = nil,
        scopedProjections: [String: TreeProjection] = [:]
    ) -> DisplayList {
        let index = suppliedIndex ?? WorkspaceIndex(snapshot)
        var projection = suppliedProjection
        var list = DisplayList(width: width, height: height)
        list.fill(Rect(0, 0, width, height), .background)
        if state.sidebar {
            let sidebar = sidebarRect(
                width: width, height: height, sidebarWidth: state.sidebarWidth,
                paneGap: state.paneGap, outerPadding: state.outerPadding,
                placement: state.sidebarPlacement)
            WorkspaceSurface.panel(
                sidebar, rounded: state.roundedPanes, glass: state.glass, into: &list)
            list.commands.append(
                .clipRounded(
                    sidebar,
                    WorkspaceSurface.radius(rounded: state.roundedPanes, glass: state.glass)))
            drawNavigation(state: state, in: sidebar, into: &list)
            list.commands.append(.unclip)
        }
        let registry = RendererRegistry(
            activityState: state.activityState, selectedChatPins: state.selectedChatPins)
        let workspace = workspaceRect(
            width: width, height: height, sidebar: state.sidebar, sidebarWidth: state.sidebarWidth,
            paneGap: state.paneGap, outerPadding: state.outerPadding,
            sidebarPlacement: state.sidebarPlacement)
        let paneFrames = frames.isEmpty ? state.paneFrames(in: workspace) : frames
        if state.panes.leaves.isEmpty {
            UIControls.emptyState(
                "Workspace is empty", detail: "Open the resource browser to choose a file or conversation.",
                icon: .workspace, in: workspace, actionTitle: "Browse resources",
                action: .browseResources, value: "", into: &list)
        }
        if !state.paneIsZoomed {
            for group in state.panes.groupFrames(in: workspace) {
                PaneGroupLayout(in: group.frame).draw(id: group.id, state: state, into: &list)
            }
        }
        for (position, pane) in state.panes.leaves.enumerated() {
            if state.paneIsZoomed, state.zoomedPaneID != pane.id { continue }
            guard let frame = paneFrames[pane.id] else { continue }
            let surface = WorkspaceStyle.surface(
                frame, gap: state.paneGap, workspace: workspace, edgeInsets: state.surfaceInsets)
            WorkspaceSurface.panel(
                surface, rounded: state.roundedPanes, glass: state.glass, into: &list)
            list.commands.append(
                .clipRounded(
                    surface,
                    WorkspaceSurface.radius(rounded: state.roundedPanes, glass: state.glass)))
            list.hits.append(
                HitRegion(
                    frame, .focusPane, pane.id,
                    accessibility: .init(label:
                        "Focus pane \(position+1)\(pane.id == state.activePane ? ", active":"")")))
            let markup = index.node(pane.resourceID)?.markupFormat
            let header = PaneHeaderLayout(
                surface: surface,
                accessoryWidth: PaneHeaderLayout.accessoryWidth(
                    for: pane, surfaceWidth: surface.width), showsPreview: markup != nil)
            let inlineTabs = pane.tabPlacement == .horizontal && !pane.tabs.isEmpty
            let title = Rect(
                header.title.x + 22, header.title.y, max(0, header.title.width - 22),
                header.title.height)
            list.commands.append(
                .centerText(
                    header.number, String(position + 1), 10,
                    pane.id == state.activePane ? .accent : .muted, true))
            if !inlineTabs { list.hits.append(HitRegion(header.dragTarget, .paneDrag, pane.id)) }
            list.hits.append(HitRegion(header.grip, .paneDrag, pane.id))
            list.commands.append(.icon(header.closeIcon, .close, .muted))
            list.hits.append(HitRegion(header.closeTarget, .closePane, pane.id))
            if let markup, let id = pane.resourceID, header.previewTarget.width > 0,
                state.tubeInspection?.paneID != pane.id, state.hexEditing[pane.id] == nil {
                markup.drawPreviewButton(in: header.previewTarget, owner: PaneControlTarget(pane.id, id),
                    rendered: state.editing[pane.id] == nil && markup.isRendered(in: pane.view), into: &list)
            }
            if header.accessoryTarget.width > 0 {
                list.commands.append(
                    .centerText(
                        header.accessoryTarget, pane.tabPlacement == .vertical ? "↕" : "↔", 12,
                        .muted, false))
                list.hits.append(
                    HitRegion(
                        header.accessoryTarget, .tabPlacement, pane.id,
                        accessibility: .init(label:
                            "Show tabs \(pane.tabPlacement == .vertical ? "horizontally":"vertically")")
                    ))
            }
            let tabLayout = PaneTabsLayout(
                pane: pane,
                content: WorkspaceStyle.content(
                    frame, gap: state.paneGap, workspace: workspace, edgeInsets: state.surfaceInsets
                ), scroll: state.tabScroll[pane.id], index: index)
            tabLayout.draw(
                pane: pane, index: index, selectionPosition: state.tabSelectionPositions[pane.id],
                hoveredID: state.hoveredTab?.paneID == pane.id ? state.hoveredTab?.itemID : nil,
                into: &list)
            if pane.content != .resource {
                let content = tabLayout.content
                if !inlineTabs {
                    list.text(
                        pane.activeTab?.title(in: index) ?? "View", title.x, title.y, title.width,
                        size: 12, ink: .muted)
                }
                if pane.content == .navigation {
                    drawNavigation(state: state, paneID: pane.id, in: content, into: &list)
                } else if pane.content == .tree {
                    if state.navigationMode(for: pane) == .tube {
                        TaskFlowLayout.draw(
                            snapshot: snapshot, index: index, state: state, in: content, into: &list
                        )
                    } else if state.navigationMode(for: pane) == .openViews {
                        OpenViewsLayout.draw(
                            state: state, index: index, paneID: pane.id, in: content,
                            scroll: state.navigatorScroll[pane.id] ?? 0, into: &list)
                    } else {
                        if projection == nil {
                            projection = self.projection(snapshot: snapshot, state: state, index: index)
                        }
                        drawTree(
                            snapshot: snapshot, index: index, projection: projection!, state: state,
                            paneID: pane.id, in: content, into: &list)
                    }
                } else {
                    drawInspector(
                        snapshot: snapshot, index: index, state: state, paneID: pane.id,
                        in: content, into: &list)
                }
                list.commands.append(.unclip)
                continue
            }
            if let inspection = state.tubeInspection, inspection.paneID == pane.id {
                let title: String
                if case .task = inspection.selection {
                    title = "Task details"
                } else {
                    title = "Agent activity"
                }
                if !inlineTabs {
                    list.text(
                        title, header.title.x + 22, header.title.y, max(0, header.title.width - 22),
                        size: 12)
                }
                let content = tabLayout.content
                AgentTubeInspector.draw(
                    inspection, graph: state.tubeGraphs[inspection.workspaceID] ?? AgentTubeGraph(),
                    snapshot: snapshot, index: index,
                    in: content, scroll: state.paneScroll[pane.id] ?? 0, into: &list)
                list.commands.append(.unclip)
                continue
            }
            let editingID = state.editing[pane.id]
            let node = index.node(editingID ?? state.hexEditing[pane.id] ?? pane.resourceID)
            if let node, !inlineTabs {
                let status =
                    node.execution?.isSession == true
                    ? (node.status == .running
                        ? (index.children(of: node.id).contains(where: { $0.status == .running })
                            ? " · Running" : " · Ready") : " · Ended") : ""
                list.text(
                    node.displayTitle + status + (editingID == nil ? "" : " · Editing"), title.x,
                    title.y, title.width, size: 12)
            }
            let content = tabLayout.content
            let inputHeight = state.inputHeights[pane.id] ?? 0
            if inputHeight > 0, state.glass {
                // A quiet reading layer keeps windows behind glass from
                // competing with the conversation and the native composer.
                var paper = Ink.raised
                paper.a = 0.88
                list.fill(content, paper)
            }
            let session = SessionLayout(content: content, inputHeight: inputHeight)
            let viewport = session.transcript
            if session.input.height > 0 {
                let divider = session.dividerHitRect
                list.commands.append(
                    .line(divider.x, session.input.y,
                        divider.x + divider.width, session.input.y, 1, .line))
            }
            if let node, editingID == nil {
                let firstDocument = list.textDocuments.count, firstControl = list.hits.count
                if let chrome = state.hexEditorChrome[pane.id],
                    state.hexEditing[pane.id] == node.id, let binary = state.binary[node.id]
                {
                    UIHexEditor.draw(
                        state.hexBytes[node.id] ?? binary.bytes, totalBytes: binary.totalBytes,
                        selection: state.hexSelections[node.id] ?? 0,
                        state: chrome, owner: PaneControlTarget(pane.id, node.id), in: viewport,
                        scroll: state.paneScroll[pane.id] ?? 0,
                        at: state.animationTime, reduceMotion: state.reduceMotion, into: &list)
                } else if let rootID = ResourceTreeScope.root(for: pane, index: index) {
                    let scoped = scopedProjections[rootID] ?? self.projection(
                        snapshot: snapshot, state: state, index: index, rootID: rootID)
                    drawTree(snapshot: snapshot, index: index, projection: scoped, state: state,
                        paneID: pane.id, in: viewport, rootID: rootID, into: &list)
                } else if let notebook = state.notebook(for: pane) {
                    notebook.draw(
                        snapshot: snapshot, in: viewport, scroll: state.paneScroll[pane.id] ?? 0,
                        playingAudioID: state.playingAudioID,
                        owner: PaneControlTarget(pane.id, node.id),
                        sessionKind: node.execution?.isSession == true ? .shell : .conversation,
                        focused: state.contentActionFocus
                            == PaneControlTarget(pane.id, node.id).encoded,
                        selectedPinID: state.selectedChatPins[pane.id],
                        lineNumbers: state.transcriptLineNumbers,
                        cursor: state.transcriptCursors[pane.id], pointer: state.transcriptPointer,
                        csvState: state, tabID: pane.activeTabID,
                        meetingPlayback: state.meetingPlayback[pane.id] ?? .init(),
                        meetingCapture: notebook.meetingSource?.id == state.meetingCapture?.id
                            ? state.meetingCapture?.display : nil, into: &list)
                } else if pane.view == .automatic, state.defersNotebookPreparation,
                    Notebook.supports(node, index: index)
                {
                    UIContentState.draw(
                        "Opening conversation…", detail: "", kind: .loading, in: viewport,
                        at: state.animationTime, reduceMotion: state.reduceMotion, into: &list)
                } else {
                    registry.draw(
                        node.withFullPreviewText(state.fullPreviewText[node.id]),
                        snapshot: snapshot, in: viewport,
                        scroll: state.paneScroll[pane.id] ?? 0, view: pane.view,
                        binary: state.binary[node.id],
                        bytes: state.hexEditing[pane.id] == node.id ? state.hexBytes[node.id] : nil,
                        selection: state.hexEditing[pane.id] == node.id
                            ? state.hexSelections[node.id] : nil,
                        binaryError: state.binaryFailures[node.id],
                        previewError: state.previewFailures[node.id],
                        previewLoading: state.previewLoading.contains(node.id),
                        owner: PaneControlTarget(pane.id, node.id).encoded,
                        preparedDocuments: state.preparedDocuments,
                        defersDocumentPreparation: state.defersDocumentPreparation,
                        at: state.animationTime, reduceMotion: state.reduceMotion,
                        lineNumbers: state.editorLineNumbers,
                        activeSourceLine: pane.activeTabID.flatMap { state.sourceLines[$0] },
                        sourceSyntax: state.previewSyntax[node.id],
                        contentFocused: state.contentActionFocus
                            == PaneControlTarget(pane.id, node.id).encoded,
                        horizontalScroll: pane.activeTabID.flatMap { state.csvHorizontalScroll[$0] } ?? 0,
                        csvSelection: pane.activeTabID.flatMap { state.csvSelections[$0] },
                        csvColumnWidths: pane.activeTabID.flatMap { state.csvColumnWidths[$0] } ?? [:],
                        csvResizeGuide: pane.activeTabID == state.csvResizeGuide?.tab ? state.csvResizeGuide?.x : nil,
                        csvOptions: pane.activeTabID.flatMap { state.csvOptions[$0] } ?? .init(),
                        csvSource: pane.activeTabID.map(state.csvSourceTabs.contains) == true,
                        into: &list)
                }
                for index in firstDocument..<list.textDocuments.count {
                    list.textDocuments[index].id = pane.id + ":" + list.textDocuments[index].id
                }
                for hit in list.hits.dropFirst(firstControl)
                where pane.id == state.activePane
                    && (hit.action == .responseCompose || UIDocumentControls.isNavigable(hit))
                    && (hit.keyboardID ?? hit.value) == state.contentActionFocus
                {
                    UIDocumentControls.focus(
                        hit, among: Array(list.hits.dropFirst(firstControl)), into: &list)
                }
            } else if node == nil, editingID == nil {
                UIControls.emptyState(
                    pane.resourceID == nil ? "Open a resource" : "Resource unavailable",
                    detail: pane.resourceID == nil
                        ? "Choose a resource from the workspace."
                        : "Choose another resource to continue.", icon: .workspace, in: viewport,
                    actionTitle: "Browse resources", action: .browseResources, value: pane.id,
                    focused: state.contentActionFocus == pane.id, into: &list)
            }
            list.commands.append(.unclip)

        }
        let footerY = height - WorkspaceStyle.footerHeight - state.outerPadding
        WorkspaceSurface.panel(
            Rect(
                state.outerPadding, footerY, max(0, width - 2 * state.outerPadding),
                WorkspaceStyle.footerHeight), rounded: state.roundedPanes, glass: state.glass,
            into: &list)
        let mode = state.normalMode ? (state.visualRows ? "VISUAL" : "NORMAL") : "INSERT"
        let activeResource = state.panes.leaves.first {
            $0.id == state.activePane && $0.content == .resource
        }?.resourceID
        let execution = ExecutionStatus.resolve(
            resourceID: state.executionResourceID ?? activeResource ?? state.selectedID,
            snapshot: snapshot, index: index)
        let keysWidth = state.pendingKeys.isEmpty ? 0.0 : 140.0
        let badgeWidth = min(
            260, UIBadge.width(execution.label, size: .small, dot: true),
            max(0, width - 2 * state.outerPadding - 112 - keysWidth))
        let footerInset = UISpacing.md.points
        let badgeGap = UISpacing.sm.points
        let modeX = state.outerPadding + footerInset
        let keysX = modeX + 70
        let pathX = keysX + keysWidth
        let footerRight = width - state.outerPadding - footerInset
        let usageAvailable = max(0, footerRight - pathX - badgeWidth - badgeGap - 20)
        let proposedUsageWidth =
            state.modelUsage.map {
                min(380, UIBadge.width($0.label, size: .small, dot: true), usageAvailable)
            } ?? 0
        let usageWidth = proposedUsageWidth >= 120 ? proposedUsageWidth : 0
        let badge = Rect(
            footerRight - usageWidth - (usageWidth > 0 ? badgeGap : 0) - badgeWidth, footerY + 5,
            badgeWidth, 22)
        if badgeWidth > 0 {
            let tone: UIBadgeTone
            switch execution {
            case .local: tone = .neutral
            case .ssh: tone = .accent
            case .multiple: tone = .warning
            case .unavailable: tone = .danger
            }
            drawFooterBadge(execution.label, in: badge, tone: tone, into: &list)
            list.hits.append(HitRegion(badge, .executionStatus, execution.label))
        }
        if let usage = state.modelUsage, usageWidth > 0 {
            let rect = Rect(footerRight - usageWidth, badge.y, usageWidth, badge.height)
            let tone: UIBadgeTone
            switch usage.status {
            case .unknown: tone = .neutral
            case .responding: tone = .accent
            case .replied: tone = .success
            case .limitReported: tone = .warning
            case .failed: tone = .danger
            }
            drawFooterBadge(
                footerUsageLabel(usage, width: rect.width), in: rect, tone: tone, into: &list)
            list.hits.append(
                HitRegion(
                    rect, usage.usesChatGPTPlan ? .chatGPTUsage : .connections,
                    accessibility: .init(label: usage.accessibilityLabel)))
        }
        list.text(
            mode, modeX, footerY + 10, max(0, min(65, badge.x - modeX - 8)), size: 9, ink: .muted,
            mono: true)
        let breadcrumbs = WorkspaceBreadcrumbs.items(
            selectedID: activeResource ?? state.selectedID ?? snapshot.primaryWorkspace?.id,
            index: index)
        // The engraving gets a natural-width slot; it never stretches to fit a narrow sidebar.
        let engravingWidth = breadcrumbs.count > 1 ? 0 : min(
            430, max(0, width - 350), max(0, 2 * (badge.x - 12 - width / 2)),
            max(0, 2 * (width / 2 - pathX - 80)))
        let engravingX = (width - engravingWidth) / 2
        let pathEnd =
            state.inscriptionPath != nil && engravingWidth >= 240 ? engravingX - 15 : badge.x - 12
        if state.selectedIDs.count > 1 {
            list.text("\(state.selectedIDs.count) selected", pathX, footerY + 9,
                max(0, pathEnd - pathX), size: 10, ink: .muted)
        } else {
            WorkspaceBreadcrumbs.draw(breadcrumbs,
                in: Rect(pathX, footerY + 4, max(0, pathEnd - pathX), 24), into: &list)
        }
        if let inscription = state.inscriptionPath, engravingWidth >= 240 {
            let engraving = Rect(engravingX, footerY + 4, engravingWidth, 24)
            if state.inscriptionHovered {
                var glow = state.attentionInk
                glow.a = 0.55
                list.commands.append(.imageGlow(engraving, inscription, 4, glow))
            }
            list.commands.append(
                .tintedImage(
                    engraving, inscription, state.inscriptionHovered ? state.attentionInk : .muted))
            list.hits.append(HitRegion(engraving, .inscription))
        }
        if !state.pendingKeys.isEmpty {
            list.text(
                state.pendingKeys, keysX, footerY + 9, max(0, min(130, badge.x - keysX - 8)),
                size: 10, ink: .accent)
        }
        WorkspaceChrome.draw(width: width, state: state, into: &list)
        if let target = state.messageRunTarget, let owner = PaneControlTarget.decode(target),
            let node = index.node(owner.itemID), MessageRunSummary.supports(node),
            let viewport = list.messageContextRegions?.first(where: { $0.target == target })?.viewport,
            let anchor = state.messageRunAnchor
        {
            MessageRunDetails.draw(node, target: target, anchor: anchor,
                viewport: viewport, scroll: state.messageRunScroll, into: &list)
        }
        return list
    }
    private func footerUsageLabel(_ usage: ModelUsageSummary, width: Double) -> String {
        usage.footerLabel(width: width)
    }
    private func drawFooterBadge(
        _ label: String, in rect: Rect, tone: UIBadgeTone, into list: inout DisplayList
    ) {
        var badge = DrawingList<HitAction>(width: list.width, height: list.height)
        UIBadge.draw(
            label, tone: tone, size: .small, dot: true, id: "footer.status",
            in: Rect(rect.x, rect.y + (rect.height - 18) / 2, rect.width, 18), into: &badge)
        // The owning footer action already supplies its full accessible label and hit target.
        list.commands += badge.commands
    }
    private func drawTree(
        snapshot: WorkspaceSnapshot, index: WorkspaceIndex, projection: TreeProjection,
        state: CanvasState, paneID: String, in content: Rect, rootID: String? = nil,
        into list: inout DisplayList
    ) {
        let geometry = ResourceListLayout(in: content)
        let numberWidth = state.workspaceLineNumbers == .off ? 0 : TreeRowsLayout.numberGutter
        let tree = geometry.body
        let metricsWidth = TreeRowsLayout.metricsWidth(in: tree)
        let metricsStart = TreeRowsLayout.metricsStart(in: tree)
        let metricGap = TreeRowsLayout.metricGap
        let leading = TreeRowsLayout.rowLeading(in: tree, numberWidth: numberWidth)
        let baseHeight = WorkspaceStyle.rowHeight
        let metricCapacity =
            metricsWidth > 0 ? WorkspaceStyle.metricCapacity(width: metricsWidth) : 0
        let columnWidth = metricCapacity > 0 ? metricsWidth / Double(metricCapacity) : 0
        let visibleRows = projection.rows, guideEnds = projection.subtreeEnds
        let selectedPath = Set(
            (state.selectedID.map { index.ancestors(of: $0).map(\.id) + [$0] }) ?? [])
        list.commands.append(.clip(tree))
        if visibleRows.isEmpty {
            let filtered = state.quickView != .all || !SearchQuery(state.query).isEmpty
            UIControls.emptyState(
                filtered ? "No matching resources" : "No resources yet",
                detail: filtered ? "Try another search or view." : "Open a folder to get started.",
                icon: .workspace, in: tree,
                actionTitle: state.query.isEmpty ? nil : "Clear search",
                action: .clearResourceSearch, into: &list)
        }
        let layout = TreeRowsLayout(
            projection: projection, index: index, selectedID: state.selectedID, in: tree,
            scroll: rootID == nil ? state.treeScroll : (state.paneScroll[paneID] ?? 0),
            numbered: state.workspaceLineNumbers != .off)
        let positions = layout.extraHeight > 0 || rootID != nil ? [:] : state.treeRowPositions
        var candidates = Set(layout.visibleRange)
        for id in positions.keys { if let i = projection.rowIndices[id] { candidates.insert(i) } }
        let ordered = candidates.sorted()
        // Reveal children only in the space opened by the following rows.
        // Clip their content and hit targets together, preserving the pane's material.
        var clippedRows: [Int: Rect] = [:]
        if !positions.isEmpty {
            var bottom = tree.y + tree.height
            for i in ordered.reversed() {
                let frame = layout.row(i, position: positions[visibleRows[i].id])
                if frame.y + frame.height > bottom {
                    clippedRows[i] = Rect(frame.x, frame.y, frame.width, max(0, bottom - frame.y))
                }
                bottom = min(bottom, frame.y)
            }
        }
        for i in ordered {
            let entry = visibleRows[i]
            guard let node = index.node(entry.id) else { continue }
            let depth = entry.depth
            let frame = layout.row(i, position: positions[node.id])
            let y = frame.y, rowHeight = frame.height
            guard y + rowHeight > tree.y && y < tree.y + tree.height else { continue }
            let visible = (clippedRows[i] ?? frame).clipped(to: tree)
            guard visible.height > 0 else { continue }
            if clippedRows[i] != nil { list.commands.append(.clip(visible)) }
            let rowInset = UISpacing.xs.points
            let row = Rect(tree.x + rowInset, y + 1, max(0, tree.width - 2 * rowInset), rowHeight - 2)
            let selected = node.id == state.selectedID || state.selectedIDs.contains(node.id)
            UIControls.listRow(
                in: row, selected: selected, hovered: node.id == state.highlightedID, into: &list)
            let visibleDepth = TreeRowsLayout.visibleDepth(depth, in: tree, numberWidth: numberWidth)
            let x = leading + Double(visibleDepth) * TreeRowsLayout.indentStep
            if numberWidth > 0 {
                list.commands.append(.rightText(
                    Rect(tree.x + 2, y + baseHeight / 2 - 8, numberWidth - 6, 18),
                    state.workspaceLineNumbers.label(row: i,
                        active: state.selectedID.flatMap { projection.rowIndices[$0] } ?? 0),
                    11, node.id == state.selectedID ? .accent : .muted, true))
            }
            if state.treeGuides {
                let ancestry = index.ancestors(of: node.id).suffix(depth)
                for (level, ancestor) in ancestry.enumerated() where level < visibleDepth {
                    let gx = leading + 7 + Double(level) * TreeRowsLayout.indentStep
                    var ink: Ink = selectedPath.contains(ancestor.id) ? .accent : .line
                    ink.a = selectedPath.contains(ancestor.id) ? 0.35 : 0.45
                    let bottom =
                        (guideEnds[ancestor.id] ?? i) > i ? y + rowHeight : y + baseHeight / 2
                    list.commands.append(.line(gx, y, gx, bottom, 1, ink))
                    if level == visibleDepth - 1 {
                        list.commands.append(
                            .line(gx, y + baseHeight / 2, x - 3, y + baseHeight / 2, 1, ink))
                    }
                }
                if (guideEnds[node.id] ?? i) > i {
                    var ink: Ink = selectedPath.contains(node.id) ? .accent : .line
                    ink.a = 0.45
                    list.commands.append(
                        .line(x + 7, y + baseHeight / 2 + 8, x + 7, y + rowHeight, 1, ink))
                }
            }
            let expandable = index.childCount(node.id) > 0 || node.content.canDiscoverChildren
            let expanded = state.isExpanded(node, rootID: rootID)
            if expandable {
                list.commands.append(
                    .icon(
                        Rect(x + 2, y + baseHeight / 2 - 5, 10, 10),
                        expanded ? .chevronDown : .chevronRight, .muted))
            }
            list.commands.append(
                .icon(
                    Rect(x + UISpacing.md.points, y + baseHeight / 2 - 8, 16, 16), IconName(kind: node.content.kind),
                    .accent))
            let labelX = x + TreeRowsLayout.labelOffset
            let nameWidth = TreeRowsLayout.textWidth(x: labelX, in: tree)
            let textLines = layout.expandedIndex == i ? layout.lines : [node.displayTitle]
            for (line, text) in textLines.enumerated() {
                list.text(
                    text, labelX, y + baseHeight / 2 - 8 + Double(line) * TreeRowsLayout.lineHeight,
                    nameWidth, size: 13)
            }
            let metrics = index.aggregate(node.id)
            let configured = Array((node.computedColumns ?? []).prefix(metricCapacity))
            let columns = state.slots.resolve(node, metrics: metrics).prefix(
                max(0, metricCapacity - configured.count))
            for (j, column) in configured.enumerated() {
                ComputedColumnRenderer().draw(
                    column, node: node, index: index,
                    in: Rect(
                        metricsStart + Double(j) * columnWidth, y + 3, max(0, columnWidth - metricGap),
                        baseHeight - 6), into: &list)
            }
            let values = columns.map { Self.value($0, node: node, metrics: metrics) }
            for (j, value) in values.enumerated() {
                list.commands.append(
                    .rightText(
                        Rect(
                            metricsStart + Double(j + configured.count) * columnWidth,
                            y + baseHeight / 2 - 7, max(0, columnWidth - metricGap), 16), value, 10,
                        node.status == .running && j == 0 ? .accent : .muted, true))
            }
            let label =
                node.displayTitle + ", " + node.content.kind.rawValue + ", " + node.status.rawValue
                + ", level \(depth+1)" + (selected ? ", selected" : "")
                + (expandable ? (expanded ? ", expanded" : ", collapsed") : "")
            // Inset the highlight, but keep the entire visible row interactive.
            if visible.width > 0 {
                list.hits.append(HitRegion(visible, .select, node.id, accessibility: .init(label: label)))
            }
            let disclosure = Rect(x - 3, y, 19, rowHeight).clipped(to: visible)
            if expandable, disclosure.width > 0, disclosure.height > 0 {
                list.hits.append(
                    HitRegion(
                        disclosure, .expand, node.id,
                        accessibility: .init(label: (expanded ? "Collapse " : "Expand ") + node.displayTitle)
                    ))
            }
            if clippedRows[i] != nil { list.commands.append(.unclip) }
        }
        if state.treeColumnDividers, metricsWidth > 0, tree.height > 8, !visibleRows.isEmpty {
            // Slot boundaries are shared by automatic metrics and custom columns.
            // Keep each line in the gap between neighboring text rectangles.
            var ink = Ink.line
            ink.a = 0.65
            for column in 0..<metricCapacity {
                let x = metricsStart + Double(column) * columnWidth - metricGap / 2
                list.commands.append(.line(x, tree.y + 4, x, tree.y + tree.height - 4, 1, ink))
            }
        }
        list.commands.append(.unclip)
    }
    private func drawInspector(
        snapshot: WorkspaceSnapshot, index: WorkspaceIndex, state: CanvasState, paneID: String,
        in tree: Rect, into list: inout DisplayList
    ) {
        list.commands.append(.clip(tree))
        defer { list.commands.append(.unclip) }
        guard let node = index.node(state.selectedID) else {
            UIControls.emptyState(
                "Select a resource", detail: "Its details will appear here.", icon: .information,
                in: tree, into: &list)
            return
        }
        let x = tree.x + 16, width = max(0, tree.width - 32)
        list.text(node.displayTitle, x, tree.y + 12, width, size: 14)
        list.text(
            node.task == nil ? node.content.kind.rawValue.capitalized : "Task", x, tree.y + 37,
            width, size: 10, ink: .muted)
        let key = ResourceInspectorContent.Key(node: node, index: index, width: tree.width)
        let cached = state.inspectorContents[paneID]
        let content =
            cached.flatMap { $0.key == key ? $0 : nil } ?? ResourceInspectorContent(key: key)
        let geometry = ResourceInspectorLayout(in: tree, contentHeight: content.height)
        let scroll = geometry.clampedScroll(state.paneScroll[paneID] ?? 0)
        list.hits.append(
            HitRegion(
                geometry.heading, .feedbackStatus,
                node.displayTitle + ", " + node.content.kind.rawValue,
                accessibility: .init(label: node.displayTitle)))
        content.draw(in: geometry.body, scroll: scroll, paneID: paneID, into: &list)
        geometry.drawScrollControls(scroll: scroll, paneID: paneID, into: &list)
    }
    private static func tokens(_ n: Int?) -> String { n.map(MetricFormatting.count) ?? "—" }
    private static func bytes(_ n: Int64?) -> String {
        n.map { MetricFormatting.bytes(Double($0)) } ?? "—"
    }
    private static func value(_ column: MetricColumn, node: ResourceNode, metrics: Metrics)
        -> String
    {
        switch column {
        case .status: return node.isDemo ? "Example" : node.status.rawValue
        case .tokens: return metrics.tokens.map { tokens($0) + " tokens" } ?? "—"
        case .tps:
            return metrics.tokensPerSecond.map { MetricFormatting.decimal($0) + " tok/s" } ?? "—"
        case .ram: return metrics.memoryBytes.map { bytes($0) + " RAM" } ?? "—"
        case .cpu: return metrics.cpuPercent.map { MetricFormatting.decimal($0) + "% cpu" } ?? "—"
        case .bandwidth:
            return metrics.networkBytesPerSecond.map { MetricFormatting.rate($0) } ?? "—"
        case .processes:
            return metrics.processCount.map { MetricFormatting.count($0) + " procs" } ?? "—"
        case .ports: return metrics.portCount.map { MetricFormatting.count($0) + " ports" } ?? "—"
        case .download:
            return metrics.receiveBytesPerSecond.map { "↓ " + MetricFormatting.rate($0) } ?? "—"
        case .upload:
            return metrics.sendBytesPerSecond.map { "↑ " + MetricFormatting.rate($0) } ?? "—"
        case .cpuUser:
            return metrics.cpuUserPercent.map { MetricFormatting.decimal($0) + "% user" } ?? "—"
        case .cpuSystem:
            return metrics.cpuSystemPercent.map { MetricFormatting.decimal($0) + "% system" } ?? "—"
        case .frequency:
            return metrics.cpuFrequencyHz.map { String(format: "%.2f GHz", $0 / 1_000_000_000) }
                ?? "—"
        }
    }
}
