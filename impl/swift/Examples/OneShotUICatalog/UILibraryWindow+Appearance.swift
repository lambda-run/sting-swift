import StingAppKit
import AppKit
import OneShotUI
import OneShotUIAppKit
import QuartzCore
import StingProtocol
import StingRender
import OneShotUICatalogSupport

extension UILibraryWindow {
    func setPlaygroundTheme(_ theme: ColorTheme, settingsMode: String? = nil) {
        state.containerPorts.settings.synchronizeTheme(
            settingsMode ?? (theme.isLight ? "light" : "dark"))
        var value = playgroundAppearance
        value.selectTheme(theme)
        value.glassNativeBlur = true
        applyPlaygroundAppearance(value)
    }
    func applyPlaygroundAppearance(_ value: Appearance, redraw: Bool = true) {
        playgroundAppearance = value
        state.themeLabel = value.theme.title
        surface.setAppearance(value)
        (window?.contentView as? GlassHost)?.setAppearance(value)
        for child in [
            calendarPicker as SurfaceWindowController?, monthYearPicker as SurfaceWindowController?,
            activeDialog,
        ].compactMap({ $0 }) {
            child.surface.setAppearance(value)
            (child.window?.contentView as? GlassHost)?.setAppearance(value)
        }
        refreshPlaygroundInputColors()
        if redraw { invalidate() }
    }
    var playgroundInputColor: NSColor {
        let ink = playgroundAppearance.theme.resolve(.text)
        return NSColor(calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: 1)
    }
    func refreshPlaygroundInputColors(_ color: NSColor? = nil) {
        let color = color ?? playgroundInputColor
        func update(_ view: NSView) {
            guard !view.isHidden else { return }
            if let field = view as? NSTextField, field.textColor != color {
                field.textColor = color
            }
            if let text = view as? NSTextView {
                if text.textColor != color { text.textColor = color }
                if text.insertionPointColor != color { text.insertionPointColor = color }
            }
            for child in view.subviews { update(child) }
        }
        update(surface)
        if let editor = window?.firstResponder as? NSTextView { update(editor) }
    }
    func handleConfidence(_ id: String) {
        choices?.close()
        state.focusedValue = id
        window?.makeFirstResponder(surface)
        if id == "confidence.reset" {
            state.confidenceFields = UILibrary.confidenceFields
            state.confidenceMenu = nil
            invalidate()
            return
        }
        guard let index = Int(id.dropFirst("confidence.field.".count)),
            state.confidenceFields.indices.contains(index),
            state.confidenceFields[index].needsReview
        else { return }
        let field = state.confidenceFields[index]
        if field.options.count == 1 {
            _ = state.confidenceFields[index].resolve(0)
            invalidate()
            return
        }
        let row = UILibrary.confidenceRow(index, width: surface.bounds.width, scroll: offset)
        let anchor = field.controlRect(in: row)
        let options = field.options.enumerated().map {
            UIChoice(title: $0.element, detail: $0.offset == 0 ? "Likely" : "")
        }
        do {
            choices = try ChoicePopover(
                title: "Choose " + field.label + " · "
                    + field.confidence.formatted(.percent.precision(.fractionLength(0))),
                choices: options, width: 280, initialRow: 0, searchable: false,
                visibleRows: options.count,
                choose: { [weak self] choice in
                    guard let self else { return }
                    _ = self.state.confidenceFields[index].resolve(choice)
                    self.state.focusedValue = "confidence.reset"
                    self.invalidate()
                },
                dismissed: { [weak self] in
                    guard let self else { return }
                    self.choices = nil
                    self.state.confidenceMenu = nil
                    self.window?.makeFirstResponder(self.surface)
                    self.invalidate()
                })
            state.confidenceMenu = index
            tooltipIntent.dismiss()
            choices?.show(
                below: NSRect(x: anchor.x, y: anchor.y, width: anchor.width, height: anchor.height),
                in: surface)
            invalidate()
        } catch {
            state.confidenceMenu = nil
            state.pickerStatus = error.localizedDescription
            invalidate()
        }
    }
    func showPlaygroundThemeMenu(at rect: Rect) {
        cancelSliderAndSignatureInteractions(closePicker: true)
        calendarPicker?.close()
        choices?.close()
        let themes = ColorTheme.allCases.filter { $0 != .glass }
        var options = themes.map { theme in
            UIChoice(
                title: theme.title, detail: theme.isLight ? "Light palette" : "Dark palette",
                selected: theme == playgroundAppearance.theme)
        }
        options.append(
            UIChoice(
                title: "Glass transparency", detail: "Frosted window background",
                selected: playgroundAppearance.glass))
        do {
            choices = try ChoicePopover(
                title: "Theme", choices: options, width: 250,
                initialRow: themes.firstIndex(of: playgroundAppearance.theme), searchable: false,
                visibleRows: options.count,
                choose: { [weak self] index in
                    guard let self else { return }
                    if themes.indices.contains(index) {
                        self.setPlaygroundTheme(themes[index])
                    } else if index == themes.count {
                        var value = self.playgroundAppearance
                        value.toggleGlass()
                        value.glassNativeBlur = true
                        self.applyPlaygroundAppearance(value)
                    }
                },
                dismissed: { [weak self] in
                    guard let self else { return }
                    self.choices = nil
                    self.state.themeMenuOpen = false
                    if self.window?.isVisible == true {
                        self.window?.makeFirstResponder(self.surface)
                    }
                    self.invalidate()
                })
            state.themeMenuOpen = true
            invalidate()
            choices?.show(
                below: NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height),
                in: surface)
        } catch {
            state.pickerStatus = error.localizedDescription
            invalidate()
        }
    }

}
