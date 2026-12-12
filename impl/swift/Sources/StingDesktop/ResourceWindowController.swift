import StingAppKit
import AppKit
import StingProtocol
import StingRender

@MainActor
final class ResourceWindowController: SurfaceWindowController {
    private let store: WorkspaceStore
    private let resourceID: String
    private var offset = 0.0
    private var horizontalOffset = 0.0
    private var csvViewport: CSVViewport?
    private var csvSelection: CSVSelection?
    private var csvDragging = false
    private var csvColumnWidths: [Int: Double] = [:]
    private var csvOptions = CSVTableOptions()
    private var csvSource = false
    private var csvColumnDrag: CSVColumnDrag?
    private var csvResizeGuide: Double?
    private let copyText: ((String) -> Void)?
    private var focusedControl: String?
    private var selectedView: ResourceViewKind = .automatic
    private let markupPopover = MarkupPreviewPopover()
    private let fullTextPreviews = FullTextPreviews()
    init(
        store: WorkspaceStore, id: String, copyText: ((String) -> Void)? = nil,
        openLink: ((URL) -> Void)? = nil, documentLoader: DocumentPreviewController.Loader? = nil,
        view: ResourceViewKind = .automatic
    ) throws {
        self.store = store
        self.copyText = copyText
        resourceID = id
        selectedView = view
        try super.init(
            title: store.snapshot.node(id)?.title ?? "Resource", width: 760, height: 600,
            copyText: copyText, openLink: openLink, documentLoader: documentLoader)
        surface.keyAction = { [weak self] event in self?.navigate(event) ?? false }
        surface.wheelEventAction = { [weak self] event, point in
            self?.scrollCSV(event, at: point) ?? false
        }
        surface.contextMenuAction = { [weak self] point in
            guard let self, let hit = surface.displayedHit(at: point), hit.action == .csvColumnMenu else { return false }
            showCSVColumnMenu(hit)
            return true
        }
        surface.mouseAction = { [weak self] event, hit in
            guard hit?.action != .csvColumnMenu else { return false }
            return self?.beginCSVSelection(event) ?? false
        }
        surface.pointerDragged = { [weak self] point in self?.dragCSVSelection(to: point) }
        surface.pointerEnded = { [weak self] point in
            if self?.csvColumnDrag != nil {
                self?.finishCSVResize(at: point.x)
                return
            }
            self?.dragCSVSelection(to: point)
            self?.csvDragging = false
            self?.csvSelection?.isAdjusting = false
        }
        surface.selectAllAction = { [weak self] in self?.selectAllCSV() }
        surface.keyEquivalentAction = { [weak self] event in self?.csvShortcut(event) ?? false }
        store.observe(self) { [weak self] in self?.invalidate() }
        if view == .automatic, let node = store.index.node(id), ResourceViewKind.preferred(for: node) == .automatic {
            Task { await store.discover(id, reportError: false) }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func render(_ list: inout DisplayList, width: Double, height: Double) {
        csvViewport = nil
        let resource = store.index.node(resourceID)
        fullTextPreviews.update(
            resource.map { [($0, selectedView)] } ?? [], store: store
        ) { [weak self] in self?.invalidate() }
        guard let node = resource?.withFullPreviewText(fullTextPreviews.text[resourceID]) else {
            UIControls.emptyState(
                "Resource unavailable", detail: "This resource is no longer in the workspace.",
                icon: .artifact,
                in: Rect(0, 44, width, max(0, height - 44)), into: &list)
            return
        }
        let preferred = ResourceViewKind.preferred(for: node)
        let kind = selectedView == .automatic ? preferred : selectedView
        let showsCSVTable = kind == .text && (preferred == .csv || csvSource)
        let viewAction: HitAction = showsCSVTable ? .resourceCSVTable : .resourceText
        let svg =
            node.filePath.map { URL(fileURLWithPath: $0).pathExtension.lowercased() == "svg" }
            == true
        let owner = PaneControlTarget("detached", resourceID).encoded
        if let format = node.markupFormat {
            let close = SurfaceChrome.closeTarget(width: width)
            let target = Rect(close.x - close.width, close.y, close.width, close.height)
            format.drawPreviewButton(in: target, owner: PaneControlTarget("detached", resourceID),
                rendered: format.isRendered(in: selectedView), into: &list)
        }
        RendererRegistry().draw(
            node, snapshot: store.snapshot, in: Rect(0, 44, width, height - 44), scroll: offset,
            view: selectedView,
            previewError: store.previewFailures[resourceID],
            previewLoading: store.previewLoading.contains(resourceID) || fullTextPreviews.loading.contains(resourceID),
            owner: kind == .chart || kind == .csv || svg || showsCSVTable ? owner : nil,
            preparedDocuments: surface.preparedDocuments,
            defersDocumentPreparation: true,
            sourceSyntax: fullTextPreviews.syntax[resourceID],
            contentFocused: focusedControl == viewAction.rawValue + "|" + owner,
            horizontalScroll: horizontalOffset,
            csvSelection: csvSelection,
            csvColumnWidths: csvColumnWidths,
            csvResizeGuide: csvResizeGuide,
            csvOptions: csvOptions,
            csvSource: csvSource,
            into: &list)
        csvViewport = list.csvViewports?.last
        for hit in list.hits
        where UIDocumentControls.isNavigable(hit) && identity(hit) == focusedControl {
            UIDocumentControls.focus(hit, among: list.hits, into: &list)
        }
    }
    override func handle(_ hit: HitRegion) {
        if hit.action == .csvColumnMenu {
            showCSVColumnMenu(hit)
            return
        }
        if hit.action == .markupPreview, window?.isVisible == true,
            let node = store.index.node(resourceID), let format = node.markupFormat {
            if format == .markdown {
                selectedView = format.isRendered(in: selectedView) ? .text : .markdown
                focusedControl = nil
                offset = 0
                invalidate()
            } else {
                do { try markupPopover.present(format, node: node, draft: nil, at: hit.rect, in: surface) }
                catch { store.error = error.localizedDescription }
            }
            return
        }
        if hit.action == .resourceText || hit.action == .resourceCSVTable {
            guard window?.isVisible == true,
                hit.value == PaneControlTarget("detached", resourceID).encoded,
                let node = store.snapshot.node(resourceID)
            else { return }
            var current = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
            render(&current, width: current.width, height: current.height)
            guard
                current.hits.contains(where: { $0.action == hit.action && $0.value == hit.value }
                )
            else { return }
            let preferred = ResourceViewKind.preferred(for: node)
            if (selectedView == .automatic ? preferred : selectedView) == .csv {
                csvSource = true
            }
            selectedView = hit.action == .resourceCSVTable ? .csv : .text
            csvSelection = nil
            csvDragging = false
            csvColumnDrag = nil
            csvResizeGuide = nil
            offset = 0
            horizontalOffset = 0
            focusedControl = nil
            if hit.action == .resourceText,
                node.filePath.map({ URL(fileURLWithPath: $0).pathExtension.lowercased() == "svg" })
                == true
            {
                Task {
                    await store.discover(resourceID, reportError: false)
                    invalidate()
                }
            }
            invalidate()
            return
        }
        if hit.action == .openMedia {
            surface.perform(hit)
        }
    }
    private func showCSVColumnMenu(_ hit: HitRegion) {
        guard let control = CSVColumnControl.decode(hit.value), control.owner == csvViewport?.owner,
            let node = store.index.node(resourceID)?.withFullPreviewText(fullTextPreviews.text[resourceID]),
            let title = node.csvColumnTitle(column: control.column)
        else { return }
        surface.actionMenu.showCSVColumn(column: control.column, title: title, options: csvOptions, at: hit.rect, in: surface) {
            [weak self] options in
            guard let self, csvViewport != nil else { return }
            csvOptions = options
            csvSelection = nil
            csvDragging = false
            offset = 0
            surface.needsDisplay = true
        }
    }

    private func beginCSVSelection(_ event: NSEvent) -> Bool {
        guard event.buttonNumber == 0, let csvViewport else { return false }
        let point = surface.convert(event.locationInWindow, from: nil)
        csvDragging = false
        let toggle = event.modifierFlags.contains(.control)
        if !toggle, let divider = csvViewport.columnDivider(atX: point.x, y: point.y) {
            window?.makeFirstResponder(surface)
            if event.clickCount >= 2 {
                let node = store.index.node(resourceID)?.withFullPreviewText(fullTextPreviews.text[resourceID])
                if let width = node?.csvAutoFitWidth(column: divider.column) { csvColumnWidths[divider.column] = width }
            } else {
                csvColumnDrag = CSVColumnDrag(divider: divider, startX: point.x)
                csvResizeGuide = divider.x
            }
            surface.needsDisplay = true
            return true
        }
        guard let cell = csvViewport.cell(atX: point.x, y: point.y) else {
            csvSelection = nil
            return false
        }
        window?.makeFirstResponder(surface)
        focusedControl = nil
        if !toggle, let column = csvViewport.columnSelection(atX: point.x, y: point.y, clickCount: event.clickCount) {
            csvSelection = column
            surface.needsDisplay = true
            return true
        }
        csvSelection = CSVSelection.clicking(cell, current: csvSelection, toggle: toggle, extend: event.modifierFlags.contains(.shift))
        csvDragging = !toggle
        surface.needsDisplay = true
        return true
    }

    private func dragCSVSelection(to point: CGPoint) {
        if let csvColumnDrag {
            csvResizeGuide = csvColumnDrag.guide(at: point.x)
            surface.needsDisplay = true
            return
        }
        guard csvDragging, let cell = csvViewport?.cell(atX: point.x, y: point.y, clamping: true) else { return }
        csvSelection?.focus = cell
        csvSelection?.isAdjusting = true
        surface.needsDisplay = true
    }

    private func finishCSVResize(at x: Double?) {
        if let x, let drag = csvColumnDrag, x != drag.startX {
            csvColumnWidths[drag.divider.column] = drag.width(at: x)
        }
        csvColumnDrag = nil
        csvResizeGuide = nil
        surface.needsDisplay = true
    }

    private func selectAllCSV() {
        guard let csvViewport else { return }
        csvSelection = csvViewport.allCells
        surface.needsDisplay = true
    }

    private func csvShortcut(_ event: NSEvent) -> Bool {
        guard csvViewport != nil,
            event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
        else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": selectAllCSV()
        case "c":
            if let selection = csvSelection, let node = store.index.node(resourceID) {
                store.copyCSV(selection, from: node.withFullPreviewText(fullTextPreviews.text[resourceID]),
                    options: csvOptions, write: copyText)
            }
        default: return false
        }
        return true
    }

    private func scrollCSV(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard let viewport = csvViewport else { return false }
        let dx = Double(event.scrollingDeltaX), dy = Double(event.scrollingDeltaY)
        guard viewport.rect.contains(point.x, point.y), dx != 0 || dy != 0 else { return true }
        let sideways = event.modifierFlags.contains(.shift)
        let scale = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
        let next = viewport.scrolled(
            x: horizontalOffset, y: offset, dx: -(sideways && dx == 0 ? dy : dx) * scale,
            dy: sideways ? 0 : -dy * scale)
        horizontalOffset = next.x
        offset = next.y
        surface.needsDisplay = true
        return true
    }
    private func navigate(_ event: NSEvent) -> Bool {
        if csvShortcut(event) { return true }
        if let arrow = event.csvArrow, let csvViewport, focusedControl == nil {
            let next = csvViewport.moving(csvSelection, dx: arrow.dx, dy: arrow.dy, extend: event.modifierFlags.contains(.shift))
            csvSelection = next.selection
            horizontalOffset = next.x
            offset = next.y
            surface.needsDisplay = true
            return true
        }
        if event.keyCode == 53, csvColumnDrag != nil {
            finishCSVResize(at: nil)
            return true
        }
        if event.keyCode == 53, csvSelection != nil, csvViewport != nil {
            csvSelection = nil
            csvDragging = false
            surface.needsDisplay = true
            return true
        }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return false
        }
        var list = DisplayList(width: surface.bounds.width, height: surface.bounds.height)
        render(&list, width: list.width, height: list.height)
        surface.prepareImagePreviews(&list)
        let actions = UIDocumentControls.navigation(
            list.hits.filter {
                [
                    .resourceText, .resourceCSVTable, .imageRetry, .mediaRetry, .playAudio, .audioPlayback, .playVideo,
                    .seekAudio,
                ].contains($0.action) || UIDocumentControls.isNavigable($0)
            })
        guard !actions.isEmpty else { return false }
        if event.keyCode == 48 {
            let current = actions.firstIndex { identity($0) == focusedControl }
            let step = event.modifierFlags.contains(.shift) ? -1 : 1
            let next =
                current.map { ($0 + step + actions.count) % actions.count }
                ?? (step > 0 ? 0 : actions.count - 1)
            focusedControl = identity(actions[next])
            surface.focusedImage = actions[next].value
            invalidate()
            return true
        }
        if event.keyCode == 53, focusedControl != nil {
            focusedControl = nil
            surface.focusedImage = nil
            invalidate()
            return true
        }
        if let action = actions.first(where: { identity($0) == focusedControl }) {
            if action.action == .seekAudio, [123, 124, 115, 119].contains(event.keyCode) {
                let parts = action.value.split(separator: "\n", maxSplits: 1)
                if parts.count == 2, let progress = Double(parts[0]) {
                    let next =
                        event.keyCode == 115
                        ? 0
                        : (event.keyCode == 119
                            ? 1 : min(1, max(0, progress + (event.keyCode == 124 ? 0.05 : -0.05))))
                    surface.perform(HitRegion(action.rect, .seekAudio, "\(next)\n\(parts[1])"))
                    invalidate()
                    return true
                }
            }
            if event.keyCode == 36 || event.keyCode == 49 {
                surface.perform(action)
                invalidate()
                return true
            }
        }
        return false
    }
    private func identity(_ hit: HitRegion) -> String {
        if let id = hit.keyboardID { return id }
        return hit.action.rawValue + "|"
            + (hit.action == .seekAudio
                ? String(hit.value.split(separator: "\n", maxSplits: 1).last ?? "") : hit.value)
    }
    override func scroll(_ delta: Double) { offset = max(0, offset + delta) }
}
