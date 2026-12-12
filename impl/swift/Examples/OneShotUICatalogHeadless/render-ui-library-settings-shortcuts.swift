import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Metal
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum SettingsShortcutPose: String, CaseIterable {
        case settingsDefault = "settings-default"
        case settingsFailure = "settings-failure"
        case settingsMotion = "settings-motion"
        case settingsTheme = "settings-theme"
        case settingsSaved = "settings-saved"
        case shortcutsInline = "shortcuts-inline"
        case shortcutsDialog = "shortcuts-dialog"
        case richNested = "rich-nested"
        var index: Int {
            rawValue.hasPrefix("settings-") ? 172 : rawValue.hasPrefix("shortcuts-") ? 171 : 168
        }
    }
    private struct SettingsRenderFailure: Error { let message: String }
    @MainActor static func renderSettingsShortcuts(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var records: [[String: Any]] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for pose in SettingsShortcutPose.allCases {
                    var state = UILibraryState()
                    state.navigationSelected = "c\(pose.index)"
                    state.themeLabel = theme.title
                    if pose == .richNested {
                        let html =
                            "<blockquote><h2>Launch plan</h2><ul><li>Outer task<ul><li>Inner task</li></ul></li><li>Next task</li></ul></blockquote>"
                        var editor = UIRichTextEditor(defaultValue: html)
                        let range = (editor.document.plainText as NSString).range(of: "Inner")
                        editor.select(.init(range.location, range.length))
                        _ = editor.perform(.bold, at: 0)
                        state.containerPorts.richText = .init(model: editor)
                    }
                    var time = 0.0, height = 1100.0, scroll = 0.0
                    let usable = UILibrary.contentWidth(width) - UILibrary.inset * 2,
                        columns = UILibrary.columns(width: width)
                    func prepare() {
                        let viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                        state.containerPorts.measure(
                            .init(
                                fullWidth: max(0, usable - 40),
                                columnWidth: max(
                                    0,
                                    (usable - Double(columns - 1) * UILibrary.cardGap)
                                        / Double(columns)
                                        - 40),
                                viewport: viewport,
                                at: time))
                        height = max(
                            1100,
                            ceil(
                                (state.containerPorts.heights[pose.index] ?? 0)
                                    + UILibrary.contentTop + 64))
                        scroll = UILibrary.withComponentHeights(state: state) {
                            UILibrary.navigationScrollTarget(
                                pose.index, width: width, height: height)
                        }
                        let bodies = UILibrary.withComponentHeights(state: state) {
                            UILibrary.containerPortBodies(width: width, scroll: scroll)
                        }
                        state.containerPorts.prepare(
                            .init(
                                bodies: [pose.index: bodies[pose.index]!],
                                viewport: Rect(
                                    0, UILibrary.contentTop - 8, width,
                                    height - UILibrary.contentTop + 8),
                                overlayViewport: Rect(0, 0, width, height),
                                at: time))
                    }
                    prepare()
                    switch pose {
                    case .settingsFailure:
                        _ = state.containerPorts.settings.updateField(
                            id: "pages.settings.row.name", text: "", at: 0.1)
                        _ = state.containerPorts.settings.commitField(
                            "pages.settings.row.name", at: 0.2)
                        time = 0.5
                        prepare()
                        guard state.containerPorts.settings.model.failure != nil,
                            state.containerPorts.settings.model.value("name") == .string("Alex Lee")
                        else { throw SettingsRenderFailure(message: "Failure did not roll back") }
                    case .settingsSaved:
                        _ = state.containerPorts.settings.updateField(
                            id: "pages.settings.row.name", text: "Alex Morgan", at: 0.1)
                        _ = state.containerPorts.settings.commitField(
                            "pages.settings.row.name", at: 0.2)
                        time = 0.5
                        prepare()
                        time = 0.6
                    case .settingsMotion:
                        _ = state.containerPorts.settings.activate(
                            "pages.settings.nav.notifications", at: 0.1)
                        time = 0.18
                    case .settingsTheme:
                        _ = state.containerPorts.settings.activate(
                            "pages.settings.nav.appearance", at: 0.1)
                        time = 0.7
                        prepare()
                        _ = state.containerPorts.settings.activate(
                            "pages.settings.row.theme", at: 0.8)
                        time = 0.9
                    case .shortcutsDialog:
                        guard
                            state.containerPorts.shortcuts.activate(
                                "data.shortcuts.trigger", at: 0.1)
                        else { throw SettingsRenderFailure(message: "Shortcut trigger rejected") }
                        time = 0.7
                    default: time = 0.7
                    }
                    prepare()
                    prepare()
                    if pose == .settingsSaved {
                        guard
                            state.containerPorts.settings.model.value("name")
                                == .string("Alex Morgan"),
                            state.containerPorts.settings.model.failure == nil
                        else {
                            throw SettingsRenderFailure(
                                message: "Saved settings name was not retained")
                        }
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    let list = UILibrary.withComponentHeights(state: state) {
                        UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            presentation: presentation)
                    }
                    try validateFiniteDrawing(list)
                    let card = UILibrary.withComponentHeights(state: state) {
                        UILibrary.card(pose.index, width: width, scroll: scroll)
                    }
                    let viewport = Rect(
                        0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    guard viewport.contains(card, tolerance: 0.01) else {
                        throw SettingsRenderFailure(message: "Clipped card")
                    }
                    for panel in state.containerPorts.settings.overlayPanels {
                        guard viewport.contains(panel, tolerance: 0.01) else {
                            throw SettingsRenderFailure(message: "Clipped overlay")
                        }
                    }
                    if pose == .shortcutsDialog {
                        guard
                            Rect(0, 0, width, height).contains(
                                state.containerPorts.shortcuts.modalBounds, tolerance: 0.01)
                        else { throw SettingsRenderFailure(message: "Clipped full-window modal") }
                        guard state.containerPorts.isModal,
                            list.hits.allSatisfy({ $0.value.hasPrefix("data.shortcuts.") })
                        else {
                            throw SettingsRenderFailure(
                                message: "Background controls leaked through modal")
                        }
                    }
                    if pose == .richNested {
                        guard
                            state.containerPorts.richText.model.document.html.contains(
                                "<ul><li>Outer task<ul><li><b>Inner</b> task</li></ul></li>")
                        else { throw SettingsRenderFailure(message: "Nested edit flattened") }
                    }
                    let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                    renderer.commands = list.commands
                    let image = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            output.appendingPathComponent(name) as CFURL,
                            UTType.png.identifier as CFString, 1, nil)
                    else { throw SettingsRenderFailure(message: "PNG destination") }
                    CGImageDestinationAddImage(destination, image, nil)
                    guard CGImageDestinationFinalize(destination) else {
                        throw SettingsRenderFailure(message: "PNG export")
                    }
                    records.append([
                        "file": name, "pose": pose.rawValue, "card": pose.index,
                        "theme": theme.rawValue, "width": width, "height": height,
                        "finiteCommands": true, "commands": list.commands.count,
                        "hits": list.hits.count, "desktopExecution": false,
                        "nativeTextClientExecuted": false,
                    ])
                }
            }
        }
        let proof: [String: Any] = [
            "status": "passed", "count": records.count, "desktopExecution": false,
            "nativeTextClientExecuted": false,
            "scope":
                "Actual catalog commands, source fixtures and model mutations rendered into private Metal textures. Native focus/IME/Undo runtime not executed.",
            "outputs": records,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"))
        print(
            "Exported \(records.count) settings, shortcuts and nested editing PNGs without desktop interaction."
        )
    }
}
