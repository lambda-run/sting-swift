import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func sliderLayout(_ index: Int, width: Double) -> UISliderLayout {
        if index != 35 { return UILibrary.sliderLayout(index, width: width, scroll: offset) }
        let card = UILibrary.card(35, width: width, scroll: offset)
        return UIColorPickerLayout(in: Rect(card.x + 20, card.y + 76, card.width - 40, 160)).hue
    }
    func inputCommand(_ selector: Selector, id: String) -> Bool {
        if selector == #selector(NSResponder.insertTab(_:))
            || selector == #selector(NSResponder.insertBacktab(_:))
        {
            window?.makeFirstResponder(surface)
            state.focusedValue = id
            moveFocus(backward: selector == #selector(NSResponder.insertBacktab(_:)))
            return true
        }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            window?.makeFirstResponder(surface)
            state.focusedValue = id
            invalidate()
            return true
        }
        return false
    }
    func startSkeleton() {
        skeletonTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
            guard let self else { return }
            self.state.skeletonReady = true
            self.skeletonTask = nil
            self.invalidate()
        }
    }
    func runPreview() {
        runTask?.cancel()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            state.runProgress = 1
            state.running = false
            state.complete = true
            return
        }
        runTask = Task { [weak self] in
            let began = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                guard let self else { return }
                self.state.runProgress = min(
                    1, (ProcessInfo.processInfo.systemUptime - began) / 2.4)
                if self.state.runProgress >= 1 {
                    self.state.running = false
                    self.state.complete = true
                    self.invalidate()
                    return
                }
                self.invalidate()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
    func openCalendar(_ hit: HitRegion) {
        cancelSliderAndSignatureInteractions(closePicker: true)
        choices?.close()
        calendarPicker?.close()
        state.focusedValue = hit.value
        let range = hit.value == "input.period"
        do {
            let picker = try CalendarPickerWindow(
                mode: range ? .range : .single, start: range ? state.periodStart : state.dueDate,
                end: range ? state.periodEnd : nil,
                today: calendarToday ?? .today(), locale: calendarLocale,
                chosen: { [weak self] start, end in
                    if range {
                        self?.state.periodStart = start
                        self?.state.periodEnd = end
                    } else {
                        self?.state.dueDate = start
                    }
                    self?.invalidate()
                })
            picker.dismissed = { [weak self, weak picker] in
                guard let self, self.calendarPicker === picker else { return }
                self.calendarPicker = nil
                if self.window?.isVisible == true { self.window?.makeFirstResponder(self.surface) }
            }
            calendarPicker = picker
            picker.surface.setAppearance(playgroundAppearance)
            (picker.window?.contentView as? GlassHost)?.setAppearance(playgroundAppearance)
            picker.show(
                above: NSRect(
                    x: hit.rect.x, y: hit.rect.y, width: hit.rect.width, height: hit.rect.height),
                in: surface
            )
        } catch {
            state.tagStatus = error.localizedDescription
            invalidate()
        }
    }
    func openDialog(_ value: String) {
        cancelSliderAndSignatureInteractions(closePicker: true)
        activeDialog?.close()
        state.dialogResult = nil
        state.focusedValue = value
        do {
            let dialog: SurfaceWindowController
            if value == "dialog.rename" {
                dialog = try TextPromptWindow(
                    title: "Rename example", initial: state.exampleName, fieldLabel: "Name"
                ) {
                    [weak self] name in
                    self?.state.exampleName = name
                    self?.state.dialogResult = "Name updated."
                    self?.invalidate()
                }
            } else if value == "dialog.remove" {
                dialog = try NoticeWindow(
                    title: "Remove example?",
                    message:
                        "Remove the local example from this test bench? You can undo the change afterward.",
                    choices: ["Cancel", "Remove example"], destructiveIndex: 1,
                    confirmationKeys: ConfirmationKeys(affirmative: 1, negative: 0)
                ) { [weak self] index in
                    self?.state.exampleRemoved = index == 1
                    self?.state.dialogResult =
                        index == 1 ? "Example removed." : "Removal cancelled."
                    self?.invalidate()
                }
            } else {
                let details = (1...40).map {
                    "  \"check-\($0)\": \"Review the captured input and expected outcome\""
                }
                .joined(separator: ",\n")
                dialog = try NoticeWindow(
                    title: "Review details", message: "{\n" + details + "\n}", preformatted: true)
            }
            activeDialog = dialog
            dialog.surface.setAppearance(playgroundAppearance)
            (dialog.window?.contentView as? GlassHost)?.setAppearance(playgroundAppearance)
            dialog.didClose = { [weak self, weak dialog] in
                guard let self, self.activeDialog === dialog else { return }
                self.activeDialog = nil
                if self.state.dialogResult == nil { self.state.dialogResult = "Dialog closed." }
                self.invalidate()
            }
            dialog.showWindow(nil)
        } catch { state.dialogResult = error.localizedDescription }
        invalidate()
    }
    func savePreview() {
        guard !state.saving else { return }
        state.saving = true
        state.saved = false
        state.lastAction = nil
        invalidate()
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            let began = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                guard let self else { return }
                if ProcessInfo.processInfo.systemUptime - began >= 0.65 {
                    self.state.saving = false
                    self.state.saved = true
                    self.invalidate()
                    return
                }
                self.invalidate()
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}
