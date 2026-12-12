import Foundation
import CoreText
import OneShotUI
import StingProtocol

/// An attention canvas and persistent composer for the live workspace.
extension MobileWorkspaceLayout {
    func drawOverview(
        snapshot: WorkspaceSnapshot, state: MobileWorkspaceState, geometry g: MobileGeometry,
        width: Double, height: Double, textScale: Double, nativeEditor: Bool, bottomSafeArea: Double
    ) -> MobileWorkspaceFrame {
        let safe = g.safe
        let scale = min(1.6, max(1, textScale))
        let geometry = MobileTrayGeometry(
            safe: safe, textScale: scale, bottomSafeArea: bottomSafeArea)
        let tray = Rect(
            safe.x + 8, geometry.top(for: state.trayDetent), safe.width - 16,
            geometry.height(for: state.trayDetent))
        // Scroll beneath independent controls rather than clipping at a header band.
        let map = Rect(
            safe.x, safe.y, safe.width, max(0, geometry.top(for: .minimized) - safe.y - 6))
        let topPadding = 84.0
        var list = DisplayList(width: width, height: height)
        list.fill(Rect(0, 0, width, height), .background)
        list.commands.append(.clip(safe))
        var chrome = DisplayList(width: width, height: height)
        chrome.commands.append(.clip(safe))
        let home = Rect(safe.x + 16, safe.y + 4, 120, 48)
        chrome.text("Sting", home.x + 6, home.y, home.width, size: 30)
        chrome.hits.append(HitRegion(home, .nav, "home", accessibility: .init(label: "Sting home")))
        chrome.commands.append(.unclip)

        list.commands.append(.clip(map))
        var limit = 0.0, detailLimit = 0.0
        if state.selectedID != nil {
            detailLimit = drawDetail(
                snapshot, state, Rect(map.x, map.y + 58, map.width, max(0, map.height - 58)), scale,
                &list)
        } else if state.overviewList || state.section != .workspace {
            limit = drawMaster(
                snapshot, state, Rect(map.x, map.y + 64, map.width, max(0, map.height - 64)), scale,
                &list)
        } else {
            let attention = MobileAttention.items(in: snapshot)
            let top = map.y + topPadding
            list.text("For you", map.x + 22, top, map.width - 44, size: 24)
            if attention.isEmpty {
                let disconnected = snapshot.nodes.isEmpty && !state.isConnected
                list.text(
                    disconnected ? "Bring your workspace here." : "You're all caught up.",
                    map.x + 22, top + 62, map.width - 44, size: 20)
                list.text(
                    disconnected
                        ? "Open your profile to connect your Mac."
                        : "Requests and results will appear here.", map.x + 22, top + 99,
                    map.width - 44, size: 13, ink: .muted)
            } else {
                let rowHeight = 76.0
                let rows = Rect(map.x, top + 48, map.width, max(0, map.y + map.height - top - 48))
                limit = max(0, Double(attention.count) * rowHeight - 8 - rows.height)
                list.commands.append(.clip(rows))
                var y = rows.y - min(limit, max(0, state.scrollOffset))
                for item in attention {
                    defer { y += rowHeight }
                    let card = Rect(map.x + 16, y, map.width - 32, 68)
                    guard card.y + card.height > rows.y, card.y < rows.y + rows.height else {
                        continue
                    }
                    glass(card, radius: 16, list: &list)
                    list.commands.append(
                        .icon(
                            Rect(card.x + 16, card.y + 13, 20, 20),
                            item.approvalID != nil ? .shield : item.failed ? .warning : .artifact,
                            item.failed ? .danger : .accent))
                    list.text(item.title, card.x + 48, card.y + 9, card.width - 64, size: 15)
                    list.text(
                        item.detail, card.x + 48, card.y + 36, card.width - 64, size: 12,
                        ink: .muted)
                    list.hits.append(
                        HitRegion(
                            card.clipped(to: rows), item.approvalID == nil ? .select : .choose,
                            item.approvalID ?? item.resourceID,
                            accessibility: .init(label: item.title + ", " + item.detail)))
                }
                list.commands.append(.unclip)
            }
        }
        list.commands.append(.unclip)
        list.commands.append(.unclip)
        let background = list
        var sticky = DisplayList(width: 44, height: 44)
        glass(Rect(0, 0, 44, 44), radius: 22, list: &sticky)
        control(
            Rect(0, 0, 44, 44), icon: state.overviewList ? .workspace : .stackedPanes, action: .nav,
            value: "overview-list",
            label: state.overviewList ? "Show attention canvas" : "Browse workspace", list: &sticky)
        list.commands += chrome.commands
        list.hits += chrome.hits
        if geometry.accessoryOpacity(at: tray.y) > 0.05 {
            let toggle = Rect(tray.x + tray.width - 48, tray.y - 60, 44, 44)
            glass(toggle, radius: 22, list: &list)
            control(
                toggle, icon: state.overviewList ? .workspace : .stackedPanes, action: .nav,
                value: "overview-list",
                label: state.overviewList ? "Show attention canvas" : "Browse workspace",
                list: &list)
        }
        list.hits = list.hits.compactMap { hit in
            var hit = hit
            hit.rect = hit.rect.clipped(
                to: Rect(safe.x, safe.y, safe.width, max(0, tray.y - safe.y)))
            return hit.rect.width > 0 && hit.rect.height > 0 ? hit : nil
        }
        let trayViewport = Rect(safe.x, safe.y, safe.width, max(0, geometry.bottomEdge - safe.y))
        let input = drawTray(
            snapshot: snapshot, state: state, tray: tray, viewport: trayViewport,
            nativeEditor: nativeEditor, contentOffset: geometry.contentOffset(at: tray.y),
            list: &list)
        let bottomInset = max(0, height - safe.y - safe.height)
        let surfaceHeight = geometry.expandedHeight + bottomInset + 24
        var surface = DisplayList(width: tray.width, height: surfaceHeight)
        let surfaceBounds = Rect(0, 0, tray.width, surfaceHeight)
        let localInput = drawTray(
            snapshot: snapshot, state: state, tray: surfaceBounds, viewport: surfaceBounds,
            nativeEditor: nativeEditor, list: &surface)
        return MobileWorkspaceFrame(
            displayList: list, geometry: g, input: input,
            masterScrollLimit: limit, detailScrollLimit: detailLimit, tray: tray,
            backgroundDisplayList: background, chromeDisplayList: chrome, stickyDisplayList: sticky,
            trayDisplayList: surface, trayInput: localInput, trayGeometry: geometry)
    }

