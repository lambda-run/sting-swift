import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func configureDateInputs() {
        let local = Calendar(identifier: .gregorian).dateComponents(
            [.year, .month, .day], from: Date())
        if let y = local.year, let m = local.month, let d = local.day,
            let today = UICalendarDate(year: y, month: m, day: d)
        {
            state.datePorts = UILibraryDatePortsState(today: today)
        }
        dateHost = UILibraryDateHost(
            in: surface,
            hooks: .init(
                clock: { ProcessInfo.processInfo.systemUptime },
                read: { [weak self] in self?.state.datePorts ?? UILibraryDatePortsState() },
                write: { [weak self] in self?.state.datePorts = $0 },
                focusedID: { [weak self] in self?.state.focusedValue },
                setFocused: { [weak self] in self?.state.focusedValue = $0 },
                focusCanvas: { [weak self] id in
                    guard let self, self.window?.makeFirstResponder(self.surface) == true,
                        self.window?.firstResponder === self.surface
                    else { return false }
                    self.state.focusedValue = id
                    return true
                },
                reveal: { [weak self] in self?.revealFormRect($0) },
                invalidate: { [weak self] in self?.invalidate() },
                navigate: { [weak self] in self?.moveFocus(backward: $0) },
                announce: { [weak self] in self?.postAccessibilityAnnouncement($0) }))
    }
}

// Diagram and row-graph native event boundaries. Models remain in the shared UI library.
