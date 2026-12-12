import OneShotUI
import Foundation
import CoreText
import StingProtocol

/// Touch presentation only. Resource ownership and execution remain with the workspace host.
public enum MobileSection: String, CaseIterable, Sendable {
    case workspace, conversations, activity
    public var title: String {
        switch self {
        case .workspace: "Workspace"
        case .conversations: "Chats"
        case .activity: "Activity"
        }
    }
    public var icon: IconName {
        switch self {
        case .workspace: .workspace
        case .conversations: .conversation
        case .activity: .bell
        }
    }
}

public typealias MobileTrayDetent = OneShotUI.UIFloatingSheetDetent

public struct MobileWorkspaceState: Sendable {
    public var section: MobileSection = .workspace
    public var overviewList = false
    public var theme: ColorTheme = .sting
    public var isDictating = false
    public var trayDetent: MobileTrayDetent = .compact
    public var trayExpanded: Bool {
        get { trayDetent == .expanded }
        set { trayDetent = newValue ? .expanded : .compact }
    }
    public mutating func moveTray(up: Bool) {
        trayDetent =
            MobileTrayDetent(rawValue: min(2, max(0, trayDetent.rawValue + (up ? 1 : -1))))
            ?? .compact
    }
    public var selectedID: String?
    public var expanded: Set<String> = ["studio", "mac", "sting"]
    public var scrollOffset = 0.0
    public var detailScrollOffset = 0.0
    public var connectionLabel = "NOT CONNECTED"
    public var connectionDetail = "Pair with Sting on your Mac"
    public var isConnected = false
    public var requiresLocalNetworkAccess = false
    public init() {}
    public mutating func activate(_ hit: HitRegion) {
        switch hit.action {
        case .nav:
            if hit.value == "overview-list" {
                overviewList.toggle()
                selectedID = nil
                section = .workspace
                scrollOffset = 0
                return
            }
            if hit.value == "home" {
                selectedID = nil
                overviewList = false
                section = .workspace
                scrollOffset = 0
                return
            }
            if hit.value == "overview-tray" {
                trayDetent = trayDetent == .expanded ? .compact : .expanded
                return
            }
            if hit.value == "overview-minimize" {
                trayDetent = trayDetent == .minimized ? .compact : .minimized
                return
            }
            guard let next = MobileSection(rawValue: hit.value) else { return }
            section = next
            selectedID = nil
            scrollOffset = 0
            detailScrollOffset = 0
        case .select:
            selectedID = hit.value
            detailScrollOffset = 0
        case .expand:
            if !expanded.insert(hit.value).inserted { expanded.remove(hit.value) }
            scrollOffset = 0
        case .close:
            selectedID = nil
            detailScrollOffset = 0
        default: break
        }
    }
}

public struct MobileInsets: Sendable {
    public var top, left, bottom, right: Double
    public init(top: Double = 0, left: Double = 0, bottom: Double = 0, right: Double = 0) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }
}

/// Bounds come from the host, not a model-name table. An occluded display should
/// supply a single usable region; no content is intentionally placed across a hinge.
public struct MobileGeometry: Sendable {
    public let safe, header, content, master, detail, composer, tabs: Rect
    public let isWide: Bool
    public init(
        width: Double, height: Double, insets: MobileInsets = MobileInsets(), keyboard: Double = 0
    ) {
        let w = max(0, width - insets.left - insets.right)
        let bottom = max(insets.bottom, keyboard)
        safe = Rect(insets.left, insets.top, w, max(0, height - insets.top - bottom))
        isWide = w >= 700
        let headerHeight = min(66, safe.height)
        let tabsHeight = min(62, max(0, safe.height - headerHeight))
        let composerHeight = min(82, max(0, safe.height - headerHeight - tabsHeight))
        header = Rect(safe.x, safe.y, w, headerHeight)
        tabs = Rect(safe.x, safe.y + safe.height - tabsHeight, w, tabsHeight)
        composer = Rect(safe.x, tabs.y - composerHeight, w, composerHeight)
        content = Rect(
            safe.x, header.y + headerHeight, w, max(0, composer.y - header.y - headerHeight))
        let masterWidth = isWide ? min(370, w * 0.42) : w
        master = Rect(content.x, content.y, masterWidth, content.height)
        detail =
            isWide
            ? Rect(
                content.x + masterWidth + 1, content.y, max(0, w - masterWidth - 1), content.height)
            : content
    }
}

