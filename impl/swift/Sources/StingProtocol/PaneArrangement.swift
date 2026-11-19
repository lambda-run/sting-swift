import Foundation

/// A bounded, portable request to change layout without modifying resources.
public struct PaneArrangement: Codable, Equatable, Sendable {
    public struct Change: Codable, Equatable, Sendable {
        public enum Operation: String, Codable, Sendable { case move, resize, show, hide }
        public enum Position: String, Codable, Sendable { case left, right, top, bottom, center }
        public enum Axis: String, Codable, Sendable { case horizontal, vertical }
        public var operation: Operation
        public var pane: String
        public var target: String?
        public var position: Position?
        public var axis: Axis?
        public var ratio: Double?
        public init(
            operation: Operation, pane: String, target: String? = nil,
            position: Position? = nil, axis: Axis? = nil, ratio: Double? = nil
        ) {
            self.operation = operation
            self.pane = pane
            self.target = target
            self.position = position
            self.axis = axis
            self.ratio = ratio
        }
    }
    public let changes: [Change]
    public init(changes: [Change]) { self.changes = changes }

    public static let spec = ActionSpec(
        name: BuiltinAction.uiArrange.rawValue,
        description: """
            Rearrange the desktop panes and remember the layout. changesJSON is a JSON array of 1-32 changes, applied together or not at all.
            Each change has operation and pane. Pane selectors: navigation (sidebar), tree, inspector, chat (current conversation), resource, active, or a known pane ID. Do not invent IDs.
            move: position is left/right/top/bottom/center; target is another pane selector or workspace (default, entire layout); ratio optionally sets the moved pane's share, 0.2-0.8 (default 0.5). Center swaps two panes and cannot target workspace.
            resize: axis is horizontal/vertical and ratio is the pane's share of its nearest split on that axis, 0.2-0.8.
            show/hide: pane must be navigation or inspector. Move and resize automatically reveal these panes if hidden.
            Example: [{"operation":"move","pane":"navigation","target":"workspace","position":"right","ratio":0.2},{"operation":"move","pane":"chat","target":"tree","position":"bottom"}]
            This does not move files or change resource contents. Success requires desktop acknowledgement.
            """, effect: .ui, fields: [ActionField.changesJSON.rawValue: .string])

    public static func parse(_ text: String) throws -> Self {
        guard text.utf8.count <= 65536 else {
            throw WorkspaceError.invalid("Pane arrangement is too large")
        }
        let value = Self(changes: try JSONDecoder().decode([Change].self, from: Data(text.utf8)))
        try value.validate()
        return value
    }

    public func validate() throws {
        guard (1...32).contains(changes.count) else {
            throw WorkspaceError.invalid("Provide 1-32 pane changes")
        }
        for change in changes {
            guard !change.pane.isEmpty, change.pane.count <= 256,
                change.target.map({ !$0.isEmpty && $0.count <= 256 }) ?? true,
                change.ratio.map({ $0.isFinite && (0.2...0.8).contains($0) }) ?? true
            else {
                throw WorkspaceError.invalid(
                    "Invalid pane selector or ratio; ratios must be 0.2-0.8")
            }
            switch change.operation {
            case .move:
                guard let position = change.position, change.axis == nil,
                    !(position == .center && (change.target == nil || change.target == "workspace"))
                else {
                    throw WorkspaceError.invalid(
                        "Move requires a position; center requires a target pane")
                }
            case .resize:
                guard change.axis != nil, change.ratio != nil, change.position == nil,
                    change.target == nil
                else {
                    throw WorkspaceError.invalid("Resize requires axis and ratio")
                }
            case .show, .hide:
                guard ["navigation", "sidebar", "inspector"].contains(change.pane),
                    change.target == nil, change.position == nil, change.axis == nil,
                    change.ratio == nil
                else {
                    throw WorkspaceError.invalid(
                        "Only navigation and inspector can be shown or hidden")
                }
            }
        }
    }
}
