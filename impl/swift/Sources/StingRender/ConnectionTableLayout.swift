import Foundation
import OneShotUI
import StingProtocol

public struct ConnectionAllowance: Sendable {
    public var remaining: Double
    public var limit: Double?
    public var label: String
    public var detail: String
    public init(remaining: Double, limit: Double? = nil, label: String, detail: String) {
        self.remaining = remaining
        self.limit = limit
        self.label = label
        self.detail = detail
    }
}
public struct ConnectionTableRow: Sendable {
    public var id: String
    public var provider: String
    public var account: String
    public var model: String
    public var enabled: Bool
    public var allowance: ConnectionAllowance?
    public var needsAttention: Bool
    public init(
        id: String, provider: String, account: String, model: String, enabled: Bool,
        allowance: ConnectionAllowance? = nil, needsAttention: Bool = false
    ) {
        self.id = id
        self.provider = provider
        self.account = account
        self.model = model
        self.enabled = enabled
        self.allowance = allowance
        self.needsAttention = needsAttention
    }
}

extension ConnectionTableRow {
    /// Preserve distinct routes even when multiple registrations share the same email.
    package static func distinguishingAccounts(_ rows: [Self]) -> [Self] {
        let counts = Dictionary(grouping: rows, by: { [$0.provider, $0.account] })
        var occurrences: [[String]: Int] = [:]
        return rows.map { row in
            let key = [row.provider, row.account]
            guard (counts[key]?.count ?? 0) > 1 else { return row }
            occurrences[key, default: 0] += 1
            var labeled = row
            labeled.account += " · Connection \(occurrences[key, default: 0])"
            return labeled
        }
    }
}

/// Drawing, paging and pointer input share this geometry.
public struct ConnectionTableGeometry: Sendable {
    public let width: Double, height: Double, top: Double
    public var tableY: Double { top + 354 }
    public var rowHeight: Double { 78 }
    public var pageSize: Int { max(1, Int((height - tableY - 140) / rowHeight)) }
    public func start(page: Int, count: Int) -> Int {
        min(max(0, page) * pageSize, max(0, count - 1) / pageSize * pageSize)
    }
    public func row(_ offset: Int) -> Rect {
        Rect(24, tableY + 38 + Double(offset) * rowHeight, width - 48, rowHeight)
    }
    public init(width: Double, height: Double, top: Double = 12) {
        self.width = width
        self.height = height
        self.top = top
    }
}
public enum ConnectionAccountFilter: String, CaseIterable, Sendable {
    case all, enabled, attention
    public var title: String {
        switch self {
        case .all: "All"
        case .enabled: "Enabled"
        case .attention: "Last request failed"
        }
    }
}

