import AppKit
import StingProtocol
import StingRender

struct SourceJumpLocation: Equatable {
    let paneID: String
    let resourceID: String
    let position: DocumentTextPosition

    @MainActor init(_ editor: DocumentEditor) {
        self.init(paneID: editor.paneID, resourceID: editor.document.resourceID, position: editor.sourcePosition)
    }

    init(paneID: String, resourceID: String, position: DocumentTextPosition) {
        self.paneID = paneID
        self.resourceID = resourceID
        self.position = position
    }
}

extension MetalWorkspaceView {
    func performNavigationShortcut(_ shortcut: NavigationShortcut, count: Int = 1, explicitCount: Bool = false) {
        switch shortcut {
        case .paneLeft: focusPaneNeighbor(.left, count: count)
        case .paneDown: focusPaneNeighbor(.down, count: count)
        case .paneUp: focusPaneNeighbor(.up, count: count)
        case .paneRight: focusPaneNeighbor(.right, count: count)
        case .paneNext, .panePrevious:
            let panes = canvas.panes.leaves
            guard !panes.isEmpty else { return }
            let current = panes.firstIndex { $0.id == canvas.activePane }
            let direction = shortcut == .paneNext ? 1 : -1
            let index = explicitCount ? count - 1 : ((current ?? (direction > 0 ? -1 : 0)) + direction + panes.count) % panes.count
            guard panes.indices.contains(index) else { return }
            focusRegisteredPane(panes[index].id)
        case .paneLast:
            if let id = canvas.paneFocusHistory.first(where: { id in canvas.panes.leaves.contains { $0.id == id } }) {
                focusRegisteredPane(id)
            }
        case .paneZoom:
            canvas.togglePaneZoom()
            needsDisplay = true
        case .alternateBuffer:
            guard let pane = canvas.panes.leaves.first(where: { $0.id == canvas.activePane }),
                let id = pane.alternateTabID else { return }
            changeTab(PaneControlTarget(pane.id, id))
        case .halfPageDown: moveViewport(halfPages: count)
        case .halfPageUp: moveViewport(halfPages: -count)
        case .center: moveViewport(halfPages: 0)
        case .jumpBack: navigateSourceHistory(backward: true, count: count)
        case .jumpForward: navigateSourceHistory(backward: false, count: count)
        }
    }

    private func focusPaneNeighbor(_ direction: PaneMoveCommand, count: Int) {
        let workspace = workspaceRect()
        var destination = canvas.activePane
        for _ in 0..<count {
            guard let neighbor = canvas.panes.neighbor(of: destination, toward: direction, in: workspace) else { break }
            destination = neighbor
        }
        focusRegisteredPane(destination)
    }

    private func focusRegisteredPane(_ id: String) {
        guard id != canvas.activePane, let pane = canvas.panes.leaves.first(where: { $0.id == id }) else { return }
        resetNavigationKeys()
        canvas.activePane = id
        canvas.contentActionFocus = nil
        previewPolicy.navigate(to: pane.resourceID)
        if pane.content == .resource {
            lastResourcePaneID = id
            lastPreviewedResourceID = pane.resourceID
        }
        if store.activeWindowRouteID == routingIdentity { store.selectedID = pane.resourceID }
        window?.makeFirstResponder(self)
        rememberPaneLayout()
        needsDisplay = true
    }

    private func moveViewport(halfPages: Int) {
        if moveSourceLine(halfPages: halfPages, center: halfPages == 0)
            || moveTranscript(halfPages: halfPages, center: halfPages == 0) { return }
        let viewport = treeFrame()
        let originalScroll = treeScroll
        if halfPages != 0 {
            let height = viewport.height > 0 ? viewport.height : bounds.height
            moveSelection(max(1, Int(height / WorkspaceStyle.rowHeight / 2)) * halfPages)
        }
        guard viewport.height > 0, treeNavigationPane?.id == canvas.activePane else { return }
        let projection = treeProjection()
        guard let id = store.selectedID, let row = projection.rowIndices[id] else { return }
        let proposedScroll = halfPages == 0 ? treeScroll : originalScroll + viewport.height / 2 * Double(halfPages)
        let layout = TreeRowsLayout(projection: projection, index: store.index, selectedID: id,
            in: viewport, scroll: proposedScroll, numbered: canvas.workspaceLineNumbers != .off)
        if halfPages == 0 {
            treeScroll = max(0, min(layout.contentHeight - viewport.height,
                layout.offset(row) + layout.row(row).height / 2 - viewport.height / 2))
        } else { treeScroll = layout.revealing(row) }
        needsDisplay = true
    }

