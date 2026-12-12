import OneShotUI
import Foundation

/// One grouped list geometry serves drawing, filtering, scroll clamping and
/// keyboard reveal. Definitions remain the feature-owned source of truth.
public struct SettingsListLayout: Sendable {
    public static let topInset = 6.0
    public static let headerHeight = 32.0
    public static let rowStride = 50.0
    public static let controlHeight = 36.0
    public struct Row: Sendable {
        public let definition: AnySettingDefinition
        public let rect: Rect
    }
    public struct Header: Sendable {
        public let group: SettingGroup
        public let rect: Rect
    }
    public let viewport: Rect
    public let contentHeight: Double
    public let offset: Double
    public let rows: [Row]
    public let headers: [Header]
    public var maximumOffset: Double { max(0, contentHeight - viewport.height) }

    public init(
        definitions: [AnySettingDefinition], viewport: Rect, offset: Double = 0,
        showsHeaders: Bool = true
    ) {
        self.viewport = viewport
        var seen = Set<SettingGroup>()
        let groups = definitions.map(\.group).filter { seen.insert($0).inserted }
        contentHeight =
            Self.topInset + (showsHeaders ? Double(groups.count) * Self.headerHeight : 0) + Double(
                definitions.count) * Self.rowStride
        let bounded = min(
            max(0, contentHeight - viewport.height), max(0, offset.isFinite ? offset : 0))
        self.offset = bounded
        var rows: [Row] = [], headers: [Header] = [], y = viewport.y + Self.topInset - bounded
        for group in groups {
            if showsHeaders {
                headers.append(
                    Header(
                        group: group, rect: Rect(viewport.x, y, viewport.width, Self.headerHeight)))
                y += Self.headerHeight
            }
            for definition in definitions where definition.group == group {
                rows.append(
                    Row(
                        definition: definition,
                        rect: Rect(viewport.x, y, viewport.width, Self.controlHeight)))
                y += Self.rowStride
            }
        }
        self.rows = rows
        self.headers = headers
    }
    public func contains(_ row: Row) -> Bool {
        row.rect.y >= viewport.y && row.rect.y + row.rect.height <= viewport.y + viewport.height
    }
    public func offset(revealing id: SettingID) -> Double {
        guard let row = rows.first(where: { $0.definition.id == id }) else { return offset }
        let change =
            row.rect.y < viewport.y
            ? row.rect.y - viewport.y
            : max(0, row.rect.y + row.rect.height - viewport.y - viewport.height)
        return min(maximumOffset, max(0, offset + change))
    }
}
