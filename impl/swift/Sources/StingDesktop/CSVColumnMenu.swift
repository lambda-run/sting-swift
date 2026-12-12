import AppKit
import OneShotUI
import StingAppKit
import StingRender

@MainActor
extension DesktopActionMenu {
    private enum Choice: String {
        case sortAscending, sortDescending, restoreOrder, filter, clearFilter, clearAllFilters
    }

    func showCSVColumn(
        column: Int, title: String, options: CSVTableOptions, at anchor: Rect, in view: NSView,
        apply: @escaping (CSVTableOptions) -> Void
    ) {
        guard let window = view.window, window.isVisible else { return }
        var items: [UIMenuItem] = []
        func add(_ label: String, _ choice: Choice, enabled: Bool = true, checked: Bool? = nil) {
            items.append(.init(choice.rawValue, label, kind: checked.map(UIMenuItem.Kind.checkbox) ?? .action,
                               enabled: enabled, closeOnSelect: true))
        }

        let ascending = CSVTableOptions.Sort(column: column, direction: .ascending)
        let descending = CSVTableOptions.Sort(column: column, direction: .descending)
        let query = options.filters[column]
        add("Sort Ascending", .sortAscending, checked: options.sort == ascending)
        add("Sort Descending", .sortDescending, checked: options.sort == descending)
        add("Restore File Order", .restoreOrder, enabled: options.sort != nil)
        items.append(.init("before-filter", "", kind: .separator))
        add(query == nil ? "Filter by Text…" : "Edit Text Filter…", .filter)
        add("Clear Column Filter", .clearFilter, enabled: query != nil)
        add("Clear All Filters", .clearAllFilters, enabled: !options.filters.isEmpty)
        let point = CGPoint(x: anchor.x, y: anchor.y + anchor.height)
        show("Column actions", items: items, at: point, in: view) { [weak window] id in
            guard let window, let choice = Choice(rawValue: id) else { return }
            var next = options
            switch choice {
            case .sortAscending: next.sort = ascending
            case .sortDescending: next.sort = descending
            case .restoreOrder: next.sort = nil
            case .clearFilter: next.setFilter("", for: column)
            case .clearAllFilters: next.clearFilters()
            case .filter:
                Self.editFilter(title: title, query: query ?? "", in: window) { text in
                    var filtered = options
                    filtered.setFilter(text, for: column)
                    if filtered != options { apply(filtered) }
                }
                return
            }
            if next != options { apply(next) }
        }
    }

    private static func editFilter(
        title: String, query: String, in window: NSWindow, apply: @escaping (String) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = "Filter \(String(title.prefix(100)))"
        alert.informativeText = "Show rows where this column contains the text below."
        alert.addButton(withTitle: "Apply Filter")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = query
        field.placeholderString = "Contains text"
        field.setAccessibilityLabel("Contains text")
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.drawsBackground = true
        field.usesSingleLineMode = true
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { apply(field.stringValue) }
        }
    }
}
