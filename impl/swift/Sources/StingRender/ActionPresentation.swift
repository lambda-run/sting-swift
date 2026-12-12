import OneShotUI
import Foundation
import StingProtocol

/// Presentation of a recorded action, never an instruction to execute it.
public struct ActionPresentation: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public let title: String
        public let detail: String
        public let resourceID: String?
    }
    public enum Status: Sendable, Equatable {
        case declined
        case operation(NodeStatus)
        public var title: String {
            switch self {
            case .declined: "Declined"
            case .operation(let status): status.rawValue.capitalized
            }
        }
        var hasDiagnostic: Bool { self == .operation(.failed) || self == .declined }
        var ink: Ink {
            switch self {
            case .operation(.running): .accent
            case .operation(.failed): .danger
            case .declined, .operation(.offline): .warning
            default: .muted
            }
        }
        func drawIndicator(in rect: Rect, into list: inout DisplayList) {
            if self == .operation(.running) {
                UILoadingIndicator.draw(in: rect, ink: ink, into: &list)
            } else {
                let icon: IconName
                switch self {
                case .declined, .operation(.failed), .operation(.offline): icon = .warning
                case .operation(.cancelled): icon = .stop
                case .operation(.idle): icon = .process
                default: icon = .check
                }
                list.commands.append(.icon(rect, icon, ink))
            }
        }
    }
    public let title: String
    public let status: Status
    public let summary: String
    public let rows: [Row]
    public let text: String
    public let code: Bool
    let exitCode: Int32?
    let failureExcerpt: String?
    public init(node: ResourceNode, snapshot: WorkspaceSnapshot) {
        let call = node.actionCall, result = node.actionResult

        title =
            BuiltinAction.resolve(call?.name ?? "")?.title
            ?? (call?.name ?? node.title).replacingOccurrences(of: "_", with: " ").capitalized
        let fields: [String: ActionValue]
        if case .object(let value) = result?.content { fields = value } else { fields = [:] }
        let operation = fields[ActionField.operationID.rawValue]?.string.flatMap {
            snapshot.node($0)
        }
        let failedInitialMessage =
            fields[ActionField.status.rawValue] == .string("created; initial message failed")
        let recordedExit: Int32?
        if case .number(let value) = fields[ActionField.exitCode.rawValue] {
            recordedExit = Int32(exactly: value)
        } else {
            recordedExit = nil
        }
        exitCode = operation?.execution?.exitCode ?? recordedExit
        let isShellResult = BuiltinAction.resolve(call?.name ?? "") == .commandRun
        if result?.failure == .denied { status = .declined }
        else if result?.failure == .cancelled || operation?.status == .cancelled { status = .operation(.cancelled) }
        else if result?.isError == true || failedInitialMessage || (isShellResult && (exitCode ?? 0) != 0) {
            status = .operation(.failed)
        } else {
            status = .operation(operation?.status ?? (result == nil ? node.status : .complete))
        }
        let target = call?.arguments[ActionField.resourceID.rawValue]?.string.flatMap {
            snapshot.node($0)
        }
        var collected: [Row] = [], body = "", isCode = false
        if result?.isError == true {
            body = result?.content.string ?? fields["message"]?.string ?? fields["error"]?.string
                ?? fields[ActionField.output.rawValue]?.string ?? "The action could not be completed."
        } else if call?.name == BuiltinAction.resourceList.rawValue,
            case .array(let children) = fields[ActionField.children.rawValue]
        {
            for child in children.prefix(100) {
                guard case .object(let item) = child else { continue }
                let id = item[ActionField.id.rawValue]?.string
                collected.append(
                    Row(
                        title: id.flatMap { snapshot.node($0)?.title } ?? item[
                            ActionField.title.rawValue]?.string ?? "Resource",
                        detail: [
                            item[ActionField.kind.rawValue]?.string,
                            item[ActionField.status.rawValue]?.string,
                        ].compactMap { $0 }.joined(separator: " · "), resourceID: id))
            }
            if children.count > 100 || fields[ActionField.truncated.rawValue] == .bool(true) {
                collected.append(
                    Row(
                        title: "More resources available",
                        detail: "Open the resource tree to see the rest", resourceID: target?.id))
            }
        } else if call?.name == BuiltinAction.resourceRemove.rawValue,
            case .array(let removed) = fields[ActionField.removed.rawValue]
        {
            for entry in removed.prefix(100) {
                guard case .object(let item) = entry else { continue }
                collected.append(
                    Row(
                        title: item[ActionField.title.rawValue]?.string ?? "Saved item",
                        detail: "Removed", resourceID: nil))
            }
            body = "Removed from this workspace. ⌘Z to undo."
        } else if call?.name == BuiltinAction.conversationCreate.rawValue {
            if let id = fields[ActionField.resourceID.rawValue]?.string,
                let child = snapshot.node(id)
            {
                collected.append(Row(title: child.title, detail: "Open thread", resourceID: id))
                collected.append(
                    Row(
                        title: "Created under",
                        detail: snapshot.node(child.parentID)?.title ?? "Workspace root",
                        resourceID: nil))
            }
            if let operation {
                body =
                    operation.status == .complete
                    ? "Initial request completed."
                    : (operation.status == .failed
                        ? "Initial request failed. Open the thread for details."
                        : (operation.status == .cancelled
                            ? "Initial request stopped." : "Initial request started."))
            } else {
                body =
                    fields[ActionField.status.rawValue]?.string == "created; initial message failed"
                    ? "Thread created, but its initial request was not sent. "
                        + (fields[ActionField.output.rawValue]?.string ?? "")
                    : "Thread created. No message sent yet."
            }
        } else if let operation {
            collected.append(
                Row(title: operation.title, detail: "Open output", resourceID: operation.id))
            body = TerminalText.snapshot(
                operation.output, columns: operation.terminalSize?.columns ?? 100)
            if let directory = call?.arguments[ActionField.directory.rawValue]?.string {
                collected.append(Row(title: "Directory", detail: directory, resourceID: nil))
            }
            isCode = true
        } else if isShellResult, let output = fields[ActionField.output.rawValue]?.string {
            body = TerminalText.snapshot(output, columns: 100)
            isCode = true
        } else if call?.name == BuiltinAction.resourceRead.rawValue {
            let inlineImage =
                fields["image"] != nil
                || (target?.remoteFileSource == nil
                    && target?.filePath.flatMap { MediaContent(source: $0) }?.kind == .image)
            if !inlineImage {
                body = [
                    fields[ActionField.content.rawValue]?.string,
                    fields[ActionField.output.rawValue]?.string,
                ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
                isCode = target?.filePath != nil || target?.content.kind == .process
            }
        } else if call?.name == BuiltinAction.resourceRename.rawValue
            || call?.name == BuiltinAction.fileEdit.rawValue
            || call?.name == BuiltinAction.uiOpen.rawValue
        {
            if let target {
                collected.append(
                    Row(
                        title: target.title,
                        detail: call?.name == BuiltinAction.fileEdit.rawValue
                            ? "Changes saved" : "Open resource", resourceID: target.id))
            }
        } else if !fields.isEmpty {
            for key in fields.keys.sorted().prefix(24) {
                collected.append(
                    Row(
                        title: key.replacingOccurrences(of: "_", with: " ").capitalized,
                        detail: Self.describe(fields[key]!), resourceID: nil))
            }
        } else {
            body = result?.content.string ?? ""
        }
        if call?.name == BuiltinAction.resourceRemove.rawValue,
            case .number(let total) = fields[ActionField.totalCount.rawValue]
        {
            summary = "\(Int(total)) saved items removed"
        } else {
            summary =
                call?.name == BuiltinAction.resourceList.rawValue
                ? "\(collected.filter{$0.resourceID != nil}.count) resources · \(target?.title ?? "Workspace")"
                : target?.title ?? ""
        }
        if let risk = node.actionRisk {
            collected.insert(
                Row(
                    title: "Risk: " + risk.level.rawValue,
                    detail: risk.reason + " · "
                        + String(
                            Int(
                                (risk.confidence.isFinite ? max(0, min(1, risk.confidence)) : 0)
                                    * 100)) + "% · " + risk.classifier,
                    resourceID: nil), at: 0)
        }
        rows = collected
        // Keep the diagnostic at the end of a failed command available in its inline disclosure.
        text = status.hasDiagnostic && isCode ? body : String(body.prefix(8000))
        code = isCode
        failureExcerpt = status.hasDiagnostic ? FailureDiagnostic.excerpt(from: body, preferFirst: !isCode) : nil
    }
    public static func raw(_ node: ResourceNode) -> String {
        struct Audit: Encodable {
            let call: ActionCall?
            let result: ActionResult?
            let risk: ActionRiskDecision?
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return
            (try? encoder.encode(
                Audit(call: node.actionCall, result: node.actionResult, risk: node.actionRisk))).map
        {
            String(decoding: $0, as: UTF8.self)
        } ?? node.output
    }
    private static func describe(_ value: ActionValue) -> String {
        switch value {
        case .string(let value): return value
        case .number(let value): return value.formatted()
        case .bool(let value): return value ? "Yes" : "No"
        case .array(let value): return "\(value.count) items"
        case .object(let value): return "\(value.count) fields"
        case .null: return "—"
        }
    }
}

public struct ActionRenderer: ContentRenderer {
    public init() {}
    private func headerHeight(width: Double) -> Double {
        width < 200 ? 140 : width < 400 ? 108 : 76
    }
    private func rowHeight(width: Double) -> Double { width < 400 ? 44 : 40 }
    public func height(_ presentation: ActionPresentation, width: Double) -> Double {
        headerHeight(width: width) + Double(presentation.rows.count) * rowHeight(width: width)
            + (presentation.text.isEmpty
                ? 0
                : (presentation.code
                    ? SourceTextLayout(presentation.text).height
                    : MarkdownRenderer.height(markdown: presentation.text, width: max(1, width - 8))))
            + 8
    }
    public func draw(
        node: ResourceNode, snapshot: WorkspaceSnapshot, in rect: Rect, scroll: Double,
        into list: inout DisplayList
    ) {
        let value = ActionPresentation(node: node, snapshot: snapshot)
        let card = Rect(
            rect.x + 12, rect.y + 12 - scroll, max(0, rect.width - 24),
            height(value, width: rect.width - 24))
        let firstHit = list.hits.count
        list.commands.append(.clip(rect))
        defer {
            list.commands.append(.unclip)
            let visible = list.hits[firstHit...].compactMap { hit -> HitRegion? in
                var hit = hit
                hit.rect = hit.rect.clipped(to: rect)
                return hit.rect.width > 0 && hit.rect.height > 0 ? hit : nil
            }
            list.hits.replaceSubrange(firstHit..., with: visible)
        }
        list.commands.append(.rounded(card, 10, .raised))
        let compact = card.width < 400, stacked = card.width < 200,
            header = headerHeight(width: card.width)
        let rawWidth = min(88, max(0, card.width - 32)), rawX = card.x + card.width - 12 - rawWidth
        let raw = Rect(
            stacked ? card.x + 16 : rawX, card.y + (stacked ? 72 : compact ? 40 : 8), rawWidth, 30)
        let statusX = compact ? card.x + 16 : card.x + card.width - 208,
            statusY = card.y + (compact ? 48 : 16)
        let statusWidth = max(0, stacked ? card.width - 52 : raw.x - statusX - 28)
        list.text(
            value.title, card.x + 16, card.y + 14, max(0, card.width - (compact ? 32 : 232)),
            size: 13)
        value.status.drawIndicator(in: Rect(statusX, statusY + 1, 12, 12), into: &list)
        list.text(
            value.status.title, statusX + 20, statusY, statusWidth, size: 11, ink: value.status.ink)
        UIControls.button(
            "Raw JSON", in: raw, variant: .ghost, action: .actionRaw, value: node.id,
            accessibilityLabel: "Open raw JSON for " + value.title, into: &list)
        list.text(
            value.summary, card.x + 16, card.y + (stacked ? 112 : compact ? 80 : 43),
            max(0, card.width - 32), size: 11, ink: .muted)
        list.hits.append(
            HitRegion(
                Rect(card.x, card.y, card.width, header), .feedbackStatus, value.summary,
                accessibility: .init(label: value.title + ", " + value.status.title + ". " + value.summary,
                role: .staticText)))
        var y = card.y + header
        for row in value.rows {
            list.commands.append(
                .line(card.x + 16, y - 5, card.x + card.width - 16, y - 5, 1, .line))
            list.text(
                row.title, card.x + 16, y + 3,
                max(0, compact ? card.width - 32 : card.width * 0.6 - 24), size: 12)
            list.text(
                row.detail, compact ? card.x + 16 : card.x + card.width * 0.6,
                y + (compact ? 21 : 4), max(0, compact ? card.width - 32 : card.width * 0.4 - 20),
                size: 10, ink: .muted)
            if let id = row.resourceID {
                list.hits.append(
                    HitRegion(
                        Rect(
                            card.x + 8, y - 3, max(0, card.width - 16),
                            rowHeight(width: card.width) - 2), .actionResource, id,
                        accessibility: .init(label: "Open " + row.title + ", " + row.detail)))
            }
            y += rowHeight(width: card.width)
        }
        if !value.text.isEmpty {
            if value.code {
                SourceTextRenderer().draw(
                    text: value.text, path: nil,
                    in: Rect(card.x + 8, y, card.width - 16, card.height - (y - card.y) - 8),
                    into: &list)
            } else {
                MarkdownRenderer().draw(
                    markdown: value.text,
                    in: Rect(card.x + 4, y, card.width - 8, card.height - (y - card.y) - 8),
                    into: &list)
            }
        }
    }
}
