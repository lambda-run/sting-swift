import Foundation
import Testing
import StingRender
import OneShotUICatalogSupport

@Suite struct UIControlsTests {
    @Test(arguments: UIControls.Variant.allCases)
    func disabledControlsCannotDispatch(variant: UIControls.Variant) {
        var list = DisplayList(width: 320, height: 100)
        UIControls.button(
            "Save", in: Rect(20, 20, 140, 36), variant: variant, state: .disabled, action: .apply,
            into: &list)
        #expect(list.hits.isEmpty)
        #expect(list.hit(x: 70, y: 35) == nil)
    }

    @Test func focusAndHoverPreserveTargetsAndPayloads() throws {
        let rect = Rect(20, 20, 140, 36)
        for state in UIControls.State.allCases where state != .disabled {
            var list = DisplayList(width: 320, height: 100)
            UIControls.button(
                "Apply", in: rect, state: state, action: .apply, value: "private-id", into: &list)
            let hit = try #require(list.hit(x: rect.x + 1, y: rect.y + 1))
            #expect(hit.rect == rect && hit.value == "private-id")
            #expect(hit.accessibility.label == "Apply")
            if state == .focused {
                #expect(
                    list.commands.contains {
                        if case .roundedStroke(_, _, 2, let ink) = $0 { return ink.role == .accent }
                        return false
                    })
            }
        }
    }

    @Test func togglesExposeTheirStateAndUseTheFullLabelRow() throws {
        var list = DisplayList(width: 320, height: 140)
        UIControls.toggle(
            "Notifications", on: true, in: Rect(20, 20, 280, 36), position: .nan,
            value: "notifications", into: &list)
        UIControls.toggle(
            "Auto-save", on: false, in: Rect(20, 70, 280, 36), state: .disabled, value: "autosave",
            into: &list)
        let hit = try #require(list.hit(x: 21, y: 21))
        #expect(hit.accessibility.label == "Notifications, On")
        #expect(list.hits.count == 1)
        let knobs = list.commands.compactMap { command -> Rect? in
            if case .rounded(let rect, 8, _) = command { return rect }
            return nil
        }
        #expect(knobs == [Rect(281, 30, 16, 16), Rect(267, 80, 16, 16)])
    }

    @Test func segmentsKeepDistinctTargetsAndReadableSelection() {
        var list = DisplayList(width: 390, height: 100)
        UIControls.segments(
            ["General", "Keyboard"], selected: 1, in: Rect(20, 20, 350, 40),
            values: ["general", "keyboard"], into: &list)
        #expect(list.hits.count == 2)
        #expect(list.hit(x: 30, y: 32)?.value == "general")
        #expect(list.hit(x: 350, y: 32)?.value == "keyboard")
        #expect(list.hits[1].accessibility.label == "Keyboard, selected")
        #expect(list.hits[0].rect.x + list.hits[0].rect.width <= list.hits[1].rect.x)
    }

    @Test(arguments: [390.0, 420, 759, 760, 920, 1120])
    func galleryTargetsHaveBoundsSizeAndUnambiguousDispatch(width: Double) throws {
        let fullHeight = UILibrary.contentHeight(width: width)
        for height in [560.0, 780, fullHeight] {
            for scroll in [0.0, max(0, fullHeight - height) / 2, max(0, fullHeight - height)] {
                let list = UILibrary.draw(
                    state: UILibraryState(), width: width, height: height, scroll: scroll)
                let targets = list.hits.filter {
                    $0.action != .feedbackStatus && $0.action != .executionStatus
                        && $0.accessibility.role != .staticText && $0.accessibility.hidden != true
                }
                for (i, hit) in targets.enumerated() {
                    #expect(hit.rect.x >= 0 && hit.rect.x + hit.rect.width <= width)
                    #expect(hit.rect.y >= 0 && hit.rect.y + hit.rect.height <= height)
                    if hit.action == .hexSelect {
                        // Dense byte cells use the production grid's minimum;
                        // ordinary gallery controls retain their larger target.
                        #expect(hit.rect.width >= 18 && hit.rect.height >= 16)
                        #expect(HexByteTarget.decode(hit.value)?.owner == UILibrary.hexOwner)
                    } else if hit.value.hasPrefix("compact.heat."), hit.action == .choose {
                        #expect(hit.rect.width >= 18 && hit.rect.height >= 18)
                    } else if ChatPinLayout.isControl(hit.action) {
                        #expect(hit.rect.width >= 24 && hit.rect.height >= 24)
                    } else {
                        #expect(hit.rect.width > 0 && hit.rect.height >= 30)
                    }
                    for other in targets.dropFirst(i + 1) {
                        let overlap = hit.rect.clipped(to: other.rect)
                        if hit.accessibility.role == .tree, other.accessibility.parentID == hit.value
                        {
                            #expect(hit.rect.contains(other.rect))
                            #expect(
                                list.hit(
                                    x: other.rect.x + other.rect.width / 2,
                                    y: other.rect.y + other.rect.height / 2)?.value == other.value)
                        } else if hit.accessibility.role == .popup, other.action == .removeSelection,
                            other.keyboardID?.hasPrefix("chip:" + hit.value + ":") == true
                        {
                            // A chip's remove button is intentionally inside its
                            // popup field. The child must own pointer dispatch.
                            #expect(hit.rect.contains(other.rect))
                            let dispatched = list.hit(
                                x: other.rect.x + other.rect.width / 2,
                                y: other.rect.y + other.rect.height / 2)
                            #expect(
                                dispatched?.action == .removeSelection
                                    && dispatched?.value == other.value)
                        } else {
                            #expect(overlap.width * overlap.height < 0.001)
                        }
                    }
                }
                var depth = 0
                for command in list.commands {
                    switch command {
                    case .clip, .clipRounded: depth += 1
                    case .unclip:
                        depth -= 1
                        #expect(depth >= 0)
                    default: break
                    }
                }
                #expect(depth == 0)
                let encoded = try JSONEncoder().encode(list)
                #expect(
                    try JSONDecoder().decode(DisplayList.self, from: encoded).hits.count
                        == list.hits.count)
            }
        }
    }

    @Test func galleryExercisesStateChangesWithoutExternalEffects() throws {
        var state = UILibraryState()
        let list = UILibrary.draw(
            state: state, width: 1120, height: UILibrary.contentHeight(width: 1120))
        for value in ["notifications", "autosave", "view.2", "save", "retry", "run"] {
            let hit = try #require(list.hits.first { $0.value == value })
            let activated = state.activate(hit)
            #expect(activated)
        }
        #expect(!state.notifications && state.autosave && state.selectedView == 2)
        #expect(state.saved && state.recovered && state.running)
        let runScroll = UILibrary.navigationScrollTarget(5, width: 1120, height: 560)
        let idle = UILibrary.draw(
            state: UILibraryState(), width: 1120, height: 560, scroll: runScroll)
        #expect(idle.hits.contains { $0.value == "run" })
        let busy = UILibrary.draw(state: state, width: 1120, height: 560, scroll: runScroll)
        #expect(!busy.hits.contains { $0.value == "run" })
        state.email = "alex@"
        state.validationShown = true
        #expect(!state.emailIsValid)
        let inputScroll = UILibrary.navigationScrollTarget(1, width: 1120, height: 560)
        let invalid = UILibrary.draw(state: state, width: 1120, height: 560, scroll: inputScroll)
        #expect(
            invalid.commands.contains {
                if case .text(_, let value, _, let ink, _) = $0 {
                    return value.contains("Enter an address") && ink.role == .danger
                }
                return false
            })
        let reset = try #require(list.hits.first { $0.value == "reset" })
        let resetApplied = state.activate(reset)
        #expect(resetApplied)
        #expect(state.emailIsValid && !state.running && !state.saved && state.notifications)
    }

    @Test func paletteKeepsSelectedRowsVisibleAsTheWindowGrows() {
        let initial = CommandPaletteLayout(width: 570, height: CommandPaletteLayout.defaultHeight,
            count: 200, selected: 0)
        #expect(initial.search.y == CommandPaletteLayout.searchTop)
        #expect(initial.search.y < SurfaceChrome.headerHeight)
        #expect(initial.visibleCount == 10)
        for height in [CommandPaletteLayout.defaultHeight, 640, 900] {
            for count in [0, 1, 12, 200] {
                for selected in [0, 11, 100, 199] {
                    let layout = CommandPaletteLayout(
                        width: 570, height: height, count: count, selected: selected)
                    #expect(layout.visibleRange.count <= layout.visibleCount)
                    if count > 0 { #expect(layout.visibleRange.contains(layout.selected)) }
                    for index in layout.visibleRange {
                        let row = layout.row(index)
                        #expect(row.y >= layout.search.y + layout.search.height)
                        #expect(row.y + row.height <= layout.results.y + layout.results.height)
                    }
                }
            }
        }
    }

    @Test func settingsSwitchesReadValuesIndependentlyOfTheirLabels() throws {
        var settings = UserSettings()
        let definition = GeneralSettings.hiddenFiles.toggle(on: "Visible", off: "Hidden")
        #expect(definition.toggleValue(in: settings) == false)
        try definition.apply(.toggle, in: &settings)
        #expect(definition.toggleValue(in: settings) == true)
        #expect(definition.label(in: settings) == "Visible")
        #expect(AppearanceSettings.definitions.first?.toggleValue(in: settings) == nil)
    }

    @Test(arguments: ColorTheme.allCases)
    func primaryAndStatusTextHaveReadableContrast(theme: ColorTheme) {
        func luminance(_ ink: Ink) -> Double {
            func channel(_ value: Double) -> Double {
                value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(ink.r) + 0.7152 * channel(ink.g) + 0.0722 * channel(ink.b)
        }
        func contrast(_ a: Ink, _ b: Ink) -> Double {
            let left = luminance(theme.resolve(a)), right = luminance(theme.resolve(b))
            return (max(left, right) + 0.05) / (min(left, right) + 0.05)
        }
        #expect(theme.colors.count == ColorRole.allCases.count)
        #expect(contrast(.text, .panel) >= 4.5)
        #expect(contrast(.text, .onPrimary) >= 4.5)
        var glass = Appearance()
        glass.selectTheme(theme)
        glass.glass = true
        #expect(glass.resolve(.onPrimary, reduceTransparency: false).a == 1)
        let opaquePanel = theme.resolve(.panel)
        #expect(opaquePanel.role == nil)
        #expect(glass.resolve(opaquePanel, reduceTransparency: false).a == 1)
        for ink in [Ink.success, .warning, .danger] {
            #expect(contrast(ink, .panel) >= 4.5)
            let foreground = theme.resolve(ink), panel = theme.resolve(.panel)
            let tint = Ink(
                foreground.r * 0.1 + panel.r * 0.9, foreground.g * 0.1 + panel.g * 0.9,
                foreground.b * 0.1 + panel.b * 0.9)
            #expect(contrast(ink, tint) >= 4.5)
            #expect(theme.resolve(ink.opacity(0.1)).a == 0.1)
        }
    }
}