    func recordSourceJump(from origin: SourceJumpLocation, to destination: SourceJumpLocation) {
        guard origin != destination else { return }
        if sourceJumpsBack.last != origin { sourceJumpsBack.append(origin) }
        if sourceJumpsBack.count > 100 { sourceJumpsBack.removeFirst() }
        sourceJumpsForward.removeAll()
    }

    func jumpToDefinition(_ url: URL, position: DocumentTextPosition, from editor: DocumentEditor) {
        let origin = SourceJumpLocation(editor)
        Task { [weak self, weak editor] in
            guard let self else { return }
            do {
                guard let id = try await store.linkFilesForOpening([url]).first,
                    let editor, activeDocumentEditor === editor else { return }
                let target = SourceJumpLocation(paneID: origin.paneID, resourceID: id, position: position)
                await openSourceJump(target, from: editor, inNormalMode: canvas.normalMode) { [weak self] destination in
                    self?.recordSourceJump(from: origin, to: destination)
                }
            } catch { store.error = error.localizedDescription }
        }
    }

    private func navigateSourceHistory(backward: Bool, count: Int) {
        guard let editor = activeDocumentEditor else { return }
        Task { [weak self, weak editor] in
            guard let self, let editor, activeDocumentEditor === editor else { return }
            let origin = SourceJumpLocation(editor)
            let history = backward ? sourceJumpsBack : sourceJumpsForward
            guard !history.isEmpty else { return }
            let index = max(0, history.count - count)
            await openSourceJump(history[index], from: editor, inNormalMode: canvas.normalMode) { [weak self] _ in
                guard let self else { return }
                let steps = [origin] + history.dropFirst(index + 1).reversed()
                if backward {
                    sourceJumpsBack = Array(history.prefix(index))
                    sourceJumpsForward.append(contentsOf: steps)
                } else {
                    sourceJumpsForward = Array(history.prefix(index))
                    sourceJumpsBack.append(contentsOf: steps)
                }
            }
        }
    }

    private func openSourceJump(_ target: SourceJumpLocation, from editor: DocumentEditor, inNormalMode: Bool,
        didOpen: @escaping (SourceJumpLocation) -> Void) async {
        let pane = canvas.panes.leaves.first { $0.id == target.paneID }?.id ?? editor.paneID
        if pane == editor.paneID, target.resourceID == editor.document.resourceID {
            editor.placeSelection(focus: target.position, anchor: nil)
            didOpen(SourceJumpLocation(editor))
            return
        }
        let sourcePane = editor.paneID
        let sourceTab = canvas.panes.leaves.first { $0.id == sourcePane }?.activeTabID
        do {
            guard let document = try await store.openDocument(target.resourceID), activeDocumentEditor === editor else { return }
            let open = { [weak self] in
                guard let self, canvas.activePane == sourcePane,
                    canvas.panes.leaves.first(where: { $0.id == sourcePane })?.activeTabID == sourceTab,
                    canvas.panes.leaves.contains(where: { $0.id == pane }) else { return }
                let previous = canvas.panes
                canvas.panes = canvas.panes.opening(pane, resource: target.resourceID)
                do {
                    try installDocumentEditor(document, paneID: pane)
                    if let installed = documentEditor {
                        installed.placeSelection(focus: target.position, anchor: nil)
                        if inNormalMode { installed.beginNormalMode() }
                        didOpen(SourceJumpLocation(installed))
                        rememberPaneLayout()
                    }
                } catch {
                    canvas.panes = previous
                    store.error = error.localizedDescription
                }
            }
            if preparePaneTransition(sourcePane, onReady: open) { open() }
        } catch { store.error = error.localizedDescription }
    }
}