public struct MobileWorkspaceFrame: Sendable {
    public var displayList: DisplayList
    public var geometry: MobileGeometry
    public var input: Rect
    public var masterScrollLimit: Double
    public var detailScrollLimit: Double
    public var tray: Rect? = nil
    // Native hosts can composite the tray independently; previews use displayList.
    public var backgroundDisplayList: DisplayList? = nil
    public var chromeDisplayList: DisplayList? = nil
    public var stickyDisplayList: DisplayList? = nil
    public var trayDisplayList: DisplayList? = nil
    public var trayInput: Rect? = nil
    public var trayGeometry: MobileTrayGeometry? = nil
}

public struct MobileWorkspaceLayout {
    public static let composerPlaceholder = "Ask about your workspace…"
    public init() {}
    public func draw(
        snapshot: WorkspaceSnapshot, state: MobileWorkspaceState, width: Double, height: Double,
        insets: MobileInsets = MobileInsets(), keyboard: Double = 0,
        textScale: Double = 1, markPath: String? = nil,
        nativeEditor: Bool = false
    ) -> MobileWorkspaceFrame {
        let g = MobileGeometry(width: width, height: height, insets: insets, keyboard: keyboard)
        var frame = drawOverview(
            snapshot: snapshot, state: state, geometry: g, width: width, height: height,
            textScale: textScale, nativeEditor: nativeEditor,
            bottomSafeArea: keyboard > insets.bottom ? 0 : insets.bottom)
        func resolved(_ source: DisplayList?) -> DisplayList? {
            guard var list = source else { return nil }
            list.commands = list.commands.map { $0.resolvingColors(with: state.theme) }
            return list
        }
        frame.displayList = resolved(frame.displayList)!
        frame.backgroundDisplayList = resolved(frame.backgroundDisplayList)
        frame.chromeDisplayList = resolved(frame.chromeDisplayList)
        frame.stickyDisplayList = resolved(frame.stickyDisplayList)
        frame.trayDisplayList = resolved(frame.trayDisplayList)
        return frame
    }

