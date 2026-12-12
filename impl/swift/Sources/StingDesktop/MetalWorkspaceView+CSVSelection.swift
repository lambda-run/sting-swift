import AppKit
import Carbon.HIToolbox
import StingAppKit
import StingProtocol
import StingRender

struct CSVColumnDrag {
    let divider: CSVColumnDivider
    let startX: Double

    func width(at x: Double) -> Double { divider.resizedWidth(by: x - startX) }
    func guide(at x: Double) -> Double { divider.x + width(at: x) - divider.width }
}

extension NSEvent {
    var csvArrow: (dx: Int, dy: Int)? {
        guard modifierFlags.intersection([.control, .command, .option]).isEmpty else { return nil }
        switch Int(keyCode) {
        case kVK_LeftArrow: return (-1, 0)
        case kVK_RightArrow: return (1, 0)
        case kVK_DownArrow: return (0, 1)
        case kVK_UpArrow: return (0, -1)
        default: return nil
        }
    }
}

struct WorkspaceCSVTable {
    let tab: String
    let paneID: String
    let node: ResourceNode
    let viewport: CSVViewport
    let inline: Bool
}

extension MetalWorkspaceView {
    func activeCSV(in paneID: String? = nil, at point: CGPoint? = nil, owner: String? = nil) -> WorkspaceCSVTable? {
        guard let pane = canvas.panes.leaves.first(where: { $0.id == (paneID ?? canvas.activePane) }),
            pane.content == .resource, canvas.editing[pane.id] == nil, let tab = pane.activeTabID
        else { return nil }
        let notebook = canvas.notebook(for: pane)
        for viewport in (renderer.frame.csvViewports ?? []).reversed() {
            guard let value = viewport.owner, let target = PaneControlTarget.decode(value), target.paneID == pane.id,
                owner == nil || owner == value, point.map({ viewport.rect.contains($0.x, $0.y) }) ?? true else { continue }
            if let node = notebook?.csvAttachments[target.itemID] {
                let key = PaneControlTarget(tab, target.itemID).encoded
                guard point != nil || owner != nil || focusedInlineCSV == key else { continue }
                return WorkspaceCSVTable(tab: key, paneID: pane.id, node: node.withFullPreviewText(canvas.fullPreviewText[node.id]),
                    viewport: viewport, inline: true)
            }
            if target.itemID == pane.resourceID, let node = store.index.node(target.itemID),
                (pane.view == .automatic ? ResourceViewKind.preferred(for: node) : pane.view) == .csv {
                return WorkspaceCSVTable(tab: tab, paneID: pane.id, node: node.withFullPreviewText(canvas.fullPreviewText[node.id]),
                    viewport: viewport, inline: false)
            }
        }
        return nil
    }

    func setCSVScroll(_ table: WorkspaceCSVTable, x: Double, y: Double) {
        canvas.csvHorizontalScroll[table.tab] = x
        if table.inline { canvas.csvInlineScroll[table.tab] = y }
        else {
            canvas.paneScroll[table.paneID] = y
            canvas.panes = canvas.panes.updating(table.paneID) { $0.saveScroll(y) }
        }
    }

    func navigateCSV(_ event: NSEvent) -> Bool {
        guard let arrow = event.csvArrow, canvas.contentActionFocus == nil, let table = activeCSV() else { return false }
        let next = table.viewport.moving(canvas.csvSelections[table.tab], dx: arrow.dx, dy: arrow.dy,
            extend: event.modifierFlags.contains(.shift))
        canvas.csvSelections[table.tab] = next.selection
        setCSVScroll(table, x: next.x, y: next.y)
        return true
    }

