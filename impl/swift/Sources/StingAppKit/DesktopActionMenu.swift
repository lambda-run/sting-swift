import AppKit
import OneShotUI
import OneShotUIAppKit

/// Each surface owns its menu until OneShotUI dismisses the final panel.
@MainActor
package final class DesktopActionMenu {
    private var current: NativeContextMenu?
    package var isPresenting: Bool { current != nil }

    package init() {}

    package func show(
        _ label: String, items: [UIMenuItem], at point: NSPoint, in view: NSView,
        perform: @escaping (String) -> Void
    ) {
        guard let owner = view.window, owner.isVisible, !items.isEmpty else { return }
        close()
        let appearance = DesktopAppearance.shared
        let menu = NativeContextMenu(
            items: items, label: label,
            resolveInk: { appearance.value.resolve(
                $0, reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) },
            glass: { appearance.value.usesGlass(
                reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency) },
            blur: { appearance.value.blursBackground },
            dark: { !appearance.value.theme.isLight },
            textScale: { appearance.value.textScale })
        current = menu
        menu.onClose = { [weak self, weak menu] in
            guard self?.current === menu else { return }
            self?.current = nil
        }
        menu.onSelect = { [weak view, weak owner] selection in
            guard let owner, owner.isVisible, view?.window === owner else { return }
            perform(selection.id)
        }
        do { try menu.show(at: point, in: view) }
        catch { owner.presentError(error) }
    }

    package func close() {
        current?.close(restoreFocus: false)
        current = nil
    }
}