    func drawMaster(
        _ snapshot: WorkspaceSnapshot, _ state: MobileWorkspaceState, _ rect: Rect, _ scale: Double,
        _ list: inout DisplayList
    ) -> Double {
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        if snapshot.nodes.isEmpty {
            list.text("Connect your Mac", rect.x + 20, rect.y + 18, rect.width - 40, size: 25)
            paragraph(
                state.connectionDetail, x: rect.x + 20, y: rect.y + 70, width: rect.width - 40,
                size: 16, list: &list)
            let connect = Rect(rect.x + 20, rect.y + 150, rect.width - 40, 54)
            list.commands.append(.rounded(connect, 17, .selected))
            list.commands.append(
                .centerText(
                    connect, state.requiresLocalNetworkAccess ? "Open Settings" : "Pair with Mac",
                    16, .accent, false))
            list.hits.append(
                HitRegion(
                    connect, .connections,
                    accessibility: .init(label: state.requiresLocalNetworkAccess
                        ? "Open Settings to allow Local Network" : "Pair with Mac")))
            return 0
        }
        let title =
            state.section == .workspace
            ? "My workspace" : state.section == .conversations ? "Conversations" : "Activity"
        list.text(title, rect.x + 20, rect.y + 10, rect.width - 40, size: 25)
        list.text(
            state.section == .workspace
                ? "Machines, agents, and everything you make."
                : state.section == .conversations
                    ? "Continue where you left off."
                    : "A little less checking. A little more doing.", rect.x + 20, rect.y + 51,
            rect.width - 40, size: 12, ink: .muted)
        let viewport = Rect(rect.x, rect.y + 84, rect.width, max(0, rect.height - 84))
        list.commands.append(.clip(viewport))
        defer { list.commands.append(.unclip) }
        var rows: [(ResourceNode, Int)] = []
        if state.section == .workspace {
            func visit(_ parent: String?, depth: Int) {
                for node in snapshot.children(of: parent) where node.content.kind != .message {
                    rows.append((node, depth))
                    if state.expanded.contains(node.id) { visit(node.id, depth: depth + 1) }
                }
            }
            visit(snapshot.primaryWorkspace?.id, depth: 0)
        } else {
            rows =
                (state.section == .conversations
                ? ConversationDocument.roots(in: snapshot)
                : snapshot.nodes.filter { $0.status == .running || $0.status == .failed }).map {
                    ($0, 0)
                }
        }
        let rowHeight = 72.0 * scale,
            limit = max(0, Double(rows.count) * rowHeight + 16 - viewport.height)
        let offset = min(limit, max(0, state.scrollOffset))
        for (index, entry) in rows.enumerated() {
            let (node, depth) = entry
            let row = Rect(
                rect.x + 12, viewport.y + Double(index) * rowHeight - offset, rect.width - 24,
                rowHeight - 6)
            guard row.y + row.height > viewport.y, row.y < viewport.y + viewport.height else {
                continue
            }
            let active = state.selectedID == node.id
            list.commands.append(.rounded(row, 17, active ? .selected : .panel))
            let indent = Double(min(depth, 2)) * 14
            let iconX = row.x + 14 + indent
            list.commands.append(
                .icon(
                    Rect(iconX, row.y + 16, 20, 20), IconName(kind: node.content.kind),
                    active ? .accent : .muted))
            let hasChildren = snapshot.children(of: node.id).contains {
                $0.content.kind != .message
            }
            let trailing = hasChildren ? 52.0 : 20.0
            list.text(
                node.title, iconX + 32, row.y + 9, row.width - indent - 46 - trailing,
                size: 15 * scale)
            list.text(
                subtitle(node), iconX + 32, row.y + 13 + 25 * scale,
                row.width - indent - 48 - trailing, size: 11 * scale,
                ink: node.status == .running ? .accent : .muted, mono: false)
            let select = Rect(row.x, row.y, row.width - (hasChildren ? 48 : 0), row.height).clipped(
                to: viewport)
            list.hits.append(
                HitRegion(
                    select, .select, node.id, accessibility: .init(label: node.title + ", " + subtitle(node))
                ))
            if hasChildren {
                let expand = Rect(row.x + row.width - 48, row.y + (row.height - 44) / 2, 44, 44)
                    .clipped(to: viewport)
                list.commands.append(
                    .icon(
                        Rect(expand.x + 15, expand.y + 15, 14, 14),
                        state.expanded.contains(node.id) ? .chevronDown : .chevronRight, .muted))
                list.hits.append(
                    HitRegion(
                        expand, .expand, node.id,
                        accessibility: .init(label: (state.expanded.contains(node.id)
                            ? "Collapse " : "Expand ") + node.title)))
            }
        }
        if rows.isEmpty {
            list.text(
                "No items to show.", rect.x + 20, viewport.y + 30, rect.width - 40,
                size: 15, ink: .muted)
        }
        return limit
    }

