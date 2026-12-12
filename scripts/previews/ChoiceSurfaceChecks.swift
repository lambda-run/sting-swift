import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingRender
import OneShotUICatalogSupport

@MainActor enum ChoiceSurfaceChecks {
    private static func field(_ menu: ChoicePopover) -> NSTextField {
        menu.contentView.subviews.compactMap { $0 as? NSTextField }.first!
    }
    private static func type(_ text: String, in menu: ChoicePopover) {
        let field = field(menu)
        field.stringValue = text
        menu.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
    }
    private static func key(
        _ code: UInt16, _ characters: String, in menu: ChoicePopover,
        modifiers: NSEvent.ModifierFlags = []
    ) {
        let panel = menu.contentView.window!
        panel.keyDown(
            with: NativeCheckSupport.key(code, windowNumber: panel.windowNumber, characters: characters,
            ignoringModifiers: characters, modifiers: modifiers))
    }
    private static func command(_ selector: Selector, in menu: ChoicePopover) {
        let field = field(menu), editor = (field.currentEditor() as? NSTextView) ?? NSTextView()
        precondition(menu.control(field, textView: editor, doCommandBy: selector))
    }
    static func run(output: URL, device: MTLDevice) async throws {
        let host = try SurfaceWindowController(title: "Choice fixture", width: 600, height: 580)
        defer { host.close() }
        let options = (0..<30).map { index in
            UIChoice(
                title: index == 12 ? "Café [local]" : String(format: "Option %02d", index),
                detail: index.isMultiple(of: 2) ? "Balanced" : "Fast", selected: index == 22,
                enabled: index != 7)
        }
        var chosen: [Int] = [], dismissed = 0
        let menu = try ChoicePopover(
            title: "Choose a model", choices: options, choose: { chosen.append($0) },
            dismissed: { dismissed += 1 })
        defer { menu.close() }
        menu.show(above: NSRect(x: 24, y: 100, width: 320, height: 36), in: host.surface)
        precondition(
            field(menu).currentEditor() != nil,
            "A searchable list must focus its native search editor")
        precondition(
            menu.displayList.hits.contains { $0.value == "22" && $0.accessibility.checked == true })
        for theme in [ColorTheme.light, .sting] {
            try PreviewSurfaces.export(
                menu.displayList(theme: theme), from: menu.contentView,
                name: "choice-menu-\(theme.rawValue)", theme: theme, device: device, output: output)
        }
        type("cafe [local]", in: menu)
        precondition(
            menu.displayList.hits.filter { $0.action == .choose }.map(\.value) == ["12"],
            "Filtered rows must retain their original callback index")
        try PreviewSurfaces.export(
            menu.displayList(theme: .light), from: menu.contentView, name: "choice-filtered-light",
            theme: .light, device: device, output: output)
        type("no-such-option", in: menu)
        command(#selector(NSResponder.insertNewline(_:)), in: menu)
        precondition(chosen.isEmpty && menu.contentView.window!.isVisible)
        precondition(!menu.displayList.hits.contains { $0.action == .choose })
        try PreviewSurfaces.export(
            menu.displayList(theme: .light), from: menu.contentView, name: "choice-empty-light",
            theme: .light, device: device, output: output)
        let clear = menu.displayList.hits.first { $0.action == .reset && $0.value == "search" }!
        (menu.contentView as! SurfaceCanvas).action?(clear)
        precondition(field(menu).stringValue.isEmpty && field(menu).currentEditor() != nil)
        type("option 07", in: menu)
        command(#selector(NSResponder.insertNewline(_:)), in: menu)
        precondition(
            chosen.isEmpty && !menu.displayList.hits.contains { $0.action == .choose },
            "Disabled rows must not commit")
        type("option 29", in: menu)
        (field(menu).currentEditor() as? NSTextView)?.setSelectedRange(
            NSRange(location: 2, length: 1))
        let savedSearch = menu.searchState
        command(#selector(NSResponder.insertNewline(_:)), in: menu)
        menu.close()
        precondition(
            chosen == [29] && dismissed == 1,
            "Selection and close callbacks must dispatch exactly once")
        var refreshedSelection: Int?
        let refreshed = try ChoicePopover(
            title: "Updated models", choices: Array(options.reversed()), searchState: savedSearch,
            choose: { refreshedSelection = $0 }, dismissed: {})
        defer { refreshed.close() }
        refreshed.show(above: NSRect(x: 24, y: 100, width: 320, height: 36), in: host.surface)
        precondition(
            field(refreshed).stringValue == "option 29"
                && refreshed.searchState.selection == NSRange(location: 2, length: 1))
        precondition(refreshed.searchState.highlighted?.title == "Option 29")
        command(#selector(NSResponder.insertNewline(_:)), in: refreshed)
        precondition(
            refreshedSelection == 0,
            "A catalogue refresh must preserve the highlighted choice while dispatching its new original index"
        )

        var changed: [InferenceOptions] = []
        let controls = ModelControls(
            efforts: [.low, .high], speeds: [.fast], options: InferenceOptions())
        let model = try ChoicePopover(
            title: "Model settings", choices: options, controls: controls,
            controlsChanged: { changed.append($0) }, searchable: true, choose: { _ in },
            dismissed: {})
        defer { model.close() }
        model.show(above: NSRect(x: 24, y: 100, width: 320, height: 36), in: host.surface)
        command(#selector(NSResponder.insertTab(_:)), in: model)  // Search → list.
        key(48, "\t", in: model)  // List → thinking.
        key(124, "\u{f703}", in: model)
        precondition(changed.last?.effort == .low)
        key(48, "\t", in: model)
        key(124, "\u{f703}", in: model)
        precondition(changed.last?.speed == .fast)
        let reset = model.displayList.hits.first { $0.action == .reset && $0.value.isEmpty }!
        (model.contentView as! SurfaceCanvas).action?(reset)
        precondition(changed.last == InferenceOptions())
        let frame = model.contentView.window!.frame,
            screen = model.contentView.window!.screen!.visibleFrame
        precondition(
            frame.minX >= screen.minX && frame.maxX <= screen.maxX && frame.minY >= screen.minY
                && frame.maxY <= screen.maxY)
        try PreviewSurfaces.export(
            model.displayList(theme: .light), from: model.contentView,
            name: "choice-model-controls-light", theme: .light, device: device, output: output)

        let radio = try ChoicePopover(
            title: "Action approval",
            choices: [
                UIChoice(title: "Ask before actions", selected: true),
                UIChoice(title: "Use saved approval policy"),
            ], indicator: .radio, choose: { _ in }, dismissed: {})
        defer { radio.close() }
        radio.show(above: NSRect(x: 24, y: 100, width: 320, height: 36), in: host.surface)
        let elements = (radio.contentView.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }
        precondition(
            elements.contains {
                $0.accessibilityRole() == .radioButton
                    && ($0.accessibilityValue() as? NSNumber)?.boolValue == true
            })
        try PreviewSurfaces.export(
            radio.displayList(theme: .light), from: radio.contentView, name: "choice-radio-light",
            theme: .light, device: device, output: output)
        key(53, "\u{1b}", in: radio)
        precondition(radio.contentView.window?.isVisible == false)
        var multipleSelections: [Int] = [], multipleDismissals = 0
        let multiple = try ChoicePopover(
            title: "Choose labels",
            choices: UILibrary.labelOptions.enumerated().map {
                UIChoice(title: $0.element.title, selected: $0.offset == 0)
            }, searchable: true, multiple: true,
            choose: { multipleSelections.append($0) }, dismissed: { multipleDismissals += 1 })
        defer { multiple.close() }
        multiple.show(above: NSRect(x: 24, y: 100, width: 320, height: 36), in: host.surface)
        command(#selector(NSResponder.insertTab(_:)), in: multiple)
        key(49, " ", in: multiple)
        precondition(multiple.contentView.window!.isVisible && multipleSelections == [0])
        precondition(
            multiple.displayList.hits.first { $0.value == "0" && $0.action == .choose }?
                .accessibility.checked == false)
        multiple.contentView.window!.makeFirstResponder(field(multiple))
        type("engineer", in: multiple)
        (field(multiple).currentEditor() as? NSTextView)?.setSelectedRange(
            NSRange(location: 2, length: 3))
        command(#selector(NSResponder.insertNewline(_:)), in: multiple)
        precondition(
            multipleSelections == [0, 1] && multiple.searchState.query == "engineer"
                && multiple.searchState.selection == NSRange(location: 2, length: 3))
        precondition(
            multiple.displayList.hits.contains {
                $0.value == "1" && $0.accessibility.role == .checkbox
                    && $0.accessibility.checked == true
            })
        type("", in: multiple)
        try await Task.sleep(for: .milliseconds(300))
        for theme in [ColorTheme.light, .sting] {
            try PreviewSurfaces.export(
                multiple.displayList(theme: theme), from: multiple.contentView,
                name: "choice-multiple-\(theme.rawValue)", theme: theme, device: device,
                output: output)
        }
        key(53, "\u{1b}", in: multiple)
        multiple.close()
        precondition(multipleDismissals == 1 && !multiple.contentView.window!.isVisible)
        var rapidCloses = 0
        for _ in 0..<20 {
            let transient = try ChoicePopover(
                title: "Lifecycle check",
                choices: [UIChoice(title: "First"), UIChoice(title: "Second")], choose: { _ in },
                dismissed: { rapidCloses += 1 })
            transient.show(above: NSRect(x: 24, y: 100, width: 320, height: 36), in: host.surface)
            try await Task.sleep(for: .milliseconds(18))
            transient.close()
            transient.close()
        }
        try await Task.sleep(for: .milliseconds(50))
        precondition(rapidCloses == 20)
        let closingHost = try SurfaceWindowController(
            title: "Popover owner lifecycle", width: 360, height: 240)
        defer { closingHost.close() }
        var ownerDismissals = 0, ownerSelections = 0
        let owned = try ChoicePopover(
            title: "Owned picker", choices: [UIChoice(title: "First"), UIChoice(title: "Second")],
            choose: { _ in ownerSelections += 1 }, dismissed: { ownerDismissals += 1 })
        defer { owned.close() }
        owned.show(above: NSRect(x: 20, y: 60, width: 200, height: 32), in: closingHost.surface)
        closingHost.close()
        for _ in 0..<200 where ownerDismissals == 0 { try await Task.sleep(for: .milliseconds(10)) }
        owned.close()
        owned.close()
        precondition(
            ownerDismissals == 1 && ownerSelections == 0
                && owned.contentView.window?.isVisible == false,
            "Closing a picker owner must release the picker and dispatch dismissal exactly once without choosing"
        )
        print(
            "Choice native checks passed: focused search, ranked literal filtering, original-index dispatch, empty/disabled states, clear, refresh query/caret/highlight, slider Tab/keyboard/reset, radio accessibility, screen bounds, owner-close dismissal and 20 close-during-open cycles"
        )
    }
}
