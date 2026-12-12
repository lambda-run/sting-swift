import OneShotUI
import Foundation
import StingProtocol
#if canImport(CoreText)
import CoreText
#endif

/// Toolbar geometry is shared by rendering, pointer hit testing and keyboard focus.
public struct ComposerToolbar: Sendable {
    public static let labelFontSize = 12.0
    public static let actions: [HitAction] = [.attach, .route, .approval, .model, .send]
    public struct Item: Sendable {
        public let action: HitAction
        public let rect: Rect
        public let label: String
        public let expansion: Double

        /// Expansion reveals text after the compact target; it never moves the icon.
        public var iconRect: Rect {
            let side = min(rect.height, ComposerContentLayout.Metrics.toolbarIconSide)
            let leadingInset = (rect.height - side) / 2
            return Rect(rect.x + leadingInset, rect.y + (rect.height - side) / 2, side, side)
        }

        public func drawLabel(into list: inout DisplayList) {
            guard expansion > 0.01 else { return }
            let size = ComposerToolbar.labelFontSize
            #if canImport(CoreText)
            let font = TextTypography.font(size: size)
            let lineHeight = CTFontGetAscent(font) + CTFontGetDescent(font)
            #else
            let lineHeight = size
            #endif
            // Match centerText's font-metric placement, including the raster's
            // two-point top padding, while retaining left alignment on expansion.
            let top = rect.y + (rect.height - lineHeight) / 2 - 2
            var ink = Ink.text
            ink.a = expansion
            let labelInset = rect.height + UISpacing.xs.points
            let labelWidth = max(0, rect.width - labelInset - UISpacing.sm.points)
            list.commands.append(.clip(Rect(rect.x + labelInset, rect.y, labelWidth, rect.height)))
            list.text(label, rect.x + labelInset + (1 - expansion) * UISpacing.xs.points, top,
                labelWidth, size: size, ink: ink)
            list.commands.append(.unclip)
        }
    }
    public let items: [Item]
    /// Part of the send control, never an independent item in the toolbar gap.
    public let sendOptionsRect: Rect?
    public var focusActions: [HitAction] {
        Self.actions.dropLast() + (sendOptionsRect == nil ? [] : [.queueAuto]) + [.send]
    }
    public func rect(for action: HitAction) -> Rect? {
        action == .queueAuto ? sendOptionsRect : items.first { $0.action == action }?.rect
    }

    public func drawSendOptions(automatic: Bool, focused: Bool, into list: inout DisplayList) {
        guard let options = sendOptionsRect,
            let send = items.first(where: { $0.action == .send })?.rect
        else { return }
        list.commands.append(.rounded(
            Rect(options.x, options.y, options.width + send.width, options.height),
            options.height / 2, .raised))
        list.commands.append(.icon(
            Rect(options.x + (options.width - 10) / 2, options.y + (options.height - 10) / 2, 10, 10),
            .chevronDown, .muted))
        if focused {
            list.commands.append(.roundedStroke(options.inset(-2), 8, 1.5, .accent))
        }
        list.hits.append(.init(options, .queueAuto,
            accessibility: .init(label: "Follow-up handling: " + (automatic ? "Automatic" : "Wait for current reply")
                + ". Open send options.")))
    }

    /// Occupies only the unused toolbar space; expanding controls never overlap it.
    public var voiceRect: Rect {
        let left = items.prefix(3).map { $0.rect.x + $0.rect.width }.max() ?? 0
        let right = items.first(where: { $0.action == .model })?.rect.x ?? left
        let height = min(UISpacing.lg.points, items.first?.rect.height ?? 0)
        let width = max(0, min(320, right - left - UISpacing.lg.points))
        return Rect(
            left + (right - left - width) / 2,
            (items.first?.rect.y ?? 0) + ((items.first?.rect.height ?? 0) - height) / 2,
            width, height)
    }

    public init(
        width: Double, height: Double, labels: [HitAction: String], expansion: [HitAction: Double],
        hasSendOptions: Bool = false
    ) {
        let inset = WorkspaceStyle.contentInset(for: width)
        let contentWidth = max(0, width - inset * 2)
        let optionsWidth = hasSendOptions ? min(UISpacing.lg.points, contentWidth / 6) : 0
        let controlWidth = contentWidth - optionsWidth
        let density = WorkspaceStyle.spacingDensity(for: width)
        let gap = min(UISpacing.sm.points(in: density), UISpacing.sm.points, controlWidth / 12)
        let side = min(ComposerContentLayout.Metrics.toolbarSide, (controlWidth - gap * 4) / 5)
        let y = ComposerContentLayout.toolbarTop(height: height) + (ComposerContentLayout.Metrics.toolbarSide - side) / 2
        let available = max(0, controlWidth - side * 5 - gap * 4)
        let desired = Self.actions.map { action -> Double in
            guard action != .send else { return 0 }
            let progress = min(1, max(0, expansion[action] ?? 0))
            return min(164, Double((labels[action] ?? "").count) * 6.5 + 12) * progress
        }
        let total = desired.reduce(0, +), factor = total > 0 ? min(1, available / total) : 1
        let widths = desired.map { side + $0 * factor }
        var items: [Item] = [], x = inset
        for i in 0..<3 {
            let action = Self.actions[i]
            items.append(
                Item(
                    action: action, rect: Rect(x, y, widths[i], side), label: labels[action] ?? "",
                    expansion: expansion[action] ?? 0))
            x += widths[i] + gap
        }
        let sendX = width - inset - side
        items.append(
            Item(
                action: .model, rect: Rect(sendX - optionsWidth - gap - widths[3], y, widths[3], side),
                label: labels[.model] ?? "", expansion: expansion[.model] ?? 0))
        items.append(Item(action: .send, rect: Rect(sendX, y, side, side), label: "", expansion: 0))
        self.items = items
        sendOptionsRect = hasSendOptions ? Rect(sendX - optionsWidth, y, optionsWidth, side) : nil
    }

    public static func eased(_ progress: Double) -> Double {
        let t = min(1, max(0, progress))
        return 1 - pow(1 - t, 3)
    }
}