    func drawDetail(
        _ snapshot: WorkspaceSnapshot, _ state: MobileWorkspaceState, _ rect: Rect, _ scale: Double,
        _ list: inout DisplayList
    ) -> Double {
        list.commands.append(.clip(rect))
        defer { list.commands.append(.unclip) }
        guard let node = snapshot.node(state.selectedID) else {
            list.commands.append(.icon(Rect(rect.x + 32, rect.y + 70, 34, 34), .workspace, .accent))
            list.text(
                "A place for your whole workspace.", rect.x + 32, rect.y + 130, rect.width - 64,
                size: 23)
            list.text(
                "Choose a machine, conversation, or artifact.", rect.x + 32, rect.y + 175,
                rect.width - 64, size: 14, ink: .muted)
            return 0
        }
        let back = Rect(rect.x + 8, rect.y + 4, 44, 44)
        button(back, icon: .close, action: .close, label: "Back to resources", list: &list)
        list.text(
            node.content.kind.rawValue.uppercased(), rect.x + 60, rect.y + 15, rect.width - 80,
            size: 10, ink: .accent, mono: true)
        list.text(node.title, rect.x + 20, rect.y + 59, rect.width - 40, size: 24)
        list.text(subtitle(node), rect.x + 20, rect.y + 99, rect.width - 40, size: 12, ink: .muted)
        let viewport = Rect(rect.x, rect.y + 136, rect.width, max(0, rect.height - 136))
        list.commands.append(.clip(viewport))
        defer { list.commands.append(.unclip) }
        let top = viewport.y, x = rect.x + 20, w = rect.width - 40
        var y = top
        if [.conversation, .agent, .message].contains(node.content.kind) {
            let root =
                node.content.kind == .message
                ? (snapshot.ancestors(of: node.id).last(where: {
                    [.conversation, .agent].contains($0.content.kind)
                }) ?? node) : node
            let document = ConversationDocument.make(root: root, snapshot: snapshot)
            let leaf = ConversationContinuation.parent(for: node.id, snapshot: snapshot)
            let messages = document.branch(endingAt: leaf).map { message in
                ResourceNode(
                    id: message.id, title: message.role.rawValue,
                    content: .message(
                        role: message.role, body: message.text.isEmpty ? "Thinking…" : message.text)
                )
            }
            if let running = snapshot.nodes.first(where: {
                $0.status == .running
                    && ($0.id == node.id
                        || snapshot.ancestors(of: $0.id).contains(where: { $0.id == node.id }))
            }) {
                list.commands.append(
                    .icon(Rect(rect.x + rect.width - 44, rect.y + 16, 20, 20), .stop, .accent))
                list.hits.append(
                    HitRegion(
                        Rect(rect.x + rect.width - 56, rect.y + 4, 44, 44), .cancel, running.id,
                        accessibility: .init(label: "Stop current response")))
            }
            // Premeasure so offset is clamped after rotation and Dynamic Type changes.
            let height = messages.reduce(0.0) {
                $0 + messageHeight($1, width: w, scale: scale) + 18
            }
            let limit = max(0, height - viewport.height + 16)
            y -= min(limit, max(0, state.detailScrollOffset))
            for message in messages {
                guard case .message(let role, let body) = message.content else { continue }
                let h = messageHeight(message, width: w, scale: scale)
                let bubble = Rect(x, y, w, h)
                list.commands.append(.rounded(bubble, 18, role == .user ? .selected : .panel))
                list.text(
                    role == .user ? "YOU" : "STING", x + 16, y + 14, w - 32, size: 10, ink: .accent,
                    mono: true)
                drawMessage(
                    body, id: message.id, in: Rect(x, y + 38, w, max(0, h - 44)),
                    viewport: viewport, scale: scale, into: &list)
                y += h + 18
            }
            return limit
        }
        let children = snapshot.children(of: node.id).filter { $0.content.kind != .message }
        var metrics: [(String, String)] = [("STATUS", node.status.rawValue.capitalized)]
        if let cpu = node.metrics.cpuPercent {
            metrics.append(("CPU", String(format: "%.1f%%", cpu)))
        }
        if let ram = node.metrics.memoryBytes {
            metrics.append(("MEMORY", String(format: "%.1f GB", Double(ram) / 1_000_000_000)))
        }
        if let tokens = node.metrics.tokens { metrics.append(("TOKENS", tokens.formatted())) }
        let cellHeight = 88.0 * scale, columns = w >= 280 ? 2 : 1
        let metricsHeight = Double((metrics.count + columns - 1) / columns) * (cellHeight + 10)
        let body = node.output.isEmpty ? node.content.text : node.output
        let bodyHeight =
            body.isEmpty
            ? 0 : Double(wrap(body, width: w - 32, size: 14 * scale).count) * 23 * scale + 50
        let height = metricsHeight + 36 + Double(children.count) * 62 + bodyHeight
        let limit = max(0, height - viewport.height + 12)
        y -= min(limit, max(0, state.detailScrollOffset))
        for (index, metric) in metrics.enumerated() {
            let cw = (w - Double(columns - 1) * 10) / Double(columns)
            let cell = Rect(
                x + Double(index % columns) * (cw + 10),
                y + Double(index / columns) * (cellHeight + 10), cw, cellHeight)
            list.commands.append(.rounded(cell, 17, .panel))
            list.text(
                metric.0, cell.x + 16, cell.y + 13, cw - 32, size: 10, ink: .muted, mono: true)
            list.text(metric.1, cell.x + 16, cell.y + 37, cw - 32, size: 22 * scale, ink: .accent)
        }
        y += metricsHeight + 20
        for child in children {
            let row = Rect(x, y, w, 54)
            list.commands.append(.rounded(row, 14, .panel))
            list.commands.append(
                .icon(Rect(x + 13, y + 17, 20, 20), IconName(kind: child.content.kind), .accent))
            list.text(child.title, x + 45, y + 15, w - 60, size: 15 * scale)
            let hit = row.clipped(to: viewport)
            if hit.height > 0 {
                list.hits.append(
                    HitRegion(hit, .select, child.id, accessibility: .init(label: "Open " + child.title)))
            }
            y += 62
        }
        if !body.isEmpty {
            list.commands.append(.rounded(Rect(x, y, w, bodyHeight), 17, .panel))
            paragraph(body, x: x + 16, y: y + 16, width: w - 32, size: 14 * scale, list: &list)
        }
        return limit
    }

