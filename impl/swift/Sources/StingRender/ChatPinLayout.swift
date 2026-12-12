import OneShotUI
import StingProtocol

/// Fixed reference surface; the transcript keeps its own scroll and selection.
public enum ChatPinLayout {
    public static func isControl(_ action: HitAction) -> Bool {
        [.chatPinToggle, .chatPinSelect, .chatOutputOpen].contains(action)
    }
    private static func identify(from first: Int, namespace: String, into list: inout DisplayList) {
        for index in first..<list.hits.count where isControl(list.hits[index].action) {
            list.hits[index].keyboardID =
                "chat.\(namespace).\(list.hits[index].action.rawValue):\(list.hits[index].value)"
        }
    }
    public static func height(in rect: Rect, hasPins: Bool) -> Double {
        hasPins && rect.height >= 92
            ? min(rect.height - 60, max(32, min(220, rect.height * 0.35))) : 0
    }
    public static func controls(
        _ node: ResourceNode, in rect: Rect, viewport: Rect, into list: inout DisplayList
    ) {
        guard ChatPin.supports(node), rect.width >= 56 else { return }
        let first = list.hits.count
        defer { identify(from: first, namespace: "output", into: &list) }
        let pinned = node.chatPin?.isPinned == true
        let pin = Rect(rect.x + rect.width - 56, rect.y + 2, 26, 24).clipped(to: viewport)
        let open = Rect(rect.x + rect.width - 28, rect.y + 2, 26, 24).clipped(to: viewport)
        guard pin.height >= 20 else { return }
        UIControls.button(
            "", in: pin, variant: .ghost, icon: pinned ? .pinFilled : .pin, action: .chatPinToggle,
            value: node.id,
            accessibilityLabel: pinned ? "Unpin output" : "Pin output", into: &list)
        UIControls.button(
            "", in: open, variant: .ghost, icon: .openInPane, action: .chatOutputOpen,
            value: node.id,
            accessibilityLabel: "Open output in pane", into: &list)
    }
    public static func draw(
        _ pins: [ResourceNode], snapshot: WorkspaceSnapshot, selectedID: String?, owner: String,
        in rect: Rect, into list: inout DisplayList
    ) -> Rect {
        let h = height(in: rect, hasPins: !pins.isEmpty)
        guard h > 0, !pins.isEmpty else { return rect }
        let first = list.hits.count
        defer { identify(from: first, namespace: "pinned", into: &list) }
        let index = pins.firstIndex(where: { $0.id == selectedID }) ?? 0, node = pins[index]
        let tray = Rect(rect.x, rect.y, rect.width, h)
        MessageRunDetails.registerContext(node, owner: PaneControlTarget(owner, node.id), in: tray, viewport: rect, into: &list)
        list.commands.append(.clip(tray))
        list.fill(tray, .panel)
        let compact = rect.width < 220
        let controls = min(
            rect.width, compact ? (pins.count > 1 ? 84.0 : 56.0) : (pins.count > 1 ? 196.0 : 134.0))
        let label = (node.chatPin?.source == .assistant ? "AI pinned · " : "Pinned · ") + node.title
        list.text(
            label, rect.x + 12, rect.y + 8, max(0, rect.width - controls - 20), size: 11,
            ink: .muted)
        let right = rect.x + rect.width
        if compact {
            ChatPinLayout.controls(
                node, in: Rect(rect.x, rect.y, rect.width, 32), viewport: tray, into: &list)
            if pins.count > 1, rect.width >= 84 {
                UIControls.button(
                    "", in: Rect(right - 84, rect.y + 3, 26, 24), variant: .ghost,
                    icon: .chevronRight,
                    action: .chatPinSelect,
                    value: PaneControlTarget(owner, pins[(index + 1) % pins.count].id).encoded,
                    accessibilityLabel: "Next pinned output", into: &list)
            }
        } else if pins.count > 1 {
            UIControls.button(
                "\(index+1)/\(pins.count)", in: Rect(right - 196, rect.y + 3, 58, 26),
                variant: .ghost,
                action: .chatPinSelect,
                value: PaneControlTarget(owner, pins[(index + 1) % pins.count].id).encoded,
                accessibilityLabel: "Next pinned output", into: &list)
        }
        if !compact {
            UIControls.button(
                "Open", in: Rect(right - 134, rect.y + 3, 66, 26), variant: .ghost,
                action: .chatOutputOpen, value: node.id,
                accessibilityLabel: "Open pinned output in pane", into: &list)
            UIControls.button(
                "Unpin", in: Rect(right - 64, rect.y + 3, 60, 26), variant: .ghost,
                action: .chatPinToggle, value: node.id, into: &list)
        }
        if h > 48 {
            let body = Rect(rect.x + 8, rect.y + 32, max(0, rect.width - 16), h - 36)
            if node.actionCall != nil {
                let action = ActionPresentation(node: node, snapshot: snapshot)
                let output = ChatPin.outputResource(node, in: snapshot)
                if action.code {
                    SourceTextRenderer().draw(
                        text: TerminalText.snapshot(
                            action.text, columns: output.terminalSize?.columns ?? 100), path: nil,
                        in: body, lineNumbers: false, into: &list)
                } else {
                    MarkdownRenderer().draw(markdown: action.text, in: body, into: &list)
                }
                if output.content.kind == .process, output.status == .running {
                    if list.terminalViewports == nil { list.terminalViewports = [] }
                    list.terminalViewports?.append(
                        TerminalViewport(output.id, in: body, priority: 2))
                }
            } else if case .process(let command) = node.content {
                let text = TerminalText.snapshot(
                    node.output, columns: node.terminalSize?.columns ?? 100)
                SourceTextRenderer().draw(
                    text: "$ " + command + (text.isEmpty ? "" : "\n" + text), path: nil, in: body,
                    lineNumbers: false, into: &list)
                if node.status == .running {
                    if list.terminalViewports == nil { list.terminalViewports = [] }
                    list.terminalViewports?.append(TerminalViewport(node.id, in: body, priority: 2))
                }
            } else if let source = node.filePath, let media = MediaContent(source: source, title: node.title) {
                media.draw(in: body, viewport: body, id: node.id, audioResourceID: node.id,
                           compactAudio: media.kind == .audio, into: &list)
            } else {
                MarkdownRenderer().draw(
                    markdown: node.content.text + (node.output.isEmpty ? "" : "\n\n" + node.output),
                    in: body, into: &list)
            }
        }
        list.commands.append(.unclip)
        list.commands.append(.line(rect.x, rect.y + h - 1, right, rect.y + h - 1, 1, .line))
        return Rect(rect.x, rect.y + h, rect.width, max(0, rect.height - h))
    }
}