public enum ConnectionTableLayout {
    public static func draw(
        rows: [ConnectionTableRow], roundRobin: Bool, page: Int, width: Double, height: Double,
        usage: ConnectionUsageOverview = .init(snapshot: WorkspaceSnapshot()),
        credentialStorage: String = "Keychain", routing: ConnectionRouting? = nil,
        defaults: [String: ConnectionSelection] = [:], draggingID: String? = nil,
        dropTarget: String? = nil, filter: ConnectionAccountFilter = .all,
        accountCount: Int? = nil, enabledCount: Int? = nil,
        defaultAccounts: [ConnectionTableRow]? = nil,
        top: Double = 12, into list: inout DisplayList
    ) {
        let mode = routing ?? (roundRobin ? .roundRobin : .priority)
        let g = ConnectionTableGeometry(width: width, height: height, top: top)
        let inner = width - 48
        list.text("Model accounts", 24, top, inner, size: 20)
        let providers = ConnectionBrand.allCases, gap = 8.0
        let providerWidth = (inner - gap * Double(providers.count)) / Double(providers.count + 1)
        for (i, brand) in providers.enumerated() {
            let rect = Rect(24 + Double(i) * (providerWidth + gap), top + 42, providerWidth, 44)
            UIControls.button(
                "", in: rect, action: .connection, value: "add:" + brand.rawValue,
                accessibilityLabel: "Connect " + brand.title, into: &list)
            if providerWidth < 112 {
                brand.draw(in: Rect(rect.x + (rect.width - 22) / 2, rect.y + 4, 22, 22), into: &list)
                list.commands.append(.centerText(
                    Rect(rect.x + 2, rect.y + 26, rect.width - 4, 16), brand.title, 10, .text, false))
            } else {
                let groupWidth = min(rect.width - 12, 28 + Double(brand.title.count) * 12 * 0.57)
                let x = rect.x + (rect.width - groupWidth) / 2
                brand.draw(in: Rect(x, rect.y + 9, 26, 26), into: &list)
                list.text(
                    brand.title, x + 30, rect.y + 15, max(0, rect.width - (x - rect.x) - 34), size: 12)
            }
        }
        UIControls.button(
            LocalModel.title, in: Rect(width - 24 - providerWidth, top + 42, providerWidth, 44),
            action: .connection, value: "add:chatJimmy", into: &list)
        UIControls.button(
            "+  API endpoint", in: Rect(width - 185, top + 98, 161, 30), variant: .ghost,
            action: .connection, value: "add:custom", into: &list)
        let defaultWidth = inner / 3
        list.fill(Rect(24, top + 140, inner, 1), .line)
        for (i, role) in ConnectionRole.allCases.enumerated() {
            let x = 24 + Double(i) * defaultWidth
            let inset = i == 0 ? 0.0 : 16.0
            if i > 0 { list.fill(Rect(x, top + 158, 1, 64), .line) }
            let explicit = defaults[role.rawValue]
            let selected = explicit ?? defaults[ConnectionRole.general.rawValue]
            let row = selected.flatMap { selection in
                (defaultAccounts ?? rows).first { $0.id == selection.accountID }
            }
            list.text(
                role.title, x + inset, top + 160, defaultWidth - inset - 62, size: 11, ink: .muted)
            UIControls.button(
                "", in: Rect(x + defaultWidth - 62, top + 150, 60, 28), variant: .ghost,
                action: .select, value: "default:" + role.rawValue,
                accessibilityLabel: "Change " + role.title, into: &list)
            list.text("Change", x + defaultWidth - 57, top + 160, 55, size: 10, ink: .muted)
            if let brand = row.flatMap({ ConnectionBrand.named($0.provider) }) {
                brand.draw(in: Rect(x + inset, top + 187, 25, 25), into: &list)
            }
            list.text(
                row?.provider == LocalModel.route ? LocalModel.title : (selected?.model ?? "Choose model"), x + inset + 29, top + 185,
                defaultWidth - inset - 35, size: 13)
            let detail =
                explicit == nil && role != .general
                ? "Same as default"
                : row.map { LocalModel.providerTitle($0.provider) + " · " + $0.account } ?? "Select an account"
            list.text(
                detail, x + inset + 29, top + 206, defaultWidth - inset - 35, size: 10, ink: .muted)
        }
        list.fill(Rect(24, top + 240, inner, 1), .line)
        list.text(
            "Connected accounts  \(accountCount ?? rows.count)", 24, top + 274,
            inner * 0.42, size: 12)
        let modeWidth = min(280.0, inner * 0.54)
        UIControls.segments(
            ConnectionRouting.allCases.map(\.title),
            selected: ConnectionRouting.allCases.firstIndex(of: mode) ?? 0,
            in: Rect(width - 24 - modeWidth, top + 260, modeWidth, 34), action: .select,
            values: ConnectionRouting.allCases.map { "routing:" + $0.rawValue }, into: &list)
        list.text(mode.detail, 24, top + 308, inner, size: 11, ink: .muted)
        var filterX = 24.0
        for item in ConnectionAccountFilter.allCases {
            let filterWidth = item == .attention ? 125.0 : 66.0
            let rect = Rect(filterX, top + 329, filterWidth, 28)
            if item == filter { list.commands.append(.rounded(rect, 8, .raised)) }
            UIControls.button(
                "", in: rect, variant: .ghost, action: .select,
                value: "filter:" + item.rawValue, accessibilityLabel: item.title, into: &list)
            list.text(
                item.title, filterX + 10, top + 338, filterWidth - 16, size: 11,
                ink: item == filter ? .text : .muted)
            filterX += filterWidth + 2
        }
        // The native search field occupies the right side of this toolbar.
        let accountWidth = inner * 0.26, modelWidth = inner * 0.16, remainingWidth = inner * 0.30
        let modelX = 24 + accountWidth, remainingX = modelX + modelWidth,
            usageX = remainingX + remainingWidth, toggleX = width - 95
        list.fill(Rect(24, g.tableY + 10, inner, 1), .line)
        func heading(_ title: String, x: Double, width: Double, sort: String? = nil) {
            list.text(title, x, g.tableY + 23, width, size: 11, ink: .muted)
            if let sort, mode != .priority {
                list.hits.append(
                    HitRegion(
                        Rect(x, g.tableY + 11, width, 27), .sort, sort,
                        accessibility: .init(label: "Sort by " + title)))
            }
        }
        heading("Account", x: 24, width: accountWidth - 8, sort: "account")
        heading("Model / speed", x: modelX, width: modelWidth - 8, sort: "speed")
        heading("Remaining / balance", x: remainingX, width: remainingWidth - 8)
        heading(
            width < 800 ? "Usage" : "Workspace usage", x: usageX,
            width: max(0, toggleX - usageX - 10), sort: "usage")
        heading("On", x: toggleX, width: 32)
        let start = g.start(page: page, count: rows.count)
        let visible = Array(rows.dropFirst(start).prefix(g.pageSize))
        for (offset, row) in visible.enumerated() {
            let rect = g.row(offset), y = rect.y + 20
            list.fill(Rect(rect.x, rect.y + rect.height, rect.width, 1), .line)
            if row.id == draggingID { list.fill(rect, .selected) }
            if row.id == dropTarget { list.fill(Rect(rect.x, rect.y, rect.width, 2), .accent) }
            let dragWidth = mode == .priority ? 18.0 : 0
            if mode == .priority {
                UIControls.button(
                    "≡", in: Rect(24, y, 18, 36), variant: .ghost, action: .select,
                    value: "drag:" + row.id, accessibilityLabel: "Reorder " + LocalModel.providerTitle(row.provider),
                    into: &list)
            }
            ConnectionBrand.named(row.provider)?.draw(
                in: Rect(24 + dragWidth, y, 30, 30), into: &list)
            let textX = 60 + dragWidth
            let providerTitle = LocalModel.providerTitle(row.provider)
            list.text(providerTitle, textX, y, max(0, modelX - textX - 15), size: 13)
            list.text(
                row.account, textX, y + 23, max(0, modelX - textX - 15), size: 10, ink: .muted)
            let dotX = min(modelX - 13, textX + Double(providerTitle.count) * 7.2 + 7)
            list.commands.append(
                .rounded(
                    Rect(dotX, y + 5, 5, 5), 2.5,
                    row.needsAttention ? .warning : row.enabled ? .success : .muted))
            if row.provider != LocalModel.route {
                list.text(row.model.isEmpty ? "Choose model" : row.model, modelX, y, modelWidth - 12, size: 12)
            }
            let stats = usage.accounts[row.id] ?? ConnectionUsageSummary()
            list.text(stats.outputRateLabel, modelX, y + 23, modelWidth - 12, size: 10, ink: .muted)
            if row.needsAttention {
                list.text(
                    "Last request failed", remainingX, y + 10, remainingWidth - 20, size: 11,
                    ink: .warning)
            } else if let allowance = row.allowance {
                list.text(allowance.label, remainingX, y - 3, remainingWidth - 20, size: 12)
                if let limit = allowance.limit, limit > 0, limit.isFinite {
                    let ratio = max(0, min(1, allowance.remaining / limit))
                    let track = Rect(remainingX, y + 22, remainingWidth - 24, 4)
                    list.commands.append(.rounded(track, 2, .line))
                    list.commands.append(
                        .rounded(
                            Rect(track.x, track.y, track.width * ratio, 4), 2,
                            ratio < 0.2 ? .warning : .success))
                }
                list.text(
                    allowance.detail, remainingX, y + 34, remainingWidth - 20, size: 10, ink: .muted
                )
            } else {
                list.text(
                    "Not reported", remainingX, y + 10, remainingWidth - 20, size: 11, ink: .muted)
            }
            list.commands.append(
                .rightText(
                    Rect(usageX, y + 3, max(0, toggleX - usageX - 18), 24),
                    stats.tokens == nil ? "Not recorded" : stats.tokenLabel, 12,
                    stats.tokens == nil ? .muted : .text, false))
            let toggle = Rect(toggleX, y + 7, 30, 18)
            list.commands.append(.rounded(toggle, 9, row.enabled ? .success : .line))
            list.commands.append(
                .rounded(
                    Rect(toggle.x + (row.enabled ? 14 : 2), toggle.y + 2, 14, 14),
                    7, Ink(1, 1, 1, 1)))
            list.hits.append(
                HitRegion(
                    toggle.inset(-5), .toggle, row.id,
                    accessibility: .init(label: providerTitle + (row.enabled ? ", On" : ", Off"))))
            UIControls.button(
                "›", in: Rect(width - 47, y, 23, 32), variant: .ghost, action: .select,
                value: row.id, accessibilityLabel: "Edit " + providerTitle + " " + row.account,
                into: &list)
        }
        if rows.isEmpty {
            list.text(
                accountCount == nil || accountCount == 0
                    ? "Connect a provider to get started." : "No matching accounts.",
                24, g.tableY + 64, inner, size: 13, ink: .muted)
        }
        let footerY = g.row(visible.count).y + (visible.isEmpty ? 60 : 0)
        list.text(
            "\(accountCount ?? rows.count) accounts · \(enabledCount ?? rows.filter(\.enabled).count) enabled",
            24, footerY + 20, inner * 0.4, size: 10, ink: .muted)
        list.commands.append(
            .rightText(
                Rect(24 + inner * 0.4, footerY + 13, inner * 0.6, 24),
                "Workspace total  \(usage.total.tokenLabel) · \(usage.total.requests) requests", 10,
                .muted, false))
        if rows.count > g.pageSize {
            UIControls.button(
                "‹", in: Rect(width - 94, footerY + 36, 30, 27),
                state: start > 0 ? .normal : .disabled, action: .up, value: "pool.page", into: &list
            )
            UIControls.button(
                "›", in: Rect(width - 59, footerY + 36, 30, 27),
                state: start + g.pageSize < rows.count ? .normal : .disabled,
                action: .down, value: "pool.page", into: &list)
        }
        let storageY = footerY + (rows.count > g.pageSize ? 75 : 52)
        list.fill(Rect(24, storageY, inner, 1), .line)
        list.text("Credential storage", 24, storageY + 26, 125, size: 11, ink: .muted)
        UIControls.segments(
            ["Local JSON", "Keychain"], selected: credentialStorage.contains("Local JSON") ? 0 : 1,
            in: Rect(150, storageY + 12, 180, 34), action: .select,
            values: ["credentials.localJSON", "credentials.keychain"], into: &list)
        UIControls.button(
            "Import from Keychain", in: Rect(width - 190, storageY + 15, 166, 28), variant: .ghost,
            action: .select, value: "credentials.import", into: &list)
    }
}