    private func subtitle(_ node: ResourceNode) -> String {
        if node.status == .running { return node.isDemo ? "Running · preview data" : "Running" }
        if let tokens = node.metrics.tokens {
            return tokens.formatted() + (node.isDemo ? " tokens · preview data" : " tokens")
        }
        switch node.content.kind {
        case .machine: return node.isDemo ? "Sample host · not connected" : node.content.text
        case .project: return "Project"
        case .conversation: return node.isDemo ? "Conversation · preview data" : "Conversation"
        case .artifact, .note: return "Artifact"
        default: return node.status.rawValue.capitalized
        }
    }
    private func button(
        _ rect: Rect, icon: IconName, action: HitAction, label: String, list: inout DisplayList
    ) {
        list.commands.append(.icon(Rect(rect.x + 12, rect.y + 12, 20, 20), icon, .accent))
        list.hits.append(HitRegion(rect, action, accessibility: .init(label: label)))
    }
    private func wrap(_ text: String, width: Double, size: Double) -> [String] {
        var result: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            guard !paragraph.isEmpty else {
                result.append("")
                continue
            }
            let source = paragraph as NSString
            let attributed = TextTypography.attributed(
                [StyledTextRun(paragraph, .text)], size: size)
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            var offset = 0
            while offset < source.length {
                let count = max(1, CTTypesetterSuggestLineBreak(typesetter, offset, max(1, width)))
                result.append(
                    source.substring(with: NSRange(location: offset, length: count))
                        .trimmingCharacters(in: .whitespaces))
                offset += count
            }
        }
        return result
    }
    private func paragraph(
        _ text: String, x: Double, y: Double, width: Double, size: Double, list: inout DisplayList
    ) {
        for (i, line) in wrap(text, width: width, size: size).enumerated() {
            list.text(line, x, y + Double(i) * size * 1.55, width, size: size)
        }
    }
    private func messageHeight(_ node: ResourceNode, width: Double, scale: Double) -> Double {
        44 + MarkdownRenderer.height(markdown: node.content.text, width: width / scale) * scale
    }

    /// Layout in logical points, then scale paint and interaction geometry together.
    /// Only the visible slice is rasterized, so long replies do not create oversized layers.
    private func drawMessage(
        _ markdown: String, id: String, in rect: Rect, viewport: Rect, scale: Double,
        into list: inout DisplayList
    ) {
        guard scale != 1 else {
            MarkdownRenderer().draw(markdown: markdown, in: rect, namespace: id, into: &list)
            return
        }
        let visible = rect.clipped(to: viewport)
        guard visible.width > 0, visible.height > 0 else { return }
        let logical = Rect(0, 0, rect.width / scale, visible.height / scale)
        let scroll = max(0, visible.y - rect.y) / scale
        var source = DisplayList(width: logical.width, height: logical.height)
        MarkdownRenderer().draw(
            markdown: markdown, in: logical, scroll: scroll, namespace: id, into: &source)
        list.commands.append(.layer(UIDrawingLayer(
            id: id + ".mobile.markdown",
            revision: UInt64(bitPattern: Int64(markdown.hashValue ^ SVGPresentation.shared.revision))
                ^ scroll.bitPattern ^ scale.bitPattern,
            width: logical.width, height: logical.height, in: visible, commands: source.commands)))
        func mapped(_ value: Rect) -> Rect {
            Rect(visible.x + value.x * scale, visible.y + value.y * scale,
                 value.width * scale, value.height * scale)
        }
        for var hit in source.hits {
            hit.rect = mapped(hit.rect).clipped(to: visible)
            list.hits.append(hit)
        }
        for var region in source.inlineMedia ?? [] {
            region.rect = mapped(region.rect)
            region.viewport = mapped(region.viewport)
            if list.inlineMedia == nil { list.inlineMedia = [] }
            list.inlineMedia?.append(region)
        }
        for var document in source.textDocuments {
            document.viewport = mapped(document.viewport)
            document.lines = document.lines.map { line in
                var line = line
                line.rect = mapped(line.rect)
                line.size *= scale
                return line
            }
            list.textDocuments.append(document)
        }
    }
}

