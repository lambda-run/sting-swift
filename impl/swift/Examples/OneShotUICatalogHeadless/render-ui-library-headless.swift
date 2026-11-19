import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

/// Deliberately has no application, window, view, focus, event or cursor code.
/// Uses the same shared Metal renderer as the desktop app, into private textures.
@main enum HeadlessCatalogRenderer {
    @MainActor static func main() async {
        do { try await run() } catch {
            FileHandle.standardError.write(
                Data(("Offscreen validation failed: " + String(describing: error) + "\n").utf8))
            exit(1)
        }
    }
    @MainActor private static func run() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--action-details" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderActionDetails(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/action-details",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--activity-feedback" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderActivityFeedback(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/activity-feedback",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--timeline-feedback" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderTimelineFeedback(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/timeline-feedback",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--shared-presentation" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderSharedPresentation(
                to: URL(
                    fileURLWithPath: args.count == 2
                        ? args[1] : "dist/previews/shared-presentation", isDirectory: true),
                device: device)
            return
        }
        if args.first == "--math" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderMath(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/math",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--model-controls" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderModelControls(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/model-controls",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--timeline-views" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderTimelineViews(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/timeline-views",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--date-locales" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderDateLocales(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/date-locales",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--chat-presentation" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderChatPresentation(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/chat-presentation",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--ai-components" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try await renderAIComponents(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/ai-components",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--settings-shortcuts" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderSettingsShortcuts(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/settings-shortcuts",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--editor-workflows" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderEditorWorkflows(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/editor-workflows",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--navigation-parts" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderNavigationParts(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/navigation-parts",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--form-workflows" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderFormWorkflows(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/form-workflows",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--container-ports" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderContainerPorts(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/container-ports",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--showcase-ports" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderShowcasePorts(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/showcase-ports",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--composition-gaps" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderCompositionGaps(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/composition-gaps",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--composite-ports" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderCompositePorts(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/composite-ports",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--data-ports" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderDataPorts(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/data-ports",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--media-ports" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderMediaPorts(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/media-ports",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--layout-ports" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderLayoutPorts(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/layout-ports",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--map-runs" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderMapRuns(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/map-runs",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--pages" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderPages(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/pages",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--overlays" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderOverlayPorts(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/overlays",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--glyphs" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderGlyphs(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/glyphs",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--collaboration" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderCollaboration(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/collaboration",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--diagrams" || args.first == "--rows" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            let output = URL(
                fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/diagrams",
                isDirectory: true)
            if args.first == "--diagrams" {
                try renderDiagrams(to: output, device: device)
            } else {
                try renderRows(to: output, device: device)
            }
            return
        }
        if args.first == "--dates" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderDates(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/dates",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--forms" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderForms(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/forms",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--materials" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderMaterials(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/materials",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--navigation" {
            guard args.count <= 2 else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            try renderNavigation(
                to: URL(
                    fileURLWithPath: args.count == 2 ? args[1] : "dist/previews/navigation",
                    isDirectory: true), device: device)
            return
        }
        if args.first == "--card" {
            guard (2...3).contains(args.count), let index = Int(args[1]),
                (0..<UILibrary.componentCount).contains(index)
            else { usage() }
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderError.deviceUnavailable
            }
            let output = URL(
                fileURLWithPath: args.count == 3 ? args[2] : "dist/previews/card", isDirectory: true
            )
            try renderCard(index, to: output, device: device)
            return
        }
        guard args.count <= 1, args.first?.hasPrefix("--") != true else { usage() }
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw RenderError.deviceUnavailable
        }
        let output = URL(fileURLWithPath: args.first ?? "dist/previews/catalog", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let poses: [(String, Int)] = [
            ("upgrade-free", 112), ("upgrade-limit", 112), ("upgrade-offer", 112),
            ("upgrade-exiting-mid", 112), ("upgrade-pro-mid", 112),
            ("cookie-entering-mid", 113), ("cookie-open", 113), ("cookie-custom", 113),
            ("cookie-saved", 113), ("cookie-exiting-mid", 113),
            ("offline-default", 114), ("offline-retrying-mid", 114), ("offline-back-mid", 114),
            ("offline-hidden", 114),
        ]
        var count = 0
        for theme in [ColorTheme.sting, .light] {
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
                    var time = 10.0, reduced = true
                    let tagsWidth = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
                    state.tagsOverTime.prepare(
                        width: tagsWidth, at: 0, visible: false, reducedMotion: true)
                    let upgradeWidth = max(0, UILibrary.card(112, width: width).width - 40)
                    state.upgradePrompt.prepare(width: upgradeWidth)
                    state.upgradePrompt.advance(at: 0, visible: true, reducedMotion: true)
                    if index == 112, pose != "upgrade-free" {
                        _ = state.upgradePrompt.activate(.newProject, at: 0)
                        _ = state.upgradePrompt.activate(.newProject, at: 0)
                        if pose != "upgrade-limit" {
                            _ = state.upgradePrompt.activate(.newProject, at: 0)
                        }
                        state.upgradePrompt.prepare(width: upgradeWidth)
                        state.upgradePrompt.advance(at: 1, visible: true, reducedMotion: true)
                        if pose == "upgrade-exiting-mid" || pose == "upgrade-pro-mid" {
                            state.upgradePrompt.advance(at: 1, visible: true, reducedMotion: false)
                            _ = state.upgradePrompt.activate(.upgrade, at: 1)
                            time = pose == "upgrade-exiting-mid" ? 1.075 : 1.35
                            reduced = false
                        }
                        state.upgradePrompt.advance(at: time, visible: true, reducedMotion: reduced)
                        state.upgradePrompt.prepare(width: upgradeWidth)
                    } else if index == 113 {
                        let card = UILibrary.card(113, width: width),
                            mock = Rect(20, 76, max(0, card.width - 40), 280)
                        let entering = pose == "cookie-entering-mid"
                        state.cookieConsent.prepare(
                            in: mock, at: 0, visibleFraction: 1, ownerAvailable: true,
                            reducedMotion: !entering)
                        if entering {
                            time = 0.12
                            reduced = false
                        }
                        if pose == "cookie-custom" || pose == "cookie-saved"
                            || pose == "cookie-exiting-mid"
                        {
                            _ = state.cookieConsent.activate("customise", at: 1)
                            state.cookieConsent.prepare(
                                in: mock, at: 1, visibleFraction: 1, ownerAvailable: true,
                                reducedMotion: true)
                            _ = state.cookieConsent.activate("category.analytics", at: 1)
                            state.cookieConsent.consent.reveal("accept", in: mock)
                            if pose != "cookie-custom" {
                                state.cookieConsent.prepare(
                                    in: mock, at: 2, visibleFraction: 1, ownerAvailable: true,
                                    reducedMotion: pose == "cookie-saved")
                                _ = state.cookieConsent.activate("customise", at: 2)
                                if pose == "cookie-exiting-mid" {
                                    time = 2.08
                                    reduced = false
                                }
                            }
                        }
                        state.cookieConsent.prepare(
                            in: mock, at: time, visibleFraction: 1, ownerAvailable: true,
                            reducedMotion: reduced)
                    } else if index == 114 {
                        let bodyWidth = max(0, UILibrary.card(114, width: width).width - 40)
                        state.offlineIndicator.indicator.prepare(width: bodyWidth)
                        _ = state.offlineIndicator.indicator.advance(
                            at: 0, visible: true, reducedMotion: true)
                        if pose == "offline-retrying-mid" {
                            _ = state.offlineIndicator.indicator.retry(at: 1)
                            time = 1.25
                            reduced = false
                        } else if pose == "offline-back-mid" || pose == "offline-hidden" {
                            _ = state.offlineIndicator.indicator.synchronize(
                                online: true, at: 1, reducedMotion: pose == "offline-hidden")
                            if pose == "offline-back-mid" {
                                time = 1.15
                                reduced = false
                            }
                        } else {
                            time = 0
                        }
                        _ = state.offlineIndicator.indicator.advance(
                            at: time, visible: true, reducedMotion: reduced)
                    }
                    p.time = time
                    p.hintTime = time
                    p.reduceMotion = reduced
                    try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: time)) {
                        try UILibrary.withUpgradeHeight(96 + state.upgradePrompt.contentHeight) {
                            let height =
                                UILibrary.contentTop + UILibrary.card(index, width: width).height
                                + 32
                            let scroll = UILibrary.navigationScrollTarget(
                                index, width: width, height: height)
                            let card = UILibrary.card(index, width: width, scroll: scroll)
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
                                        x: card.x, y: card.y, width: card.width, height: card.height
                                    ))
                            else { throw RenderError.crop }
                            let url = output.appendingPathComponent(
                                "\(pose)-\(theme.rawValue)-\(Int(width)).png")
                            guard
                                let destination = CGImageDestinationCreateWithURL(
                                    url as CFURL, UTType.png.identifier as CFString, 1, nil)
                            else { throw RenderError.write }
                            CGImageDestinationAddImage(destination, cropped, nil)
                            guard CGImageDestinationFinalize(destination) else {
                                throw RenderError.write
                            }
                            count += 1
                            print(url.path)
                            if pose == "upgrade-pro-mid" {
                                let fullURL = output.appendingPathComponent(
                                    "\(pose)-full-\(theme.rawValue)-\(Int(width)).png")
                                guard
                                    let fullDestination = CGImageDestinationCreateWithURL(
                                        fullURL as CFURL, UTType.png.identifier as CFString, 1, nil)
                                else { throw RenderError.write }
                                CGImageDestinationAddImage(fullDestination, full, nil)
                                guard CGImageDestinationFinalize(fullDestination) else {
                                    throw RenderError.write
                                }
                                count += 1
                                print(fullURL.path)
                            }
                        }
                    }
                }
            }
        }
        precondition(count == 60)
        print("Exported 60 offscreen PNGs; no desktop APIs used.")
    }
    /// A reusable default-state render path for every current or future card.
    /// Component-specific interactions can be sampled by the fixtures above.
    @MainActor private static func renderCard(_ index: Int, to output: URL, device: MTLDevice)
        throws
    {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for theme in [ColorTheme.sting, .light] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                var state = UILibraryState(), presentation = UILibraryPresentation()
                state.themeLabel = theme.title
                let bodyWidth = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
                state.tagsOverTime.prepare(
                    width: bodyWidth, at: 10, visible: false, reducedMotion: true)
                state.upgradePrompt.prepare(
                    width: max(0, UILibrary.card(112, width: width).width - 40))
                state.upgradePrompt.advance(at: 10, visible: false, reducedMotion: true)
                if index == 113 {
                    let card = UILibrary.card(index, width: width),
                        mock = Rect(20, 76, max(0, card.width - 40), 280)
                    state.cookieConsent.prepare(
                        in: mock, at: 0, visibleFraction: 1, ownerAvailable: true,
                        reducedMotion: true)
                    state.cookieConsent.prepare(
                        in: mock, at: 10, visibleFraction: 1, ownerAvailable: true,
                        reducedMotion: true)
                }
                presentation.time = 10
                presentation.hintTime = 10
                presentation.reduceMotion = true
                try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: 10)) {
                    try UILibrary.withUpgradeHeight(96 + state.upgradePrompt.contentHeight) {
                        let height =
                            UILibrary.contentTop + UILibrary.card(index, width: width).height + 32
                        let scroll = UILibrary.navigationScrollTarget(
                            index, width: width, height: height)
                        let card = UILibrary.card(index, width: width, scroll: scroll)
                        renderer.commands =
                            UILibrary.draw(
                                state: state, width: width, height: height, scroll: scroll,
                                nativeField: false, presentation: presentation
                            ).commands
                        let frame = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard
                            let cropped = frame.cropping(
                                to: CGRect(
                                    x: card.x, y: card.y, width: card.width, height: card.height))
                        else { throw RenderError.crop }
                        let url = output.appendingPathComponent(
                            "component-\(index)-\(theme.rawValue)-\(Int(width)).png")
                        guard
                            let destination = CGImageDestinationCreateWithURL(
                                url as CFURL, UTType.png.identifier as CFString, 1, nil)
                        else { throw RenderError.write }
                        CGImageDestinationAddImage(destination, cropped, nil)
                        guard CGImageDestinationFinalize(destination) else {
                            throw RenderError.write
                        }
                        print(url.path)
                    }
                }
            }
        }
        print("Exported 4 offscreen PNGs; no desktop APIs used.")
    }
    private static func usage() -> Never {
        FileHandle.standardError.write(
            Data(
                "usage: render-ui-library-headless [OUTPUT_DIR]\n       render-ui-library-headless --card INDEX [OUTPUT_DIR]\n       render-ui-library-headless --navigation [OUTPUT_DIR]\n       render-ui-library-headless --materials [OUTPUT_DIR]\n       render-ui-library-headless --forms [OUTPUT_DIR]\n       render-ui-library-headless --dates [OUTPUT_DIR]\n       render-ui-library-headless --diagrams [OUTPUT_DIR]\n       render-ui-library-headless --rows [OUTPUT_DIR]\n       render-ui-library-headless --collaboration [OUTPUT_DIR]\n       render-ui-library-headless --glyphs [OUTPUT_DIR]\n       render-ui-library-headless --overlays [OUTPUT_DIR]\n       render-ui-library-headless --pages [OUTPUT_DIR]\n       render-ui-library-headless --map-runs [OUTPUT_DIR]\n       render-ui-library-headless --layout-ports [OUTPUT_DIR]\n       render-ui-library-headless --media-ports [OUTPUT_DIR]\n       render-ui-library-headless --data-ports [OUTPUT_DIR]\n       render-ui-library-headless --composite-ports [OUTPUT_DIR]\n       render-ui-library-headless --composition-gaps [OUTPUT_DIR]\n       render-ui-library-headless --showcase-ports [OUTPUT_DIR]\n       render-ui-library-headless --editor-workflows [OUTPUT_DIR]\n       render-ui-library-headless --navigation-parts [OUTPUT_DIR]\n       render-ui-library-headless --form-workflows [OUTPUT_DIR]\n       render-ui-library-headless --container-ports [OUTPUT_DIR]\n       render-ui-library-headless --ai-components [OUTPUT_DIR]\n       render-ui-library-headless --chat-presentation [OUTPUT_DIR]\n       render-ui-library-headless --date-locales [OUTPUT_DIR]\n       render-ui-library-headless --timeline-views [OUTPUT_DIR]\n       render-ui-library-headless --model-controls [OUTPUT_DIR]\n       render-ui-library-headless --math [OUTPUT_DIR]\n       render-ui-library-headless --shared-presentation [OUTPUT_DIR]\n       render-ui-library-headless --timeline-feedback [OUTPUT_DIR]\n       render-ui-library-headless --activity-feedback [OUTPUT_DIR]\n       render-ui-library-headless --action-details [OUTPUT_DIR]\nINDEX must be in 0..<\(UILibrary.componentCount).\n"
                    .utf8))
        exit(2)
    }
    enum RenderError: Error { case deviceUnavailable, crop, write }
}