    func showCSVColumnMenu(_ hit: HitRegion) {
        guard let target = CSVColumnControl.decode(hit.value),
            let owner = PaneControlTarget.decode(target.owner),
            let table = activeCSV(in: owner.paneID, owner: target.owner),
            let columnTitle = table.node.csvColumnTitle(column: target.column),
            let current = renderer.frame.hits.first(where: { $0.action == hit.action && $0.value == hit.value })
        else { return }
        canvas.activePane = owner.paneID
        if table.inline { focusedInlineCSV = table.tab }
        else {
            lastPreviewedResourceID = owner.itemID
            store.selectedID = owner.itemID
        }
        actionMenu.showCSVColumn(
            column: target.column, title: columnTitle, options: canvas.csvOptions[table.tab] ?? .init(),
            at: current.rect, in: self
        ) { [weak self] options in
            guard let self, activeCSV(in: owner.paneID, owner: target.owner)?.tab == table.tab else { return }
            canvas.csvOptions[table.tab] = options.isEmpty ? nil : options
            canvas.csvSelections[table.tab] = nil
            setCSVScroll(table, x: canvas.csvHorizontalScroll[table.tab] ?? 0, y: 0)
            needsDisplay = true
        }
    }

    func beginCSVSelection(at point: CGPoint, clickCount: Int, extend: Bool, toggle: Bool) -> Bool {
        guard let table = activeCSV(at: point) else { return false }
        focusedInlineCSV = table.inline ? table.tab : nil
        textSelection.clear()
        if !toggle, let column = table.viewport.columnSelection(atX: point.x, y: point.y, clickCount: clickCount) {
            canvas.csvSelections[table.tab] = column
            return true
        }
        guard let cell = table.viewport.cell(atX: point.x, y: point.y) else {
            canvas.csvSelections[table.tab] = nil
            return true
        }
        canvas.csvSelections[table.tab] = CSVSelection.clicking(cell, current: canvas.csvSelections[table.tab],
            toggle: toggle, extend: extend)
        csvDragTab = toggle ? nil : table.tab
        return true
    }

    func dragCSVSelection(to point: CGPoint) {
        guard let table = activeCSV(), table.tab == csvDragTab,
            let cell = table.viewport.cell(atX: point.x, y: point.y, clamping: true)
        else { return }
        canvas.csvSelections[table.tab]?.focus = cell
        canvas.csvSelections[table.tab]?.isAdjusting = true
        needsDisplay = true
    }

    func beginCSVResize(at point: CGPoint, clickCount: Int) -> Bool {
        guard let table = activeCSV(at: point),
            let divider = table.viewport.columnDivider(atX: point.x, y: point.y)
        else { return false }
        focusedInlineCSV = table.inline ? table.tab : nil
        if clickCount >= 2 {
            if let width = table.node.csvAutoFitWidth(column: divider.column) {
                canvas.csvColumnWidths[table.tab, default: [:]][divider.column] = width
            }
        } else {
            csvResize = (table.tab, CSVColumnDrag(divider: divider, startX: point.x))
            canvas.csvResizeGuide = (table.tab, divider.x)
        }
        needsDisplay = true
        return true
    }

    func finishCSVResize(at x: Double?) {
        if let x, let resize = csvResize, let table = activeCSV(), table.tab == resize.tab,
            x != resize.drag.startX
        {
            canvas.csvColumnWidths[resize.tab, default: [:]][resize.drag.divider.column] = resize
                .drag.width(at: x)
        }
        csvResize = nil
        canvas.csvResizeGuide = nil
        needsDisplay = true
    }
}

extension ResourceNode {
    func csvColumnTitle(column: Int) -> String? {
        guard case .textFile(_, let source) = content else { return nil }
        return CSVPreview.columnTitle(source, partial: textPreviewTruncated == true, id: id, column: column)
    }

    func csvAutoFitWidth(column: Int) -> Double? {
        guard case .textFile(_, let source) = content else { return nil }
        return CSVPreview.autoFitWidth(
            source, partial: textPreviewTruncated == true, id: id, column: column)
    }
}

extension WorkspaceStore {
    func copyCSV(
        _ selection: CSVSelection, from node: ResourceNode, options: CSVTableOptions = .init(),
        write: ((String) -> Void)? = nil
    ) {
        guard case .textFile(_, let source) = node.content else { return }
        guard
            let text = CSVPreview.copiedText(
                source, partial: node.textPreviewTruncated == true, id: node.id,
                selection: selection, options: options)
        else {
            error = "Couldn’t copy this CSV selection. Select a smaller range and try again."
            return
        }
        if let write {
            write(text)
        } else {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }
}
