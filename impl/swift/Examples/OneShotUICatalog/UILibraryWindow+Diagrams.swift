import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func configureDiagramInputs() {
        diagramHost = UILibraryDiagramHost(
            hooks: .init(
                clock: { ProcessInfo.processInfo.systemUptime },
                read: { [weak self] in self?.state.diagramPorts ?? UILibraryDiagramPortsState() },
                // Preserve the row owner's native edits during responder callbacks.
                write: { [weak self] value in
                    self?.state.diagramPorts.gantt = value.gantt
                    self?.state.diagramPorts.dataFlow = value.dataFlow
                },
                focusedID: { [weak self] in self?.state.focusedValue },
                focusCanvas: { [weak self] id in
                    guard let self else { return }
                    self.window?.makeFirstResponder(self.surface)
                    self.state.focusedValue = id
                },
                reveal: { [weak self] in self?.revealFormRect($0) },
                invalidate: { [weak self] in self?.invalidate() },
                announce: { [weak self] in self?.postAccessibilityAnnouncement($0) }))
        rowHost = UILibraryRowGraphsHost(
            in: surface,
            hooks: .init(
                clock: { ProcessInfo.processInfo.systemUptime },
                read: { [weak self] in self?.state.diagramPorts.rows ?? UILibraryRowGraphsState() },
                write: { [weak self] in self?.state.diagramPorts.rows = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                focusCanvas: { [weak self] id in
                    guard let self else { return }
                    self.window?.makeFirstResponder(self.surface)
                    self.state.focusedValue = id
                },
                reveal: { [weak self] in self?.revealFormRect($0) },
                invalidate: { [weak self] in self?.invalidate() },
                announce: { [weak self] in self?.postAccessibilityAnnouncement($0) },
                copyText: { [weak self] in self?.hierarchyCopy($0) ?? false },
                presentMenu: { [weak self] label, items, point, select in
                    self?.showRowGraphMenu(label: label, items: items, at: point, select: select)
                },
                dismissMenu: { [weak self] in
                    self?.contextMenu?.close(restoreFocus: false)
                    self?.contextMenu = nil
                },
                navigate: { [weak self] in self?.moveFocus(backward: $0) }))
    }
    func prepareDiagramInputs(width: Double, height: Double, at now: Double) {
        let viewport = formViewport(width: width, height: height)
        let bodies = UILibrary.diagramPortBodies(width: width, scroll: offset)
        state.diagramPorts.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: now,
                available: formOwnerAvailable,
                reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
        if diagramFocusLast != state.focusedValue {
            diagramFocusLast = state.focusedValue
            // A remembered roving row is distinct from actual host focus.
            state.diagramPorts.rows.focusNavigationTarget("", at: now)
            state.diagramPorts.rows.focusNavigationTarget(state.focusedValue ?? "", at: now)
        }
        if let body = bodies[126] {
            rowHost.synchronize(
                body: body, viewport: viewport, at: now, available: formOwnerAvailable,
                resolveInk: playgroundInkResolver)
        }
        diagramHost.synchronize(
            bodies: bodies, viewport: viewport, available: formOwnerAvailable && !rowHost.isModal,
            at: now)
    }
    func suspendDiagramInputs(at now: Double) {
        guard diagramHost != nil, rowHost != nil else { return }
        withGalleryLayout {
            let viewport = formViewport(width: surface.bounds.width, height: surface.bounds.height)
            let bodies = UILibrary.diagramPortBodies(width: surface.bounds.width, scroll: offset)
            state.diagramPorts.prepare(
                .init(
                    bodies: bodies,
                    viewport: viewport,
                    at: now,
                    available: false,
                    reducedMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion))
            diagramHost.cancel(at: now)
            diagramHost.synchronize(bodies: bodies, viewport: viewport, available: false, at: now)
            if let body = bodies[126] {
                rowHost.synchronize(
                    body: body, viewport: viewport, at: now, available: false,
                    resolveInk: playgroundInkResolver)
            }
        }
    }
    func showRowGraphMenu(
        label: String, items: [UIMenuItem], at point: CGPoint, select: @escaping (String) -> Void
    ) {
        guard !closed, !state.drawerOpen, !drawerPresented else { return }
        contextMenu?.close(restoreFocus: false)
        let menu = makeContextMenu(items: items, label: label)
        contextMenu = menu
        menu.onSelect = { result in select(result.id) }
        menu.onClose = { [weak self, weak menu] in
            guard let self, self.contextMenu === menu else { return }
            self.contextMenu = nil
            self.invalidate()
        }
        do { try menu.show(at: point, in: surface) } catch {
            contextMenu = nil
            postAccessibilityAnnouncement("Couldn’t open the menu")
            invalidate()
        }
    }
}

// Collaboration boundaries reuse the catalog's frame clock, local event monitor,
// popup masking and existing logical-wake task. Models own no AppKit objects.