/// Deliberately separate from app storage. Nothing in this sample can execute on a host.
public enum MobilePreviewData {
    public static var snapshot: WorkspaceSnapshot {
        WorkspaceSnapshot(nodes: [
            ResourceNode(id: "studio", title: "My workspace", content: .workspace, isDemo: true),
            ResourceNode(
                id: "mac", parentID: "studio", title: "MacBook Pro",
                content: .machine(host: "preview-mac"),
                metrics: Metrics(cpuPercent: 12.8, memoryBytes: 14_200_000_000), isDemo: true),
            ResourceNode(
                id: "sting", parentID: "mac", title: "sting",
                content: .project(path: "~/Projects/sting"), isDemo: true),
            ResourceNode(
                id: "agent", parentID: "sting", title: "iOS workspace",
                content: .agent(provider: "Preview"), status: .running,
                metrics: Metrics(tokens: 12480),
                output:
                    "Exploring a touch-first workspace.\n\nThe Mac owns execution. Your phone keeps the context close.",
                isDemo: true),
            ResourceNode(
                id: "reviewer", parentID: "sting", title: "Review changes",
                content: .agent(provider: "Preview"), status: .running, isDemo: true),
            ResourceNode(
                id: "website", parentID: "mac", title: "Website",
                content: .project(path: "~/Projects/website"), isDemo: true),
            ResourceNode(
                id: "design", parentID: "website", title: "Explore the landing page",
                content: .agent(provider: "Preview"), status: .running, isDemo: true),
            ResourceNode(
                id: "preview", parentID: "website", title: "Preview server",
                content: .process(command: "preview"), isDemo: true),
            ResourceNode(
                id: "notes", parentID: "sting", title: "Mobile direction",
                content: .note(
                    body:
                        "One workspace. Every screen.\n\nKeep the tree, chat, and artifacts connected. Let each screen choose how much to show."
                ), isDemo: true),
            ResourceNode(
                id: "server", parentID: "studio", title: "Development server",
                content: .machine(host: "preview-server"), status: .offline, isDemo: true),
            ResourceNode(
                id: "chat", parentID: "studio", title: "Bring Sting to iPhone",
                content: .conversation, metrics: Metrics(tokens: 3491), isDemo: true),
            ResourceNode(
                id: "m1", parentID: "chat", title: "You",
                content: .message(
                    role: .user, body: "How does the workspace translate to a smaller screen?"),
                isDemo: true),
            ResourceNode(
                id: "m2", parentID: "m1", title: "Sting",
                content: .message(
                    role: .assistant,
                    body:
                        "Keep the same workspace, with one focused surface at a time.\n\nResources stay a tap away. The composer follows you, carrying the context of whatever you open."
                ), isDemo: true),
            ResourceNode(
                id: "m3", parentID: "m2", title: "Sting",
                content: .message(
                    role: .assistant,
                    body:
                        "On a wider display, keep the resource tree beside the conversation. There is room to see both."
                ), isDemo: true),
        ])
    }
}
