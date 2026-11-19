import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    /// Samples native interaction states with caller-owned clocks and private
    /// GPU textures. No application, window, desktop input or cursor access.
    @MainActor static func renderNavigation(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let poses: [(String, Int)] = [
            ("tabs-default", 115), ("tabs-notifications", 115), ("tabs-digest-off", 115),
            ("tabs-last-project", 115), ("tabs-transition-mid", 115), ("toolbar-default", 116),
            ("toolbar-formatted", 116), ("toolbar-transition-mid", 116), ("links-default", 117),
            ("links-route", 117), ("links-menu", 117), ("links-menu-route", 117),
            ("links-menu-mid", 117),
        ]
        var count = 0
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for (pose, index) in poses {
                    var state = UILibraryState(), p = UILibraryPresentation()
                    state.themeLabel = theme.title
                    let tagsWidth = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
                    state.tagsOverTime.prepare(
                        width: tagsWidth, at: 0, visible: false, reducedMotion: true)
                    state.upgradePrompt.prepare(
                        width: max(0, UILibrary.card(112, width: width).width - 40))
                    state.upgradePrompt.advance(at: 0, visible: false, reducedMotion: true)
                    let tabsWidth = max(0, UILibrary.card(115, width: width).width - 40),
                        toolbarWidth = max(0, UILibrary.card(116, width: width).width - 40),
                        linksWidth = max(0, UILibrary.card(117, width: width).width - 40)
                    state.advancedTabs.prepare(
                        width: tabsWidth, viewportWidth: width, at: 0, visible: true,
                        reducedMotion: true)
                    state.toolbar.prepare(width: toolbarWidth)
                    state.toolbar.advance(at: 0, visible: true, reducedMotion: true)
                    state.linksAsButtons.prepare(width: linksWidth)
                    state.linksAsButtons.advance(at: 0, visible: true, reducedMotion: true)
                    let mid = pose.hasSuffix("mid"), time = mid ? 1.1 : 2.0
                    state.advancedTabs.prepare(
                        width: tabsWidth, viewportWidth: width, at: 1, visible: true,
                        reducedMotion: !mid)
                    state.toolbar.advance(at: 1, visible: true, reducedMotion: !mid)
                    state.linksAsButtons.advance(at: 1, visible: true, reducedMotion: !mid)
                    if pose == "tabs-notifications" || pose == "tabs-digest-off"
                        || pose == "tabs-transition-mid"
                    {
                        _ = state.advancedTabs.select("Notifications", settings: true, at: 1)
                        state.advancedTabs.prepare(
                            width: tabsWidth, viewportWidth: width, at: 1, visible: true,
                            reducedMotion: !mid)
                        if pose == "tabs-digest-off" { state.advancedTabs.toggleDigest(at: 1) }
                        state.focusedValue =
                            pose == "tabs-digest-off"
                            ? "navigation.advanced.settings.digest"
                            : "navigation.advanced.settings.tab.Notifications"
                    }
                    if pose == "tabs-last-project" {
                        _ = state.advancedTabs.select("Settings", settings: false, at: 1)
                        state.focusedValue = "navigation.advanced.projects.tab.Settings"
                    }
                    if pose == "toolbar-formatted" || pose == "toolbar-transition-mid" {
                        for id in [
                            "format.italic", "format.underline", "format.align.end", "format.pin",
                        ] { _ = state.toolbar.activate(id, at: 1) }
                        state.focusedValue = "navigation.toolbar.format"
                    }
                    if pose == "links-route" {
                        _ = state.linksAsButtons.activate("navigation.links.pricing", at: 1)
                        state.focusedValue = "navigation.links.pricing"
                    }
                    if pose.hasPrefix("links-menu") {
                        state.linksAsButtons.setOpen(true, at: 1)
                        state.linksAsButtons.hoverMenu("navigation.links.projects")
                        if pose == "links-menu-route" {
                            _ = state.linksAsButtons.activate("navigation.links.projects", at: 1)
                        }
                        state.focusedValue = "navigation.links.projects"
                    }
                    state.advancedTabs.prepare(
                        width: tabsWidth, viewportWidth: width, at: time, visible: true,
                        reducedMotion: !mid)
                    state.toolbar.prepare(width: toolbarWidth)
                    state.toolbar.advance(at: time, visible: true, reducedMotion: !mid)
                    state.linksAsButtons.prepare(width: linksWidth)
                    state.linksAsButtons.advance(at: time, visible: true, reducedMotion: !mid)
                    p.time = time
                    p.hintTime = time
                    p.reduceMotion = !mid
                    try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: time)) {
                        try UILibrary.withUpgradeHeight(96 + state.upgradePrompt.contentHeight) {
                            try UILibrary.withNavigationHeights(state: state) {
                                let height = max(
                                    760,
                                    UILibrary.contentTop
                                        + UILibrary.card(index, width: width).height + 180)
                                let
                                    scroll = UILibrary.navigationScrollTarget(
                                        index, width: width, height: height),
                                    card = UILibrary.card(index, width: width, scroll: scroll)
                                renderer.commands =
                                    UILibrary.draw(
                                        state: state, width: width, height: height, scroll: scroll,
                                        nativeField: false, presentation: p
                                    ).commands
                                let full = try renderer.image(
                                    size: CGSize(width: width, height: height), scale: 1)
                                guard
                                    let cropped = full.cropping(
                                        to: CGRect(
                                            x: card.x, y: card.y, width: card.width,
                                            height: card.height))
                                else { throw RenderError.crop }
                                try writeNavigationPNG(
                                    cropped,
                                    to: output.appendingPathComponent(
                                        "\(pose)-\(theme.rawValue)-\(Int(width)).png"))
                                count += 1
                                if pose.hasPrefix("links-menu") {
                                    try writeNavigationPNG(
                                        full,
                                        to: output.appendingPathComponent(
                                            "\(pose)-full-\(theme.rawValue)-\(Int(width)).png"))
                                    count += 1
                                }
                            }
                        }
                    }
                }
            }
        }
        precondition(count == 96)
        print("Exported \(count) offscreen navigation PNGs; no desktop APIs used.")
    }
    private static func writeNavigationPNG(_ image: CGImage, to url: URL) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw RenderError.write }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.write }
        print(url.path)
    }
}
