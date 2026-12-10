import StingAppKit
import AppKit
import MetalKit
import StingRender
import StingProtocol
import StingRuntime
import StingProviders

extension MetalWorkspaceView {
    func workspaceRect(sidebarWidth: Double? = nil) -> Rect {
        layoutEngine.workspaceRect(
            width: bounds.width, height: bounds.height,
            sidebar: canvas.sidebar, sidebarWidth: sidebarWidth ?? canvas.sidebarWidth,
            paneGap: canvas.paneGap, outerPadding: canvas.outerPadding,
            sidebarPlacement: canvas.sidebarPlacement
        )
    }

    func sessionLayout(for pane: String, in frame: Rect) -> SessionLayout {
        SessionLayout(content: paneContent(frame), inputHeight: canvas.inputHeights[pane] ?? 0)
    }

    func dockedSessionLayout() -> (String, SessionLayout)? {
        guard let pane = sessionPaneID, floating?.isDocked == true,
            let frame = motion.current[pane], (canvas.inputHeights[pane] ?? 0) > 0
        else { return nil }
        return (pane, sessionLayout(for: pane, in: frame))
    }

    func paneContent(_ frame: Rect) -> Rect {
        let workspace = workspaceRect()
        let base = WorkspaceStyle.content(
            frame, gap: canvas.paneGap, workspace: workspace, edgeInsets: canvas.surfaceInsets)
        let target = canvas.panes.frames(in: workspace)
        guard
            let pane = canvas.panes.leaves.first(where: {
                motion.current[$0.id] == frame || target[$0.id] == frame
            })
        else { return base }
        return PaneTabsLayout(pane: pane, content: base, index: store.index).content
    }
    func sidebarResizeRect() -> Rect? {
        guard canvas.sidebar else { return nil }
        let rect = workspaceRect()
        return PaneHandles.sidebar(
            in: rect, paneGap: canvas.paneGap, placement: canvas.sidebarPlacement)
    }
    func paneDividers() -> [PaneDivider] {
        canvas.panes.dividers(in: workspaceRect())
    }
    func performPaneAction(_ action: CommandID) { paneAction(action) }
    func paneAction(_ action: CommandID) {
        if action == .bufferCommand {
            showBufferCommand()
            return
        }
        defer {
            rememberPaneLayout()
            needsDisplay = true
        }
        if let command = PaneFocusCommand(rawValue: action.rawValue) {
            if let target = canvas.nextTabForFocusedPane(at: command.position) {
                changeTab(target)
                return
            }
            guard let pane = canvas.focusPane(at: command.position) else { return }
            window?.makeFirstResponder(self)
            if pane.content == .resource {
                lastResourcePaneID = pane.id
                lastPreviewedResourceID = pane.resourceID
                store.selectedID = pane.resourceID
            }
            return
        }
        if action == .resetLayout {
            canvas.resetPaneLayout()
            store.showSidebar = canvas.panes.leaves.contains {
                $0.tabs.contains { $0.content == .navigation }
            }
            store.showInspector = canvas.panes.leaves.contains {
                $0.tabs.contains { $0.content == .inspector }
            }
            notebooks.invalidate()
            return
        }
        if let command = TabCommand(rawValue: action.rawValue) {
            if command == .openViews {
                reopenView(.openViews)
                return
            }
            guard
                let pane = canvas.panes.leaves.first(where: { $0.id == canvas.activePane })
                    ?? canvas.panes.leaves.first(where: {
                        $0.id == lastResourcePaneID && $0.content == .resource
                    })
                    ?? canvas.panes.leaves.first(where: { $0.content == .resource })
            else { return }
            if command == .toggle {
                canvas.panes = canvas.panes.updating(pane.id) { $0.tabsCollapsed = false }
                notebooks.invalidate()
                return
            }
            if command == .horizontal || command == .vertical {
                canvas.panes = canvas.panes.updating(pane.id) {
                    $0.tabPlacement = command == .vertical ? .vertical : .horizontal
                }
                canvas.tabScroll[pane.id] = 0
                notebooks.invalidate()
                return
            }
            guard let active = pane.activeTabID,
                let index = pane.tabs.firstIndex(where: { $0.id == active })
            else { return }
            let id =
                command == .next
                ? pane.tabs[(index + 1) % pane.tabs.count].id
                : command == .previous
                    ? pane.tabs[(index + pane.tabs.count - 1) % pane.tabs.count].id : active
            changeTab(
                PaneControlTarget(pane.id, id), close: command == .close, keep: command == .keep)
            return
        }
        if let direction = PaneMoveCommand(rawValue: action.rawValue) {
            let rect = workspaceRect()
            canvas.panes = canvas.panes.moving(canvas.activePane, toward: direction, in: rect)
            return
        }
        if let resize = PaneResizeCommand(rawValue: action.rawValue) {
            let rect = workspaceRect()
            canvas.panes = canvas.panes.resizing(
                paneID: canvas.activePane, axis: resize.horizontal ? .horizontal : .vertical,
                by: resize.points, in: rect)
            return
        }
        if action == .closePane {
            closePane(canvas.activePane)
            return
        }
        if action == .tree {
            reopenView(.workspace)
            return
        }
        guard canvas.panes.leaves.count < WorkspaceViewMetrics.maximumPanes else { return }
        let kind =
            canvas.panes.leaves.first(where: { $0.id == canvas.activePane })?.content ?? .resource
        var pane = Pane(resourceID: kind == .resource ? store.selectedID : nil, content: kind)
        if let source = canvas.panes.leaves.first(where: { $0.id == canvas.activePane }) {
            pane.navigationMode = source.navigationMode
            pane.tabPlacement = source.tabPlacement
        }
        canvas.panes = canvas.panes.splitting(
            canvas.activePane, axis: action == .splitDown ? .vertical : .horizontal, new: pane)
        canvas.activePane = pane.id
    }
    func closePane(_ id: String) {
        if layoutID != nil, canvas.panes.leaves.count == 1, canvas.panes.leaves.first?.id == id {
            window?.performClose(nil)
            return
        }
        resourceSortPicker?.close()
        resourceSortPicker = nil
        tabsPicker?.close()
        tabsPicker = nil
        defer {
            rememberPaneLayout()
            needsDisplay = true
        }
        sessionInputHeights.removeValue(forKey: id)
        if sessionInputDrag?.paneID == id { sessionInputDrag = nil }
        if sessionPaneID == id {
            floating?.hide()
            sessionSurface = nil
            sessionPaneID = nil
        }
        if let hexEditor, hexEditor.paneID == id {
            guard prepareHexClose({ [weak self] in self?.closePane(id) }) else { return }
            clearHex()
        }
        if let editor = documentEditor, editor.paneID == id {
            guard editor.prepareToClose(onReady: { [weak self] in self?.closePane(id) }) else {
                return
            }
            editor.leave()
        }
        canvas.panes = canvas.panes.removing(id) ?? .empty
        store.showSidebar = canvas.panes.leaves.flatMap(\.tabs).contains {
            $0.content == .navigation
        }
        store.showInspector = canvas.panes.leaves.flatMap(\.tabs).contains {
            $0.content == .inspector
        }
        if canvas.activePane == id {
            canvas.activePane = canvas.panes.leaves.first?.id ?? ""
            store.selectedID = canvas.panes.leaves.first?.resourceID
            lastPreviewedResourceID = store.selectedID
        }
    }
}