    private func drawTray(
        snapshot: WorkspaceSnapshot, state: MobileWorkspaceState, tray: Rect,
        viewport safe: Rect, nativeEditor: Bool, contentOffset: Double = 0, list: inout DisplayList
    ) -> Rect {
        let contentY = tray.y + contentOffset
        let firstHit = list.hits.count
        let avatar = Rect(tray.x + tray.width - 60, contentY + 50, 44, 44)
        let field = Rect(tray.x + 16, contentY + 43, tray.width - 84, 58)
        let input = Rect(field.x + 16, field.y + 5, max(1, field.width - 68), 48)
        if !nativeEditor {
            glass(
                Rect(tray.x, tray.y, tray.width, safe.y + safe.height - tray.y + 24), radius: 34,
                list: &list)
        }
        list.commands.append(.clip(safe))
        if !nativeEditor {
            list.commands.append(
                .rounded(Rect(tray.x + (tray.width - 38) / 2, tray.y + 11, 38, 5), 2.5, .muted))
        }
        list.hits.append(
            HitRegion(
                Rect(tray.x + (tray.width - 80) / 2, tray.y, 80, 44), .nav, "overview-tray",
                accessibility: .init(label: state.trayExpanded
                    ? "Collapse composer tray" : "Expand composer tray")))
        list.commands.append(.rounded(field, 29, .raised))
        list.commands.append(.roundedStroke(field, 29, 1, .line))
        if !nativeEditor {
            list.text(
                Self.composerPlaceholder, input.x, input.y + 10, input.width, size: 14, ink: .muted)
        }
        control(
            Rect(field.x + field.width - 46, field.y + 7, 44, 44),
            icon: state.isDictating ? .stop : .microphone, action: .microphoneRequest,
            label: state.isDictating ? "Stop dictation" : "Dictate a message", list: &list)
        list.commands.append(.ellipse(avatar, .selected))
        list.commands.append(.ellipse(Rect(avatar.x + 16, avatar.y + 9, 12, 12), .accent))
        list.commands.append(.rounded(Rect(avatar.x + 10, avatar.y + 25, 24, 12), 6, .accent))
        list.hits.append(
            HitRegion(avatar, .settings, accessibility: .init(label: "Your profile and settings")))
        // Mock slots intentionally have no actions until their purpose is defined.
        let placeholderWidth = CTLineGetTypographicBounds(
            CTLineCreateWithAttributedString(
                TextTypography.attributed([StyledTextRun("Placeholder", .muted)], size: 11)), nil,
            nil, nil)
        for index in 0..<3 {
            let center = tray.x + tray.width * Double(2 * index + 1) / 6
            list.commands.append(.ellipse(Rect(center - 22, contentY + 124, 44, 44), .selected))
            list.text(
                "Placeholder", center - placeholderWidth / 2, contentY + 177, placeholderWidth + 1,
                size: 11, ink: .muted)
        }
        list.text("Recent chats", tray.x + 21, contentY + 216, tray.width - 42, size: 19)
        if snapshot.nodes.isEmpty {
            let connect = Rect(tray.x + 20, contentY + 260, tray.width - 40, 44).clipped(to: safe)
            if connect.height > 0 {
                list.text(
                    state.requiresLocalNetworkAccess ? "Open Settings" : "Pair with Mac", connect.x,
                    connect.y, connect.width, size: 13, ink: .accent)
                list.hits.append(
                    HitRegion(
                        connect, .connections,
                        accessibility: .init(label: state.requiresLocalNetworkAccess
                            ? "Open Settings to allow Local Network" : "Pair with Mac")))
            }
        } else {
            var y = contentY + 260
            for node in snapshot.nodes.filter({ $0.content.kind == .conversation }).sorted(by: {
                $0.updatedAt > $1.updatedAt
            }) {
                let r = Rect(tray.x + 16, y, tray.width - 32, 52)
                if r.y >= safe.y + safe.height { break }
                resourceCard(node, rect: r, clip: safe, list: &list)
                y += 60
            }
        }
        list.commands.append(.unclip)
        let trayHits = list.hits[firstHit...].compactMap { hit -> HitRegion? in
            var clipped = hit
            clipped.rect = hit.rect.clipped(to: safe)
            return clipped.rect.width > 0 && clipped.rect.height > 0 ? clipped : nil
        }
        list.hits.removeSubrange(firstHit...)
        list.hits.append(contentsOf: trayHits)
        return input
    }

