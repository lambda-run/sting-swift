import OneShotUI
import Foundation

public struct ConnectionFormLayout: Sendable {
    public enum Field: CaseIterable, Sendable { case connection, format, endpoint, key, model }
    public let width: Double
    public let account: Bool
    public var fields: [Field] {
        account ? [.connection, .model] : [.connection, .format, .endpoint, .key, .model]
    }
    public var actionsY: Double { account ? 257 : 421 }
    public var load: Rect { Rect(146, actionsY, 135, 36) }
    public var cancel: Rect { Rect(293, actionsY, max(0, width - 488), 36) }
    public var use: Rect { Rect(width - 182, actionsY, 158, 36) }
    public init(width: Double, account: Bool) {
        self.width = width
        self.account = account
    }
    public func field(_ field: Field) -> Rect? {
        guard let index = fields.firstIndex(of: field) else { return nil }
        return Rect(146, 153 + Double(index) * 52, max(0, width - 170), 36)
    }
    public func editor(_ field: Field) -> Rect? {
        guard let rect = self.field(field) else { return nil }
        return Rect(
            rect.x + 12, rect.y + 7, max(0, rect.width - 24 - (field == .model ? 28 : 0)), 22)
    }
    public var modelMenu: Rect {
        let rect = field(.model)!
        return Rect(rect.x + rect.width - 38, rect.y, 38, rect.height)
    }
    public func feedback(height: Double) -> Rect {
        Rect(24, actionsY + 53, width - 48, max(72, min(128, height - actionsY - 77)))
    }
}

public struct VMProviderCardLayout: Sendable {
    public static let height = 176.0
    public static let spacing = 12.0

    public let bounds: Rect
    public let title: Rect
    public let site: Rect
    public let keyHelp: Rect
    public let field: Rect
    public let editor: Rect
    public let save: Rect
    public let remove: Rect
    public let feedback: Rect

    public init(x: Double, y: Double, width: Double) {
        bounds = Rect(x, y, width, Self.height)
        let inner = max(0, width - 32), left = x + 16
        let helpWidth = min(128, inner * 0.47)
        let actionWidth = min(116, max(0, (inner - 8) / 2))
        title = Rect(left, y + 14, max(0, inner - helpWidth - 8), 20)
        site = Rect(left, y + 38, inner, 15)
        keyHelp = Rect(left + inner - helpWidth, y + 12, helpWidth, 30)
        field = Rect(left, y + 60, inner, 36)
        editor = Rect(left + 12, y + 67, max(0, inner - 24), 22)
        save = Rect(left + inner - actionWidth, y + 106, actionWidth, 32)
        remove = Rect(left, y + 106, actionWidth, 32)
        feedback = Rect(left, y + 141, inner, 32)
    }
}
