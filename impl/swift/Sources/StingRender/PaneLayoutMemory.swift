import Foundation
import StingProtocol

/// Layout preferences contain pane identities and geometry, never editor drafts.
public struct PaneLayoutMemory: Codable, Equatable, Sendable {
    public static let maximumPanes = 64
    public var panes: PaneTree
    public var activePane: String
    public var hiddenInspectors: [PaneAttachment]
    public var hiddenNavigation: [PaneAttachment]
    public var inputHeights: [String: Double]

    public init(state: CanvasState, inputHeights: [String: Double] = [:]) {
        panes = state.panes
        activePane = state.activePane
        hiddenInspectors = state.hiddenInspectors
        hiddenNavigation = state.hiddenNavigation
        self.inputHeights = inputHeights
    }

    public func restore(into state: inout CanvasState) {
        state.panes = panes
        state.activePane =
            panes.leaves.contains { $0.id == activePane }
            ? activePane : panes.leaves.first?.id ?? ""
        state.hiddenInspectors = hiddenInspectors
        state.hiddenNavigation = hiddenNavigation
    }

    public func validate() throws {
        let all = panes.leaves + hiddenInspectors.map(\.pane) + hiddenNavigation.map(\.pane)
        guard all.count <= Self.maximumPanes, Set(all.map(\.id)).count == all.count,
            all.allSatisfy({ !$0.id.isEmpty }),
            hiddenInspectors.allSatisfy({ $0.pane.content == .inspector }),
            hiddenNavigation.allSatisfy({ $0.pane.content == .navigation }),
            inputHeights.values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 10000 })
        else {
            throw WorkspaceError.invalid("Invalid saved pane layout")
        }
        let tabs = all.flatMap(\.tabs)
        guard tabs.count <= 4096, Set(tabs.map(\.id)).count == tabs.count,
            all.allSatisfy({ $0.tabs.count <= 128 && $0.tabs.filter(\.isPreview).count <= 1 }),
            tabs.allSatisfy({ !$0.id.isEmpty && $0.scroll.isFinite && $0.scroll >= 0 })
        else {
            throw WorkspaceError.invalid("Invalid saved tabs")
        }
        func check(_ tree: PaneTree, depth: Int) throws {
            guard depth <= 32 else {
                throw WorkspaceError.invalid("Saved pane layout is too deeply nested")
            }
            if case .split(_, let ratio, let a, let b) = tree {
                guard ratio.isFinite, (0...1).contains(ratio), !a.leaves.isEmpty, !b.leaves.isEmpty
                else {
                    throw WorkspaceError.invalid("Invalid saved pane split")
                }
                try check(a, depth: depth + 1)
                try check(b, depth: depth + 1)
            }
        }
        try check(panes, depth: 0)
    }
}