    private func glass(_ rect: Rect, radius: Double, list: inout DisplayList) {
        list.commands.append(.rounded(rect, radius, .raised))
        list.commands.append(.roundedStroke(rect, radius, 1, .line))
    }

    private func control(
        _ rect: Rect, icon: IconName, action: HitAction, value: String = "", label: String,
        list: inout DisplayList
    ) {
        list.commands.append(.icon(Rect(rect.x + 12, rect.y + 12, 20, 20), icon, .accent))
        list.hits.append(HitRegion(rect, action, value, accessibility: .init(label: label)))
    }

    private func resourceCard(_ node: ResourceNode, rect: Rect, clip: Rect, list: inout DisplayList)
    {
        glass(rect, radius: 14, list: &list)
        list.commands.append(
            .icon(
                Rect(rect.x + 13, rect.y + 17, 18, 18), IconName(kind: node.content.kind), .accent))
        list.text(node.title, rect.x + 46, rect.y + 15, rect.width - 64, size: 14)
        if node.status == .running {
            list.commands.append(
                .ellipse(Rect(rect.x + rect.width - 17, rect.y + 13, 6, 6), .success))
        }
        let hit = rect.clipped(to: clip)
        if hit.height > 0 && hit.width > 0 {
            list.hits.append(
                HitRegion(
                    hit, .select, node.id,
                    accessibility: .init(label: node.title + ", " + node.status.rawValue)))
        }
    }
}
