import StingAppKit
import AppKit
import MetalKit
import ImageIO
import UniformTypeIdentifiers
import StingRender
import OneShotUICatalogSupport
import OneShotUI

@MainActor private final class UILibraryPreviewDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main enum PreviewUILibrary {
    private static func writePNG(_ image: CGImage, to url: URL) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func loopingGIF(at url: URL, frames: Int) throws -> CGImageDestination {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.gif.identifier as CFString, frames, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationSetProperties(
            destination,
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        return destination
    }

    private static func appendGIF(_ image: CGImage, to destination: CGImageDestination, fps: Double)
    {
        CGImageDestinationAddImage(
            destination, image,
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary
        )
    }

    @MainActor static func main() throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--window"
            || (args.isEmpty
                && ((Bundle.main.bundleIdentifier ?? "").hasPrefix("dev.lantos.oneshotui.")
                    || Bundle.main.bundleIdentifier == "run.lambda.sting.uilibraryqa"))
        {
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            let menuBar = NSMenu()
            let appItem = NSMenuItem(title: "OneShot UI", action: nil, keyEquivalent: "")
            let appMenu = NSMenu(title: "OneShot UI")
            let quit = NSMenuItem(
                title: "Quit OneShot UI", action: #selector(NSApplication.terminate(_:)),
                keyEquivalent: "q")
            quit.keyEquivalentModifierMask = .command
            quit.target = app
            appMenu.addItem(quit)
            appItem.submenu = appMenu
            menuBar.addItem(appItem)
            app.mainMenu = menuBar
            let delegate = UILibraryPreviewDelegate()
            app.delegate = delegate
            let controller = try UILibraryWindow()
            controller.window?.collectionBehavior.insert(.fullScreenPrimary)
            controller.showWindow(nil)
            app.activate(ignoringOtherApps: true)
            DispatchQueue.main.async { [weak window = controller.window] in
                guard let window, !window.styleMask.contains(.fullScreen) else { return }
                window.toggleFullScreen(nil)
            }
            withExtendedLifetime((controller, delegate)) { app.run() }
            return
        }
        guard let device = MTLCreateSystemDefaultDevice() else {
            fatalError("A Metal graphics device is required")
        }
        if args.first == "--component-batch-six" {
            try componentBatchSixFrames(
                device: device, output: args.dropFirst().first ?? "dist/component-batch-6/visuals")
            return
        }
        if args.first == "--component-batch-five" {
            try componentBatchFiveFrames(
                device: device,
                output: args.dropFirst().first ?? "dist/component-batch-five/visuals")
            return
        }
        if args.first == "--component-batch-four" {
            try componentBatchFourFrames(
                device: device,
                output: args.dropFirst().first ?? "dist/component-batch-four/visuals")
            return
        }
        if args.first == "--component-batch-three" {
            try componentBatchThreeFrames(
                device: device,
                output: args.dropFirst().first ?? "dist/component-batch-three/visuals")
            return
        }
        if args.first == "--component-batch-two" {
            try componentBatchTwoFrames(
                device: device, output: args.dropFirst().first ?? "dist/component-batch-two/visuals"
            )
            return
        }
        if args.first == "--sankey" {
            try sankeyFrames(device: device, output: args.dropFirst().first ?? "dist/sankey")
            return
        }
        if args.first == "--agents-motion" {
            try agentsFrames(device: device, output: args.dropFirst().first ?? "dist/agents-motion")
            return
        }
        if args.first == "--otp-feedback-motion" {
            try otpFeedbackFrames(
                device: device, output: args.dropFirst().first ?? "dist/otp-feedback")
            return
        }
        if args.first == "--catalog-charts" {
            try catalogFrames(
                device: device, output: args.dropFirst().first ?? "dist/catalog-charts")
            return
        }
        if args.first == "--inference-charts" {
            try inferenceFrames(
                device: device, output: args.dropFirst().first ?? "dist/inference-charts")
            return
        }
        if args.first == "--statistical-charts" {
            try statisticalFrames(
                device: device, output: args.dropFirst().first ?? "dist/statistical-charts")
            return
        }
        if args.first == "--distribution-charts" {
            try distributionFrames(
                device: device, output: args.dropFirst().first ?? "dist/distribution-charts")
            return
        }
        if args.first == "--graphs" {
            try graphFrames(device: device, output: args.dropFirst().first ?? "dist/graphs")
            return
        }
        if args.first == "--explorer" {
            try explorerFrames(device: device, output: args.dropFirst().first ?? "dist/explorer")
            return
        }
        if args.first == "--comparison-charts" {
            try comparisonFrames(
                device: device, output: args.dropFirst().first ?? "dist/comparison-charts")
            return
        }
        if args.first == "--hierarchy" {
            try hierarchyFrames(device: device, output: args.dropFirst().first ?? "dist/hierarchy")
            return
        }
        if args.first == "--additional-charts" {
            try additionalChartFrames(
                device: device, output: args.dropFirst().first ?? "dist/additional-charts")
            return
        }
        if args.first == "--data-cards" {
            try dataCardFrames(device: device, output: args.dropFirst().first ?? "dist/data-cards")
            return
        }
        if args.first == "--compact-charts" {
            try compactChartFrames(
                device: device, output: args.dropFirst().first ?? "dist/compact-charts")
            return
        }
        if args.first == "--status" {
            try statusFrames(device: device, output: args.dropFirst().first ?? "dist/status-port")
            return
        }
        if args.first == "--lists" {
            try listFrames(device: device, output: args.dropFirst().first ?? "dist/lists-port")
            return
        }
        if args.first == "--navigation" {
            try navigationFrames(
                device: device, output: args.dropFirst().first ?? "dist/navigation")
            return
        }
        if args.first == "--context-menu" {
            try contextMenuFrames(
                device: device, output: args.dropFirst().first ?? "dist/context-menu/visuals")
            return
        }
        if args.first == "--hover-motion" {
            try hoverMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/hover/motion")
            return
        }
        if args.first == "--sheet-motion" {
            try sheetMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/sheet/motion")
            return
        }
        if args.first == "--reactions-motion" {
            try reactionMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/reactions")
            return
        }
        if args.first == "--disclosure-motion" {
            try disclosureMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/accordion-glass/motion")
            return
        }
        if args.first == "--forms-motion" {
            try formMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/new-form-inputs/motion")
            return
        }
        if args.first == "--calendar-motion" {
            try calendarMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/calendar-inputs/motion")
            return
        }
        if args.first == "--selection-motion" {
            try selectionMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/input-controls/motion")
            return
        }
        if args.first == "--inputs-motion" {
            try inputMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/inputs/motion")
            return
        }
        if args.first == "--chart-motion" {
            try chartMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/chart-motion/motion")
            return
        }
        if args.first == "--tabs-motion" {
            try tabMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/tabs/motion")
            return
        }
        if args.first == "--table-motion" {
            try tableMotionFrames(
                device: device, output: args.dropFirst().first ?? "dist/lists/motion")
            return
        }
        if args.first == "--motion" {
            try motionFrames(
                device: device, output: args.dropFirst().first ?? "dist/ui-library/motion")
            return
        }
        let output = URL(fileURLWithPath: args.first ?? "dist/ui-library/after", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for theme in [ColorTheme.light, .sting, .paper] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            for width in [390.0, 760, 1120] {
                var cases: [(String, UILibraryState)] = [("default", UILibraryState())]
                var filled = UILibraryState()
                filled.tags = UITagCollection(
                    [
                        "A long label to wrap", "Another long label 2", "Café 👩🏽‍💻",
                        "Another long label 4", "Another long label 5", "Another long label 6",
                    ], maximumCount: 6, maximumLength: 24)
                precondition(filled.tags.values.count == 6)
                filled.labels = UIMultiSelectState(
                    UILibrary.labelOptions, selected: Set(UILibrary.labelOptions.map(\.id)))
                filled.volume = 0
                filled.priceRange = UIRangeSliderValue(
                    lower: 500, upper: 500, range: 0...1000, step: 10)
                filled.focusedValue = "taginput:input.tags"
                filled.tagStatus = "You can add up to 6 tags."
                filled.code.insert("111111", at: 0, paste: true)
                filled.password = "Éclair２!"
                filled.colorDraft = "#12oops"
                filled.colorInvalid = true
                filled.files.items = [
                    UIFileItem(id: "notes", name: "Design notes.md", phase: .ready(2048)),
                    UIFileItem(
                        id: "large", name: "Archive.zip",
                        phase: .failure("File exceeds the size limit.")),
                ]
                filled.skeletonReady = true
                filled.accordion.setMode(.multiple)
                filled.accordion.setOpen(["shared", "keyboard"])
                _ = filled.phone.edit(
                    "+44 7700 900123", selection: NSRange(location: 15, length: 0), original: "",
                    originalSelection: NSRange(location: 0, length: 0))
                _ = filled.currency.edit(
                    "1234567.50", selection: NSRange(location: 10, length: 0), original: "",
                    originalSelection: NSRange(location: 0, length: 0))
                filled.currency.choose(UICurrency.examples[1])
                filled.dueDate = UICivilDate("2026-12-31")
                filled.startTime = UITimeOfDay(minutes: 1425)
                cases.append(("inputs-filled", filled))
                if width == 1120 {
                    var changed = UILibraryState()
                    changed.documentState = .table
                    changed.responseState = .complete
                    changed.contentState = .conversation
                    changed.hexStateIndex = 3
                    changed.editorStateIndex = 2
                    changed.saved = true
                    changed.recovered = true
                    changed.autosave = true
                    changed.chartState = .weeklyChange
                    changed.quantity = 7
                    changed.rating = 4
                    changed.selectedView = 1
                    changed.complete = true
                    changed.runProgress = 1
                    changed.code.insert("123456", at: 0, paste: true)
                    changed.dueDate = UICivilDate("2026-11-12")
                    changed.password = "DemoPass1!"
                    changed.color = UIRGBColor(hex: "#16A34A")!
                    changed.colorDraft = changed.color.hex
                    changed.colorHue = changed.color.hue
                    changed.files.items = [
                        UIFileItem(id: "notes", name: "Notes.md", phase: .ready(1024))
                    ]
                    changed.skeletonReady = true
                    cases.append(("complete", changed))
                    var invalid = UILibraryState()
                    invalid.documentState = .partial
                    invalid.responseState = .failed
                    invalid.hexStateIndex = 4
                    invalid.editorStateIndex = 3
                    invalid.email = "alex@"
                    invalid.validationShown = true
                    invalid.focusedValue = "validate"
                    invalid.chartState = .empty
                    invalid.running = true
                    invalid.runProgress = 0.48
                    invalid.contentState = .loading
                    cases.append(("validation", invalid))
                    var linked = UILibraryState()
                    linked.documentState = .linked
                    linked.chartState = .measurement
                    cases.append(("links", linked))
                    var large = UILibraryState()
                    large.documentState = .large
                    cases.append(("large-document", large))
                }
                for (name, state) in cases {
                    let rows =
                        (UILibrary.componentCount + UILibrary.columns(width: width) - 1)
                        / UILibrary.columns(width: width)
                    // Keep 2x exports under Metal's texture limit as the library grows.
                    let rowsPerPage = UILibrary.contentHeight(width: width) * 2 > 16000 ? 12 : rows
                    let pages = (rows + rowsPerPage - 1) / rowsPerPage
                    for page in 0..<pages {
                        let pageRows = min(rowsPerPage, rows - page * rowsPerPage)
                        let height =
                            UILibrary.contentTop + Double(pageRows)
                            * (UILibrary.cardHeight + UILibrary.cardGap) + 20
                        let scroll =
                            Double(page * rowsPerPage) * (UILibrary.cardHeight + UILibrary.cardGap)
                        renderer.frame = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll)
                        MediaPreviewPainter.apply(
                            to: &renderer.frame,
                            previews: [
                                UILibrary.exampleAudio: MediaPreviewLoader.audio(
                                    source: UILibrary.exampleAudio)
                                    ?? MediaPreview(unavailable: true)
                            ], reduceMotion: true)
                        let source = UILibrary.exampleImage
                        let seeded: [String: DecodedImagePreview]
                        if case .ready(let image) = ImagePreviewLoader.load(source) {
                            seeded = [source: image]
                        } else {
                            seeded = [:]
                        }
                        let previews = ImagePreviewController(preloaded: seeded)
                        previews.update(
                            &renderer.frame, in: NSView(), at: 0, reduceMotion: true,
                            prepare: renderer.prepareImage)
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 2)
                        let suffix = pages > 1 ? "-page-\(page+1)" : ""
                        let path = output.appendingPathComponent(
                            "ui-library-\(theme.rawValue)-\(Int(width))-\(name)\(suffix).png")
                        guard
                            let png = NSBitmapImageRep(cgImage: image).representation(
                                using: .png, properties: [:])
                        else { throw CocoaError(.fileWriteUnknown) }
                        try png.write(to: path)
                        print(path.path)
                    }
                }
            }
        }
    }

    /// Independent card crops keep the full-width map, waterfall and diagram readable.
    /// Synthetic clocks and seeded inputs make every theme/viewport replay identical.
    @MainActor static func agentsFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 1280.0, false), (.sting, 1280.0, false), (.light, 390.0, false),
            (.light, 1280.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            for (cardIndex, key) in [(88, "transit"), (89, "trace"), (90, "subscription")] {
                var state = UILibraryState(), motion = ControlMotion()
                state.agents.transit = UITransitSimulation(seed: 1)
                state.agents.transit.fire(.feature)
                state.agents.transit.fire(.purchase)
                state.agents.transit.fire(.intake)
                state.agents.transit.step(seconds: 10)
                state.agents.transit.synchronize(hostTime: 0)
                state.agents.startupStage = 2
                state.agents.traceSeen = true
                state.agents.trace.speed = 4
                state.agents.trace.replay(at: 0, reducedMotion: reduced)
                let height =
                    UILibrary.contentTop + UILibrary.card(cardIndex, width: width).height + 32
                let
                    scroll = UILibrary.navigationScrollTarget(
                        cardIndex, width: width, height: height),
                    card = UILibrary.card(cardIndex, width: width, scroll: scroll)
                let name = "agents-\(key)-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")"
                let gif = try loopingGIF(
                    at: directory.appendingPathComponent(name + ".gif"), frames: 96)
                for index in 0..<96 {
                    let time = Double(index) / 24, traceTime = time * 3
                    if index == 16 {
                        state.agents.transit.fire(.regression)
                        state.focusedValue = "agent.transit.fire.regression"
                    }
                    if index == 20 {
                        state.agents.selectedStation = "Human"
                        state.agents.trace.select("ws2")
                    }
                    if index == 36 {
                        state.agents.transit.paused = true
                        _ = state.agents.trace.toggle("res")
                    }
                    if index == 44 { state.agents.transit.step(seconds: 0.5) }
                    if index == 48 {
                        state.agents.transit.paused = false
                        state.agents.traceFailure = true
                        state.agents.trace = .example(failure: true)
                        state.agents.trace.speed = 4
                        state.agents.trace.replay(at: traceTime, reducedMotion: reduced)
                    }
                    if index == 64, let approval = state.agents.transit.approvals.first {
                        _ = state.agents.transit.resolve(tokenID: approval.id, decision: .approve)
                    }
                    if index == 72 {
                        state.agents.selectedJob =
                            state.agents.transit.jobs.first(where: { !$0.done })?.id
                        state.agents.trace.selectAnnotation("retry")
                    }
                    if index == 84, let approval = state.agents.transit.approvals.first {
                        _ = state.agents.transit.resolve(tokenID: approval.id, decision: .reject)
                    }
                    if let event = [
                        4: "signup", 22: "add card", 40: "payment fails", 58: "pause", 76: "resume",
                    ][index] {
                        _ = state.subscription.send(event, at: time)
                        if cardIndex == 90 { state.focusedValue = "subscription.event." + event }
                    }
                    // Reduced-motion panels step at 8 Hz; they never run a hidden animation timer.
                    if !reduced || index % 3 == 0 { state.agents.transit.advance(hostTime: time) }
                    state.agents.trace.advance(at: traceTime, reducedMotion: reduced)
                    if width < 640 {
                        let fraction = min(1, max(0, (Double(index) - 32) / 40)),
                            pan =
                                reduced
                                ? (index >= 52 ? 1.0 : 0) : fraction * fraction * (3 - 2 * fraction)
                        state.agents.mapHorizontal =
                            UIAgentTransitMap.layout(
                                in: UILibrary.transitBody(width: width, scroll: scroll)
                            ).maxHorizontalOffset * pan
                        state.subscriptionHorizontal =
                            UISubscriptionDiagram.layout(
                                in: UILibrary.subscriptionBody(width: width, scroll: scroll)
                            ).maxHorizontal * pan
                        let trace = UILibrary.traceBody(width: width, scroll: scroll)
                        state.agents.traceHorizontal =
                            state.agents.trace.layout(in: trace).horizontalMaximum * pan
                    }
                    if index == 80 {
                        state.agents.trace.select("wp")
                        let body = UILibrary.traceBody(width: width, scroll: scroll)
                        state.agents.traceHorizontal = state.agents.trace.revealSelectedHorizontal(
                            in: body, horizontal: state.agents.traceHorizontal)
                    }
                    motion.beginFrame(at: time, reducedMotion: reduced)
                    var presentation = UILibraryPresentation(
                        state: state, at: time, motion: &motion, reduceMotion: reduced)
                    for entry in state.agents.trace.entries {
                        presentation.traceCollapse[entry.span.id] = min(
                            1,
                            max(
                                0,
                                motion.value(
                                    state.agents.trace.closed.contains(entry.span.id) ? 0 : 1,
                                    for: "trace.collapse." + entry.span.id, style: .gentle)))
                    }
                    renderer.frame = UILibrary.draw(
                        state: state, width: width, height: height, scroll: scroll,
                        presentation: presentation)
                    motion.endFrame()
                    let full = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    guard
                        let image = full.cropping(
                            to: CGRect(x: card.x, y: card.y, width: card.width, height: card.height)
                        )
                    else { throw CocoaError(.fileReadCorruptFile) }
                    appendGIF(image, to: gif, fps: 24)
                    if [0, 30, 60, 95].contains(index) {
                        try writePNG(
                            image, to: directory.appendingPathComponent(name + "-\(index).png"))
                    }
                }
                guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
                print(name)
            }
        }
    }

    @MainActor static func otpFeedbackFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, reduced) in [(ColorTheme.sting, false), (.light, false), (.sting, true)] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion(), code = UIOneTimeCode()
            code.insert("123453", at: 0, paste: true)
            state.updateCode(code, completedAttempt: true, at: 0)
            state.focusedValue = "otp.5"
            let width = 640.0, height = 560.0,
                scroll = UILibrary.card(30, width: width).y - UILibrary.contentTop,
                card = UILibrary.card(30, width: width, scroll: scroll)
            let name = "wrong-code-\(theme.rawValue)\(reduced ? "-reduced":"")"
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 60)
            for frame in 0..<60 {
                let time = Double(frame) / 30
                if frame == 30 { state.updateCode(code, completedAttempt: true, at: time) }
                motion.beginFrame(at: time, reducedMotion: reduced)
                let presentation = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll,
                    presentation: presentation)
                motion.endFrame()
                let full = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                guard
                    let image = full.cropping(
                        to: CGRect(x: card.x, y: card.y, width: card.width, height: card.height))
                else { throw CocoaError(.fileReadCorruptFile) }
                appendGIF(image, to: gif, fps: 30)
                if frame == 3 || frame == 15 {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(frame).png"))
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    /// The four final catalog specimens stay in one fixed viewport, independent of
    /// future additions to the gallery. Frame time and live events are deterministic.
    @MainActor static func catalogFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 1280.0, false), (.sting, 1280.0, false), (.light, 390.0, false),
            (.light, 1280.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            state.compactSeen = Dictionary(
                uniqueKeysWithValues: UILibrary.catalogKeys.map { ($0, 0) })
            let name = "catalog-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")",
                height = width < 1120 ? 2100.0 : 1240.0
            let scroll = galleryScroll(endingAt: 87, width: width, height: height)
            state.catalog.prepareTree(
                in: UILibrary.catalogBody(84, width: width, scroll: scroll), at: 0, seen: nil,
                reduced: reduced)
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                if index == 12 {
                    state.catalog.selected = [
                        "catalog.treemap": 0, "catalog.forecast": 29, "catalog.combo": 3,
                        "catalog.sparks": 1,
                    ]
                }
                if index == 16 {
                    state.catalog.changeRange(7, at: time)
                    state.focusedValue = "catalog.forecast.range.7"
                }
                if index == 20 {
                    state.catalog.mutateTree("grow", at: time, seen: 0, reduced: reduced)
                }
                if index == 24 {
                    state.catalog.selected["catalog.forecast"] = 6
                    state.catalog.selected["catalog.sparks"] = 5
                }
                if index == 40 {
                    state.catalog.changeRange(90, at: time)
                    state.focusedValue = "catalog.forecast.range.90"
                }
                if index == 44 {
                    state.catalog.mutateTree("shuffle", at: time, seen: 0, reduced: reduced)
                    state.catalog.live = false
                    state.focusedValue = "catalog.sparks.live"
                }
                if index == 48 {
                    state.catalog.selected["catalog.forecast"] = 89
                    state.catalog.selected["catalog.sparks"] = 7
                }
                if index == 56 {
                    state.catalog.treemapAuto = true
                    state.focusedValue = "catalog.treemap.auto"
                }
                if index == 60 {
                    state.catalog.live = true
                    state.focusedValue = "catalog.sparks.live"
                }
                if index == 68 {
                    state.catalog.changeRange(30, at: time)
                    state.compactSeen["combo"] = time
                    state.compactSeen["sparks"] = time
                    state.catalog.selected["catalog.combo"] = nil
                    state.catalog.selected["catalog.sparks"] = nil
                    state.focusedValue = "catalog.combo.replay"
                }
                if index == 72 {
                    if state.catalog.treemapAuto {
                        state.catalog.autoTree(at: time, seen: 0, reduced: reduced)
                    }
                    state.catalog.selected["catalog.forecast"] =
                        state.catalog.forecast.rows.count - 1
                    state.catalog.selected["catalog.sparks"] = 8
                }
                if index == 88 {
                    state.catalog.treemapAuto = false
                    state.focusedValue = "catalog.treemap.auto"
                }
                if index > 0, index % 16 == 0, state.catalog.live {
                    state.catalog.tick(at: time, reduced: reduced)
                }
                motion.beginFrame(at: time, reducedMotion: reduced)
                var presentation = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                if UILibrary.sidebarWidth(width) > 0 {
                    let selection = UILibrary.navigationSelection(
                        state, width: width, height: height, scroll: scroll)
                    for group in UILibrary.navigationGroups {
                        presentation.navigationProgress[group.id] =
                            group.id == selection?.groupID ? 1 : 0
                    }
                    let body = UILibrary.sidebarRect(width: width, height: height)
                    state.navigationScroll = UIScrollNavigation.reveal(
                        selection?.itemID, in: UILibrary.navigationGroups, height: body.height,
                        scroll: state.navigationScroll, progress: presentation.navigationProgress)
                    presentation.navigationSelectionY = UIScrollNavigation.selectionY(
                        UILibrary.navigationGroups, selected: selection?.itemID,
                        progress: presentation.navigationProgress)
                }
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll,
                    presentation: presentation)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [0, 16, 30, 60, 95].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                    if index == 30 {
                        for (i, key) in UILibrary.catalogKeys.enumerated() {
                            let r = UILibrary.card(84 + i, width: width, scroll: scroll)
                            guard
                                let crop = image.cropping(
                                    to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
                            else { throw CocoaError(.fileReadCorruptFile) }
                            try writePNG(
                                crop,
                                to: directory.appendingPathComponent(name + "-" + key + ".png"))
                        }
                    }
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func inferenceFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 1280.0, false), (.sting, 1280.0, false), (.light, 390.0, false),
            (.light, 1280.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            state.compactSeen = Dictionary(
                uniqueKeysWithValues: UILibrary.inferenceKeys.map { ($0, 0) })
            let name = "inference-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")",
                height = width < 1120 ? 1480.0 : 1100.0
            let scroll = galleryScroll(endingAt: 83, width: width, height: height)
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                if index == 20 {
                    state.statistics.selected = [
                        "stat.regression": 20, "stat.forest": 6, "stat.polar": 0,
                    ]
                }
                if index == 36 {
                    state.statistics.prediction = false
                    state.statistics.selected["stat.regression"] = 32
                    state.statistics.selected["stat.forest"] = 1
                }
                if index == 52 {
                    state.statistics.resampleRegression(at: time, seen: 0, reduced: reduced)
                    state.statistics.resampleForest(at: time, seen: 0, reduced: reduced)
                }
                if index == 68 {
                    state.statistics.prediction = true
                    state.statistics.selected = [:]
                    state.compactSeen["polar"] = time
                }
                motion.beginFrame(at: time, reducedMotion: reduced)
                var presentation = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                if UILibrary.sidebarWidth(width) > 0 {
                    let selection = UILibrary.navigationSelection(
                        state, width: width, height: height, scroll: scroll)
                    for group in UILibrary.navigationGroups {
                        presentation.navigationProgress[group.id] =
                            group.id == selection?.groupID ? 1 : 0
                    }
                    let body = UILibrary.sidebarRect(width: width, height: height)
                    state.navigationScroll = UIScrollNavigation.reveal(
                        selection?.itemID, in: UILibrary.navigationGroups, height: body.height,
                        scroll: state.navigationScroll, progress: presentation.navigationProgress)
                    presentation.navigationSelectionY = UIScrollNavigation.selectionY(
                        UILibrary.navigationGroups, selected: selection?.itemID,
                        progress: presentation.navigationProgress)
                }
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll,
                    presentation: presentation)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [0, 16, 30, 60, 95].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                    if index == 30 {
                        for (i, key) in UILibrary.inferenceKeys.enumerated() {
                            let r = UILibrary.card(81 + i, width: width, scroll: scroll)
                            guard
                                let crop = image.cropping(
                                    to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
                            else { throw CocoaError(.fileReadCorruptFile) }
                            try writePNG(
                                crop,
                                to: directory.appendingPathComponent(name + "-" + key + ".png"))
                        }
                    }
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func statisticalFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 1280.0, false), (.sting, 1280.0, false), (.light, 390.0, false),
            (.light, 1280.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            state.compactSeen = Dictionary(
                uniqueKeysWithValues: UILibrary.statisticsKeys.map { ($0, 0) })
            let name = "statistical-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")",
                height = width < 1120 ? 1480.0 : 1100.0
            let scroll = galleryScroll(endingAt: 80, width: width, height: height)
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                if index == 20 {
                    state.statistics.selected = [
                        "stat.errors": 1, "stat.box": 2, "stat.density": 8,
                    ]
                }
                if index == 36 {
                    state.statistics.changeErrors(mode: .sd, at: time, seen: 0, reduced: reduced)
                    state.statistics.boxMode = .violin
                    state.statistics.changeDensity(bins: 6, at: time, seen: 0, reduced: reduced)
                }
                if index == 52 {
                    state.statistics.changeErrors(
                        resample: true, at: time, seen: 0, reduced: reduced)
                    state.statistics.resampleBoxes(at: time, seen: 0, reduced: reduced)
                    state.statistics.changeDensity(
                        resample: true, at: time, seen: 0, reduced: reduced)
                }
                if index == 68 {
                    state.statistics.selected = [:]
                    state.statistics.boxMode = .both
                    state.statistics.changeErrors(
                        mode: .confidence95, at: time, seen: 0, reduced: reduced)
                    state.statistics.changeDensity(bins: 40, at: time, seen: 0, reduced: reduced)
                }
                motion.beginFrame(at: time, reducedMotion: reduced)
                var presentation = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                if UILibrary.sidebarWidth(width) > 0 {
                    let selection = UILibrary.navigationSelection(
                        state, width: width, height: height, scroll: scroll)
                    for group in UILibrary.navigationGroups {
                        presentation.navigationProgress[group.id] =
                            group.id == selection?.groupID ? 1 : 0
                    }
                    let body = UILibrary.sidebarRect(width: width, height: height)
                    state.navigationScroll = UIScrollNavigation.reveal(
                        selection?.itemID, in: UILibrary.navigationGroups, height: body.height,
                        scroll: state.navigationScroll, progress: presentation.navigationProgress)
                    presentation.navigationSelectionY = UIScrollNavigation.selectionY(
                        UILibrary.navigationGroups, selected: selection?.itemID,
                        progress: presentation.navigationProgress)
                }
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll,
                    presentation: presentation)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [0, 16, 30, 60, 95].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                    if index == 30 {
                        for (i, key) in UILibrary.statisticsKeys.enumerated() {
                            let r = UILibrary.card(78 + i, width: width, scroll: scroll)
                            guard
                                let crop = image.cropping(
                                    to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
                            else { throw CocoaError(.fileReadCorruptFile) }
                            try writePNG(
                                crop,
                                to: directory.appendingPathComponent(name + "-" + key + ".png"))
                        }
                    }
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func distributionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 1280.0, false), (.sting, 1280.0, false), (.light, 390.0, false),
            (.light, 1280.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            state.compactSeen = Dictionary(
                uniqueKeysWithValues: UILibrary.distributionKeys.map { ($0, 0) })
            let name = "distribution-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")",
                height = width < 1120 ? 1480.0 : 1100.0
            let scroll = galleryScroll(endingAt: 77, width: width, height: height)
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                if index == 28 {
                    state.moreSelected = [
                        "more.stacked": 3, "more.histogram": 8, "more.candles": 10,
                    ]
                }
                if index == 52 {
                    state.moreSelected = [
                        "more.stacked": 7, "more.histogram": 17, "more.candles": 21,
                    ]
                }
                if index == 68 {
                    state.moreSelected = [:]
                    state.compactSeen = Dictionary(
                        uniqueKeysWithValues: UILibrary.distributionKeys.map { ($0, time) })
                }
                motion.beginFrame(at: time, reducedMotion: reduced)
                var presentation = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                if UILibrary.sidebarWidth(width) > 0 {
                    let selection = UILibrary.navigationSelection(
                        state, width: width, height: height, scroll: scroll)
                    for group in UILibrary.navigationGroups {
                        presentation.navigationProgress[group.id] =
                            group.id == selection?.groupID ? 1 : 0
                    }
                    let body = UILibrary.sidebarRect(width: width, height: height)
                    state.navigationScroll = UIScrollNavigation.reveal(
                        selection?.itemID, in: UILibrary.navigationGroups, height: body.height,
                        scroll: state.navigationScroll, progress: presentation.navigationProgress)
                    presentation.navigationSelectionY = UIScrollNavigation.selectionY(
                        UILibrary.navigationGroups, selected: selection?.itemID,
                        progress: presentation.navigationProgress)
                }
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll,
                    presentation: presentation)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [0, 16, 40, 60, 95].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                    if index == 40 {
                        for (i, key) in UILibrary.distributionKeys.enumerated() {
                            let r = UILibrary.card(75 + i, width: width, scroll: scroll)
                            guard
                                let crop = image.cropping(
                                    to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
                            else { throw CocoaError(.fileReadCorruptFile) }
                            try writePNG(
                                crop,
                                to: directory.appendingPathComponent(name + "-" + key + ".png"))
                        }
                    }
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    static func galleryScroll(endingAt index: Int, width: Double, height: Double) -> Double {
        let card = UILibrary.card(index, width: width)
        return min(
            max(0, UILibrary.contentHeight(width: width) - height),
            max(0, card.y + card.height + UILibrary.cardGap + 20 - height))
    }

    /// Thirty-six bounded, deterministic snapshots. These poses use the same
    /// prepared source fixtures as the native gallery, with no timer, provider,
    /// clipboard write or external action. Citation crops include global overlays.
    @MainActor static func componentBatchThreeFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let poses: [(String, Int)] = [
            ("diff-unified", 102), ("diff-split", 102),
            ("citations-source-1", 101), ("citations-source-3", 101),
            ("permission-ask", 100), ("permission-preview", 100), ("permission-edit", 100),
            ("permission-sent", 100), ("permission-undone", 100),
        ]
        var exported = 0
        for theme in [ColorTheme.sting, .light] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            for width in [390.0, 1280.0] {
                for (name, index) in poses {
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    switch name {
                    case "diff-split":
                        _ = state.diff.select(.split, at: 0)
                    case "citations-source-1", "citations-source-3":
                        let body = UILibrary.citationsBody(width: width)
                        state.citations.prepare(width: body.width, viewportWidth: width)
                        let selected = name == "citations-source-1" ? 0 : 2
                        state.citations.items[selected].activate(at: 0)
                        state.focusedValue = "citation.\(selected)"
                    case "permission-preview":
                        _ = state.permissionRequest.togglePreview()
                    case "permission-edit":
                        _ = state.permissionRequest.beginEditing(at: 0)
                        state.focusedValue = "permission.request.subject"
                    case "permission-sent", "permission-undone":
                        guard
                            let request = state.permissionRequest.beginDecision(
                                allowed: true, at: 0)
                        else {
                            preconditionFailure(
                                "The authored permission fixture must allow its initial request")
                        }
                        _ = state.permissionRequest.updateProgress(
                            .init(sent: 12, total: 12), for: request, at: 9)
                        _ = state.permissionRequest.resolve(request, outcome: .settled(nil), at: 9)
                        if name == "permission-undone" {
                            guard let undo = state.permissionRequest.beginUndo(at: 9.2) else {
                                preconditionFailure(
                                    "The sent snapshot must retain its authored undo window")
                            }
                            _ = state.permissionRequest.resolve(
                                undo, outcome: .settled(true), at: 9.7)
                        }
                        _ = state.permissionRequest.advance(at: 10)
                    default: break
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = 10
                    presentation.hintTime = 10
                    presentation.reduceMotion = true
                    presentation.permissionAlwaysPosition = state.permissionRequest.always ? 1 : 0
                    // Reserve room above citations so source1 can appear outside
                    // its card, as in the live global overlay stage.
                    let overlayRoom = index == 101 ? 128.0 : 0
                    let height =
                        UILibrary.contentTop + overlayRoom
                        + UILibrary.card(index, width: width).height + 32
                    let normalScroll = UILibrary.navigationScrollTarget(
                        index, width: width, height: height)
                    let scroll = max(0, normalScroll - overlayRoom)
                    let card = UILibrary.card(index, width: width, scroll: scroll)
                    renderer.frame = UILibrary.draw(
                        state: state, width: width, height: height, scroll: scroll,
                        nativeField: false, presentation: presentation)
                    var crop = card
                    if index == 101 {
                        guard
                            let preview = renderer.frame.hits.first(where: {
                                $0.value.hasPrefix("citation.") && $0.value.hasSuffix(".preview")
                            })
                        else {
                            preconditionFailure(
                                "A pinned citation snapshot must include its global preview")
                        }
                        let left = min(crop.x, preview.rect.x) - 8,
                            top = min(crop.y, preview.rect.y) - 8
                        let right =
                            max(crop.x + crop.width, preview.rect.x + preview.rect.width) + 8
                        let bottom =
                            max(crop.y + crop.height, preview.rect.y + preview.rect.height) + 8
                        crop = Rect(left, top, right - left, bottom - top).clipped(
                            to: Rect(0, 0, width, height))
                    }
                    let full = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    guard
                        let image = full.cropping(
                            to: CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height)
                        )
                    else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let poseName =
                        name == "diff-split" && width < 560 ? "diff-split-forced-unified" : name
                    let url = directory.appendingPathComponent(
                        "\(poseName)-\(theme.rawValue)-\(Int(width))-reduced.png")
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            url as CFURL, UTType.png.identifier as CFString, 1, nil)
                    else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    CGImageDestinationAddImage(destination, image, nil)
                    guard CGImageDestinationFinalize(destination) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    exported += 1
                    print(url.path)
                }
            }
        }
        precondition(exported == 36)
        print(
            "Exported 36 deterministic batch-three PNGs at 390/1280 in Sting/Light with Reduce Motion."
        )
    }

    @MainActor static func componentBatchSixFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let poses: [(String, Int)] =
            UITagsOverTime.View.allCases.map { ("tags-" + $0.rawValue, 109) } + [
                ("ghost-completion", 110), ("ghost-accepted-mid", 110), ("suggested-idle", 111),
                ("suggested-rewriting-mid", 111), ("suggested-review", 111),
                ("suggested-applied-mid", 111),
            ]
        var exported = 0
        for theme in [ColorTheme.sting, .light] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            for width in [390.0, 1280.0] {
                for (name, index) in poses {
                    var state = UILibraryState(), time = 10.0, reduced = true
                    state.themeLabel = theme.title
                    let tagsWidth = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
                    state.tagsOverTime.prepare(
                        width: tagsWidth, at: 0, visible: false, reducedMotion: true)
                    if index == 109 {
                        let raw = String(name.dropFirst(5)),
                            view = UITagsOverTime.View(rawValue: raw)!
                        state.tagsOverTime.setView(view, at: 0)
                        if [UITagsOverTime.View.rollup, .dots, .journal].contains(view) {
                            state.tagsOverTime.setBusy(true, at: 0)
                        }
                        state.tagsOverTime.prepare(
                            width: tagsWidth, at: time, visible: true, reducedMotion: true)
                    } else if index == 110, name == "ghost-accepted-mid" {
                        _ = state.ghostText.accept(at: 0)
                        state.ghostText.advance(at: 0.08, visible: true, reducedMotion: false)
                        time = 0.08
                        reduced = false
                    } else if index == 111 {
                        state.suggestedEdit.prepare(width: tagsWidth)
                        if name != "suggested-idle",
                            let request = state.suggestedEdit.beginRequest(at: 0)
                        {
                            state.suggestedEdit.advance(at: 0, visible: true)
                            if name == "suggested-rewriting-mid" {
                                time = 0.4
                                reduced = false
                            } else {
                                _ = state.suggestedEdit.resolve(
                                    request, outcome: .success(UILibrary.suggestedEditAfter),
                                    at: 0.8)
                                if name == "suggested-applied-mid" {
                                    _ = state.suggestedEdit.decide(accept: true, at: 0.9)
                                    time = 1.05
                                    reduced = false
                                }
                            }
                            state.suggestedEdit.prepare(width: tagsWidth)
                            state.suggestedEdit.advance(
                                at: time, visible: true, reducedMotion: reduced)
                        }
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    presentation.reduceMotion = reduced
                    try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: time)) {
                        let height =
                            UILibrary.contentTop + UILibrary.card(index, width: width).height + 32
                        let scroll = UILibrary.navigationScrollTarget(
                            index, width: width, height: height)
                        let card = UILibrary.card(index, width: width, scroll: scroll)
                        renderer.frame = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            nativeField: false, presentation: presentation)
                        let full = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard
                            let image = full.cropping(
                                to: CGRect(
                                    x: card.x, y: card.y, width: card.width, height: card.height))
                        else { throw CocoaError(.fileReadCorruptFile) }
                        let url = directory.appendingPathComponent(
                            "\(name)-\(theme.rawValue)-\(Int(width)).png")
                        guard
                            let destination = CGImageDestinationCreateWithURL(
                                url as CFURL, UTType.png.identifier as CFString, 1, nil)
                        else { throw CocoaError(.fileWriteUnknown) }
                        CGImageDestinationAddImage(destination, image, nil)
                        guard CGImageDestinationFinalize(destination) else {
                            throw CocoaError(.fileWriteUnknown)
                        }
                        exported += 1
                        print(url.path)
                    }
                }
            }
        }
        precondition(exported == 56)
        print(
            "Exported56 batch-six native PNGs: eight tag views and ghost/suggested states at390/1280 in Sting/Light."
        )
    }

    @MainActor static func componentBatchFiveFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let poses: [(String, Int)] = [
            ("month-year-default", 106), ("magnets-default", 107), ("magnets-captured-mid", 107),
            ("magnets-inside", 107), ("signature-empty", 108), ("signature-rejected-mid", 108),
            ("signature-ink", 108), ("signature-confirmed-mid", 108),
        ]
        func save(_ image: CGImage, _ name: String) throws {
            let url = directory.appendingPathComponent(name + ".png")
            guard
                let destination = CGImageDestinationCreateWithURL(
                    url as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else {
                throw CocoaError(.fileWriteUnknown)
            }
            print(url.path)
        }
        for theme in [ColorTheme.sting, .light] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            for width in [390.0, 1280.0] {
                for (name, index) in poses {
                    var state = UILibraryState(), time = 10.0, reduced = true
                    state.themeLabel = theme.title
                    if index == 107 {
                        state.magnetSliders.advance(at: 0, visible: true, reducedMotion: false)
                        if name == "magnets-captured-mid" {
                            let track = UILibrary.magnetSliderLayout("volume", width: width).track
                            _ = state.magnetSliders.volume.beginDrag(
                                rawValue: 99, pixels: track.width, at: 0)
                            time = 0.12
                            reduced = false
                        } else if name == "magnets-inside" {
                            _ = state.magnetSliders.setPull(.inside)
                            _ = state.magnetSliders.volume.setValue(55, at: 0, reducedMotion: true)
                        }
                        state.magnetSliders.advance(at: time, visible: true, reducedMotion: reduced)
                    } else if index == 108 {
                        let body = UILibrary.signaturePadBody(width: width),
                            pad = state.signaturePad.layout(in: body).pad
                        state.signaturePad.prepare(width: pad.width, height: pad.height)
                        if name == "signature-rejected-mid" {
                            _ = state.signaturePad.confirm(at: 0, using: { _ in true })
                            time = 0.085
                            reduced = false
                        } else if name == "signature-ink" || name == "signature-confirmed-mid" {
                            _ = state.signaturePad.beginPointer(
                                x: pad.x + pad.width * 0.15, y: pad.y + 105, in: pad, at: 0)
                            for i in 1...48 {
                                let f = Double(i) / 48, x = pad.x + pad.width * (0.15 + f * 0.7)
                                let y = pad.y + 100 - sin(f * Double.pi * 5) * 25 - f * 18
                                _ = state.signaturePad.movePointer(
                                    x: x, y: y, in: pad, at: Double(i) * 0.012)
                            }
                            state.signaturePad.endPointer()
                            if name == "signature-confirmed-mid" {
                                _ = state.signaturePad.confirm(at: 0.6, using: { _ in true })
                                time = 0.75
                                reduced = false
                            }
                        }
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    presentation.reduceMotion = reduced
                    let height =
                        UILibrary.contentTop + UILibrary.card(index, width: width).height + 32
                    let scroll = UILibrary.navigationScrollTarget(
                        index, width: width, height: height)
                    let card = UILibrary.card(index, width: width, scroll: scroll)
                    renderer.frame = UILibrary.draw(
                        state: state, width: width, height: height, scroll: scroll,
                        nativeField: false, presentation: presentation)
                    let full = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    guard
                        let image = full.cropping(
                            to: CGRect(x: card.x, y: card.y, width: card.width, height: card.height)
                        )
                    else { throw CocoaError(.fileReadCorruptFile) }
                    try save(image, "\(name)-\(theme.rawValue)-\(Int(width))")
                }
            }
            for view in ["months", "years"] {
                var picker = UILibraryMonthYearState().pickers[0]
                _ = picker.open()
                if view == "years" { _ = picker.activate(.title) }
                var list = DisplayList(width: 276, height: 256)
                picker.drawPanel(in: Rect(0, 0, 276, 256), into: &list)
                renderer.frame = list
                try save(
                    renderer.image(size: CGSize(width: 276, height: 256), scale: 2),
                    "month-year-panel-\(view)-\(theme.rawValue)")
            }
        }
        print(
            "Exported 36 batch-five native PNGs: cards at390/1280 in Sting/Light, finite motion samples and month/year panels."
        )
    }

    /// Native card snapshots, including sampled motion rather than replacing
    /// animated specimens with their settled Reduce Motion presentation.
    @MainActor static func componentBatchFourFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let poses: [(String, Int)] = [
            ("sources-default", 103), ("sources-expanded-linked", 103),
            ("motion-spring-mid", 104), ("motion-bounce-080-mid", 104),
            ("motion-ease-mid", 104), ("motion-reduced-settled", 104),
            ("carousel-slide-0", 105), ("carousel-slide-2", 105), ("carousel-last", 105),
        ]
        let carousel = UILibrary.carouselFixture()
        let imageSources = carousel.slides.compactMap(\.imagePath)
        var decoded: [String: DecodedImagePreview] = [:]
        for source in imageSources {
            guard case .ready(let image) = ImagePreviewLoader.load(source) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: source])
            }
            decoded[source] = image
        }
        var exported = 0
        for theme in [ColorTheme.sting, .light] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var imageKeys: [String: String] = [:]
            for (index, source) in imageSources.enumerated() {
                let key = "component-batch-four.carousel.\(index)"
                renderer.prepareImage(decoded[source]!.pixels, key: key)
                imageKeys[source] = key
            }
            for width in [390.0, 1280.0] {
                for (name, index) in poses {
                    var state = UILibraryState(), time = 10.0, reduced = true
                    state.themeLabel = theme.title
                    if index == 103 {
                        state.sourcesPanel = UILibrary.sourcesPanelFixture()
                        state.sourcesPanel.prepare(
                            width: UILibrary.sourcesPanelBody(width: width).width)
                        if name == "sources-expanded-linked" {
                            _ = state.sourcesPanel.activateCitation(1, at: 0, reducedMotion: true)
                            state.focusedValue = "sources.panel.citation.1"
                        }
                        state.sourcesPanel.advance(at: 10, reducedMotion: true)
                    } else if index == 104 {
                        let ease = name == "motion-ease-mid",
                            highBounce = name == "motion-bounce-080-mid"
                        state.motionPlayground = UIMotionPlayground(
                            type: ease ? .ease : .spring, bounce: highBounce ? 0.8 : 0.25,
                            duration: highBounce ? 0.6 : 0.45)
                        reduced = name == "motion-reduced-settled"
                        time = reduced ? 10 : (ease ? 0.075 : 0.12)
                        _ = state.motionPlayground.advance(
                            at: 0, visible: true, reducedMotion: reduced)
                        _ = state.motionPlayground.replay(at: 0, reducedMotion: reduced)
                        _ = state.motionPlayground.advance(
                            at: time, visible: true, reducedMotion: reduced)
                        if highBounce { precondition(state.motionPlayground.bounce == 0.8) }
                    } else {
                        state.carousel = carousel
                        state.carousel.prepare(
                            width: UILibrary.carouselBody(width: width).width, compact: width < 640)
                        state.carousel.advance(at: 0, visible: true, reducedMotion: true)
                        let selected =
                            name == "carousel-last"
                            ? carousel.slides.count - 1 : (name == "carousel-slide-2" ? 2 : 0)
                        _ = state.carousel.select(selected, at: 0, reducedMotion: true)
                        state.carousel.advance(at: 10, visible: true, reducedMotion: true)
                        precondition(state.carousel.selectedIndex == selected)
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    presentation.reduceMotion = reduced
                    // In particular, the stacked narrow Motion specimen is taller
                    // than the native viewport; capture its complete actual card.
                    let height =
                        UILibrary.contentTop + UILibrary.card(index, width: width).height + 32
                    let scroll = UILibrary.navigationScrollTarget(
                        index, width: width, height: height)
                    let card = UILibrary.card(index, width: width, scroll: scroll)
                    renderer.frame = UILibrary.draw(
                        state: state, width: width, height: height, scroll: scroll,
                        nativeField: false, presentation: presentation)
                    renderer.frame.commands = renderer.frame.commands.map { command in
                        if case .image(let frame, let source) = command, let key = imageKeys[source]
                        {
                            return .preparedImage(frame, key, 1)
                        }
                        return command
                    }
                    let full = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    guard
                        let image = full.cropping(
                            to: CGRect(x: card.x, y: card.y, width: card.width, height: card.height)
                        )
                    else { throw CocoaError(.fileReadCorruptFile) }
                    let url = directory.appendingPathComponent(
                        "\(name)-\(theme.rawValue)-\(Int(width)).png")
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            url as CFURL, UTType.png.identifier as CFString, 1, nil)
                    else { throw CocoaError(.fileWriteUnknown) }
                    CGImageDestinationAddImage(destination, image, nil)
                    guard CGImageDestinationFinalize(destination) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    exported += 1
                    print(url.path)
                }
            }
        }
        precondition(exported == 36)
        print(
            "Exported 36 native batch-four PNGs at 390/1280 in Sting/Light, including sampled Spring/Bounce/Ease and settled reduced motion."
        )
    }

    @MainActor static func componentBatchTwoFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let poses = [
            ("agent-plan-initial", 97), ("agent-plan-completed", 97),
            ("inline-edit-display", 98), ("inline-edit-saved", 98),
            ("before-after-25", 99), ("before-after-50", 99), ("before-after-75", 99),
        ]
        let comparisonSources = [UILibrary.exampleCompareBefore, UILibrary.exampleCompareAfter]
        var prepared: [String: DecodedImagePreview] = [:]
        for source in comparisonSources {
            guard case .ready(let decoded) = ImagePreviewLoader.load(source) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: source])
            }
            prepared[source] = decoded
        }
        for theme in [ColorTheme.sting, .light] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var imageKeys: [String: String] = [:]
            for (index, source) in comparisonSources.enumerated() {
                let key = "component-batch-two.compare.\(index)"
                renderer.prepareImage(prepared[source]!.pixels, key: key)
                imageKeys[source] = key
            }
            for width in [390.0, 1280.0] {
                for (name, index) in poses {
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    switch name {
                    case "agent-plan-completed":
                        _ = state.agentPlan.advance(at: 0, visible: true)
                        while let deadline = state.agentPlan.nextDeadline {
                            _ = state.agentPlan.advance(at: deadline, visible: true)
                        }
                    case "inline-edit-saved":
                        _ = state.inlineEdit.beginEditing()
                        state.inlineEdit.updateDraft("Launch planning notes")
                        if let saved = state.inlineEdit.finish(save: true, viaKey: true, at: 1) {
                            state.inlineEdit.synchronize(value: saved)
                        }
                    case "before-after-25":
                        _ = state.imageCompare.setPosition(25)
                    case "before-after-50":
                        _ = state.imageCompare.setPosition(50)
                    case "before-after-75":
                        _ = state.imageCompare.setPosition(75)
                    default:
                        break
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = 10
                    presentation.hintTime = 10
                    presentation.reduceMotion = true
                    presentation.agentPlanProgress = state.agentPlan.plan.progress
                    let height =
                        UILibrary.contentTop + UILibrary.card(index, width: width).height + 32
                    let scroll = UILibrary.navigationScrollTarget(
                        index, width: width, height: height)
                    let card = UILibrary.card(index, width: width, scroll: scroll)
                    renderer.frame = UILibrary.draw(
                        state: state, width: width, height: height, scroll: scroll,
                        presentation: presentation)
                    renderer.frame.commands = renderer.frame.commands.map { command in
                        if case .image(let frame, let path) = command, let key = imageKeys[path] {
                            return .preparedImage(frame, key, 1)
                        }
                        return command
                    }
                    let full = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    guard
                        let image = full.cropping(
                            to: CGRect(x: card.x, y: card.y, width: card.width, height: card.height)
                        )
                    else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    let url = directory.appendingPathComponent(
                        "\(name)-\(theme.rawValue)-\(Int(width))-reduced.png")
                    try writePNG(image, to: url)
                }
            }
        }
    }
    @MainActor static func sankeyFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for theme in [ColorTheme.sting, .light] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            for width in [390.0, 1120.0] {
                let height = UILibrary.contentTop + UILibrary.card(93, width: width).height + 24
                let scroll = UILibrary.navigationScrollTarget(93, width: width, height: height)
                for (name, progress, selected) in [
                    ("enter", 0.3, false), ("settled", 1.0, false), ("selected", 1.0, true),
                ] {
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    if selected {
                        state.sankeySelection = .link(0)
                        state.focusedValue = "graphs.sankey"
                    }
                    var presentation = UILibraryPresentation()
                    presentation.compactReveal["sankey"] = progress
                    renderer.frame = UILibrary.draw(
                        state: state, width: width, height: height, scroll: scroll,
                        presentation: presentation)
                    let image = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    let url = directory.appendingPathComponent(
                        "sankey-\(theme.rawValue)-\(Int(width))-\(name).png")
                    try writePNG(image, to: url)
                }
            }
        }
    }
    @MainActor static func graphFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 1280.0, false), (.sting, 1280.0, false), (.light, 390.0, false),
            (.light, 1280.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            let name = "graphs-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")",
                height = width < 1120 ? 1480.0 : 1100.0,
                scroll = galleryScroll(endingAt: 74, width: width, height: height)
            let network = UILibrary.graphBody(72, width: width, scroll: scroll),
                flow = UILibrary.graphBody(73, width: width, scroll: scroll)
            state.network.resize(width: network.width, height: network.height - 28)
            state.processFlow.prepare(in: flow)
            var drag: UIChartVertex?
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 160)
            for index in 0..<160 {
                let time = Double(index) / 24
                if [8, 16, 24, 32].contains(index) { _ = state.workflow.enqueue() }
                if index == 16 { _ = state.processFlow.run(at: time * 2) }
                if index == 32 {
                    state.network.hover(state.network.nodes.first?.id)
                    if let id = state.processFlow.nodes.first?.id,
                        let box = state.processFlow.screenBox(id, in: flow)
                    {
                        state.processFlow.select(id)
                        state.processFlow.zoom(
                            by: 1.5,
                            at: UIStatePoint(box.x + box.width / 2, box.y + box.height / 2),
                            in: flow)
                    }
                }
                if index == 56, let id = state.network.nodes.first?.id,
                    let point = state.network.point(for: id, in: network)
                {
                    drag = point
                    _ = state.network.beginDrag(id, x: point.x, y: point.y, in: network)
                }
                if (57...70).contains(index), let drag {
                    _ = state.network.drag(
                        x: drag.x + Double(index - 56) * 2, y: drag.y + Double(index - 56),
                        in: network)
                }
                if index == 71 { state.network.endDrag() }
                if index == 88 {
                    state.processFlow.fit(in: flow)
                    state.network.hover(nil)
                }
                if index == 104 {
                    _ = state.workflow.resolveOldest(approved: true)
                    state.selectedWorkflowJob = state.workflow.jobs.first?.id
                }
                if index == 136 { _ = state.workflow.resolveOldest(approved: false) }
                _ = state.network.advance(delta: 1.0 / 24, reducedMotion: reduced)
                state.processFlow.advance(at: time * 2, reducedMotion: reduced)
                state.workflow.advance(by: 3.0 / 24)
                motion.beginFrame(at: time, reducedMotion: reduced)
                var presentation = UILibraryPresentation(
                    state: state, at: time * 2, motion: &motion, reduceMotion: reduced)
                if width >= 1120 {
                    let
                        selected = UILibrary.navigationSelection(
                            state, width: width, height: height, scroll: scroll),
                        body = UILibrary.sidebarRect(width: width, height: height)
                    for group in UILibrary.navigationGroups {
                        presentation.navigationProgress[group.id] = min(
                            1,
                            max(
                                0,
                                motion.value(
                                    group.id == selected?.groupID ? 1 : 0,
                                    for: "nav.expand." + group.id, style: .gentle)))
                    }
                    state.navigationScroll = UIScrollNavigation.reveal(
                        selected?.itemID, in: UILibrary.navigationGroups, height: body.height,
                        scroll: state.navigationScroll, progress: presentation.navigationProgress)
                    if let y = UIScrollNavigation.selectionY(
                        UILibrary.navigationGroups, selected: selected?.itemID,
                        progress: presentation.navigationProgress)
                    {
                        presentation.navigationSelectionY = motion.value(
                            y, for: "nav.selection.y", style: .gentle)
                    }
                }
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll,
                    presentation: presentation)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [24, 64, 112, 159].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                    if index == 112 {
                        for (i, key) in ["network", "process", "workflow"].enumerated() {
                            let r = UILibrary.card(72 + i, width: width, scroll: scroll)
                            guard
                                let crop = image.cropping(
                                    to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
                            else { throw CocoaError(.fileReadCorruptFile) }
                            try writePNG(
                                crop,
                                to: directory.appendingPathComponent(name + "-" + key + ".png"))
                        }
                    }
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func explorerFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 1280.0, false), (.sting, 1280.0, false), (.light, 390.0, false),
            (.light, 1280.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            let name = "explorer-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")",
                height = 840.0, from = UILibrary.card(1, width: width).y - UILibrary.contentTop + 8,
                to = max(0, UILibrary.contentHeight(width: width) - height)
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 160)
            for index in 0..<160 {
                let time = Double(index) / 24
                if let event = [
                    40: "Begin", 56: "Submit", 72: "Pause", 88: "Resume", 104: "Check",
                    120: "Submit", 136: "Check",
                ][index] {
                    _ = state.reviewMachine.send(event, at: time)
                }
                let fraction = min(1, max(0, (Double(index) - 12) / 20)),
                    p = fraction * fraction * (3 - 2 * fraction),
                    scroll = from + (to - from) * (reduced ? (index >= 12 ? 1 : 0) : p)
                motion.beginFrame(at: time, reducedMotion: reduced)
                var presentation = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                if width >= 1120 {
                    let
                        selected = UILibrary.navigationSelection(
                            state, width: width, height: height, scroll: scroll),
                        body = UILibrary.sidebarRect(width: width, height: height)
                    for group in UILibrary.navigationGroups {
                        presentation.navigationProgress[group.id] = min(
                            1,
                            max(
                                0,
                                motion.value(
                                    group.id == selected?.groupID ? 1 : 0,
                                    for: "nav.expand." + group.id, style: .gentle)))
                    }
                    state.navigationScroll = UIScrollNavigation.reveal(
                        selected?.itemID, in: UILibrary.navigationGroups, height: body.height,
                        scroll: state.navigationScroll, progress: presentation.navigationProgress)
                    if let y = UIScrollNavigation.selectionY(
                        UILibrary.navigationGroups, selected: selected?.itemID,
                        progress: presentation.navigationProgress)
                    {
                        presentation.navigationSelectionY = motion.value(
                            y, for: "nav.selection.y", style: .gentle)
                    }
                }
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll,
                    presentation: presentation)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [8, 32, 80, 112, 159].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func comparisonFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 920.0, false), (.sting, 920.0, false), (.light, 390.0, false),
            (.light, 920.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            state.compactSeen = Dictionary(
                uniqueKeysWithValues: UILibrary.comparisonKeys.map { ($0, 0.0) })
            let name = "comparison-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")",
                height = width < 760 ? 1900.0 : 1460.0,
                scroll = galleryScroll(endingAt: 70, width: width, height: height)
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 64)
            for index in 0..<64 {
                let time = Double(index) / 24
                if index == 16 {
                    state.moreSelected = [
                        "more.waterfall": 2, "more.radar": 2, "more.funnel": 3, "more.bullet": 1,
                    ]
                }
                if index == 32 { state.moreUpdated = Set(UILibrary.comparisonKeys) }
                if index == 52 { state.moreSelected = [:] }
                motion.beginFrame(at: time, reducedMotion: reduced)
                let presentation = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll,
                    presentation: presentation)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [12, 27, 47, 63].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                    if index == 63 {
                        for (i, key) in UILibrary.comparisonKeys.enumerated() {
                            let r = UILibrary.card(67 + i, width: width, scroll: scroll)
                            guard
                                let crop = image.cropping(
                                    to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
                            else { throw CocoaError(.fileReadCorruptFile) }
                            try writePNG(
                                crop,
                                to: directory.appendingPathComponent(name + "-" + key + ".png"))
                        }
                    }
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func hierarchyFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 920.0, false), (.sting, 920.0, false), (.light, 390.0, false),
            (.light, 920.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            let name = "hierarchy-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")"
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 72)
            for index in 0..<72 {
                let time = Double(index) / 24
                if index == 18 {
                    state.fileTree.toggle("assets")
                    state.jsonTree.toggle("steps")
                }
                if index == 36 {
                    state.fileTree.search("Icon", filter: true)
                    state.jsonTree.search("failed", filter: false)
                    state.jsonTreeScroll = UIHierarchyView.reveal(
                        state.jsonTree.selected, state: state.jsonTree, height: 242, scroll: 0,
                        json: true)
                }
                if index == 54 {
                    state.fileTree.search("", filter: true)
                    _ = state.fileTree.rename("app", to: "Workspace.swift")
                    state.jsonTree.expandAll(false)
                    state.jsonTreeScroll = 0
                }
                motion.beginFrame(at: time, reducedMotion: reduced)
                let
                    p = UILibraryPresentation(
                        state: state, at: time, motion: &motion, reduceMotion: reduced),
                    height = 1100.0
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height,
                    scroll: galleryScroll(endingAt: 66, width: width, height: height),
                    presentation: p)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [12, 30, 48, 66].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func additionalChartFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 920.0, false), (.sting, 920.0, false), (.light, 390.0, false),
            (.light, 920.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            state.compactSeen = ["bubble": 0, "bars": 0, "calendar": 0]
            let name = "additional-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")"
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                if index == 30 {
                    state.moreSelected = ["more.bubble": 3, "more.bars": 1, "more.calendar": 51]
                }
                if index == 48 { state.moreUpdated = ["bubble", "bars", "calendar"] }
                if index == 78 { state.moreSelected = [:] }
                motion.beginFrame(at: time, reducedMotion: reduced)
                let
                    p = UILibraryPresentation(
                        state: state, at: time, motion: &motion, reduceMotion: reduced),
                    height = width < 760 ? 1100.0 : 800.0
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height,
                    scroll: galleryScroll(endingAt: 64, width: width, height: height),
                    presentation: p)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [18, 42, 72].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func dataCardFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 920.0, false), (.sting, 920.0, false), (.light, 390.0, false),
            (.light, 920.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            state.compactSeen = ["stats": 0, "heat": 0, "spark": 0, "gauge": 0, "donut": 0]
            let name = "data-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")"
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                if index == 24 {
                    state.statUpdated = true
                    state.statAt = time
                }
                if index == 36 {
                    state.focusedValue = "data.avatars"
                    state.presencePhase = 1
                }
                if index == 48 {
                    state.timeline.prepend(
                        .init(
                            "new", "Sam left a comment", time: "Just now", day: "Today",
                            kind: .comment, quote: "The new controls feel great."), at: time)
                }
                if index == 72 {
                    state.focusedValue = nil
                    state.timeline.remove("new", at: time)
                }
                state.timeline.advance(at: time)
                motion.beginFrame(at: time, reducedMotion: reduced)
                let
                    p = UILibraryPresentation(
                        state: state, at: time, motion: &motion, reduceMotion: reduced),
                    height = width < 760 ? 1100.0 : 800.0
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height,
                    scroll: galleryScroll(endingAt: 61, width: width, height: height),
                    presentation: p)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [18, 60, 90].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func compactChartFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 920.0, false), (.sting, 920.0, false), (.light, 390.0, false),
            (.light, 920.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            state.compactSeen = ["donut": 0, "gauge": 0, "spark": 0, "heat": 0]
            let name = "charts-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")"
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                if index == 30 {
                    state.compactSelection["compact.donut"] = 1
                    state.compactSelection["compact.spark"] = 7
                    state.compactSelection["compact.heat"] = 11
                }
                if index == 48 { state.compactUpdated = ["donut", "gauge", "spark", "heat"] }
                if index == 78 { state.compactSelection = [:] }
                motion.beginFrame(at: time, reducedMotion: reduced)
                let
                    p = UILibraryPresentation(
                        state: state, at: time, motion: &motion, reduceMotion: reduced),
                    height = width < 760 ? 1360.0 : 800.0
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height,
                    scroll: galleryScroll(endingAt: 58, width: width, height: height),
                    presentation: p)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [24, 42, 72].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func statusFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 920.0, false), (.sting, 920.0, false), (.light, 390.0, false),
            (.light, 920.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            let name = "status-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")"
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                if index == 18 { state.badgePhase = 1 }
                if index == 30 {
                    state.deltaValue = -2.4
                    state.deltaRevision += 1
                    state.badgePhase = 2
                }
                if index == 42 { state.bannerOpen = false }
                if index == 60 { state.bannerOpen = true }
                if index == 78 { state.bannerLong = true }
                motion.beginFrame(at: time, reducedMotion: reduced)
                var p = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                let height = width < 760 ? 1100.0 : 800.0, card = UILibrary.card(54, width: width)
                p.bannerHeight = motion.value(
                    UIBannerLayout(
                        UILibrary.bannerText(long: state.bannerLong),
                        in: Rect(0, 0, card.width - 40, 0)
                    ).bounds.height, for: "banner.height", style: UIBanner.motionStyle)
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height,
                    scroll: galleryScroll(endingAt: 54, width: width, height: height),
                    presentation: p)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [0, 48, 90].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                }
            }
            precondition(CGImageDestinationFinalize(gif))
            print(name)
        }
    }

    @MainActor static func listFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 920.0, false), (.sting, 920.0, false), (.light, 390.0, false),
            (.light, 920.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            let name = "lists-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")"
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 84)
            for index in 0..<84 {
                let time = Double(index) / 24
                if index == 12 {
                    state.tasks.add("Café 👩🏽‍💻", id: "new", at: time)
                    state.taskScroll = 30
                }
                if index == 30 { state.tasks.toggle("build") }
                if index == 42 { state.tasks.remove("test", at: time) }
                if index == 54 { state.sortable.move("research", to: 3) }
                if index == 72 { state.sortable.move("review", to: 0) }
                state.tasks.advance(at: time)
                motion.beginFrame(at: time, reducedMotion: reduced)
                let p = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                let height = width < 760 ? 780.0 : 600.0
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height,
                    scroll: galleryScroll(endingAt: 51, width: width, height: height),
                    presentation: p)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [15, 45, 66].contains(index) {
                    try writePNG(
                        image, to: directory.appendingPathComponent(name + "-\(index).png"))
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func navigationFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 920.0, false), (.sting, 920.0, false), (.light, 390.0, false),
            (.light, 920.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            let name = "navigation-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")"
            let gif = try loopingGIF(
                at: directory.appendingPathComponent(name + ".gif"), frames: 72)
            for index in 0..<72 {
                let time = Double(index) / 24
                if index == 12 || index == 36 {
                    state.wizard.next(at: time)
                    state.page += 1
                }
                if index == 60 {
                    state.wizard.next(at: time)
                    state.page = 1
                }
                motion.beginFrame(at: time, reducedMotion: reduced)
                var p = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                let height = width < 760 ? 1120.0 : 780.0,
                    scroll = galleryScroll(endingAt: 49, width: width, height: height)
                let card = UILibrary.card(48, width: width, scroll: scroll),
                    rect = Rect(card.x + 20, card.y + 96, card.width - 40, 32)
                p.paginationX = motion.value(
                    UIPagination(page: state.page, total: 20).indicator(in: rect).x,
                    for: "pagination.indicator", style: .gentle)
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll, presentation: p)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if index == 48 {
                    try writePNG(image, to: directory.appendingPathComponent(name + ".png"))
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(name)
        }
    }

    @MainActor static func contextMenuFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for theme in [ColorTheme.light, .sting] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            for width in [390.0, 920] {
                for nested in [false, true] {
                    var state = UILibraryState(),
                        menu = UIMenuState(UILibrary.contextItems(UILibraryState()))
                    state.contextResult = "Right-click the document, or use Shift+F10."
                    if nested {
                        menu.highlight(5, level: 0)
                        _ = menu.openSubmenu()
                    }
                    let viewport = Rect(0, 44, width, 556)
                    var list = UILibrary.draw(
                        state: state, width: width, height: 600,
                        scroll: galleryScroll(endingAt: 46, width: width, height: 600))
                    let root = UIMenuPanelLayout(
                        items: menu.items, selected: menu.selection[0],
                        at: Rect(width - 40, 280, 0, 0), viewport: viewport)
                    UIContextMenu.draw(
                        menu.items, selected: menu.selection[0], layout: root,
                        expandedIndex: nested ? menu.selection[0] : nil, into: &list)
                    if nested {
                        let children = menu.items(at: 1),
                            layout = UIMenuPanelLayout(
                                items: children, selected: menu.selection[1], at: root.rows[5],
                                viewport: viewport, submenu: true)
                        UIContextMenu.draw(
                            children, selected: menu.selection[1], layout: layout, id: "submenu",
                            into: &list)
                    }
                    renderer.frame = list
                    let image = try renderer.image(
                        size: CGSize(width: width, height: 600), scale: 1)
                    let file = directory.appendingPathComponent(
                        "context-\(theme.rawValue)-\(Int(width))\(nested ? "-submenu":"").png")
                    try writePNG(image, to: file)
                    print(file.path)
                }
            }
        }
    }

    @MainActor static func hoverMotionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 920.0, false), (.sting, 920.0, false), (.light, 390.0, false),
            (.light, 920.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            state.tooltipID = "hint.bold"
            let name = "hover-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")"
            let url = directory.appendingPathComponent(name + ".gif")
            let gif = try loopingGIF(at: url, frames: 84)
            for index in 0..<84 {
                let time = Double(index) / 24
                state.tooltip.update(active: time >= 0.3 && time < 1.4, at: time)
                state.profilePreview.update(active: time >= 1.5 && time < 3.0, at: time)
                state.tooltip.advance(at: time)
                state.profilePreview.advance(at: time)
                motion.beginFrame(at: time, reducedMotion: reduced)
                let presentation = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: 780,
                    scroll: galleryScroll(endingAt: 45, width: width, height: 780),
                    presentation: presentation)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: 780), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [24, 48, 60].contains(index) {
                    let png = directory.appendingPathComponent(name + "-\(index).png")
                    try writePNG(image, to: png)
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(url.path)
        }
    }

    @MainActor static func sheetMotionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, width, reduced) in [
            (ColorTheme.light, 920.0, false), (.sting, 920.0, false), (.light, 390.0, false),
            (.light, 920.0, true),
        ] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var state = UILibraryState(), motion = ControlMotion()
            let name = "sheet-\(theme.rawValue)-\(Int(width))\(reduced ? "-reduced":"")"
            let url = directory.appendingPathComponent(name + ".gif")
            let gif = try loopingGIF(at: url, frames: 72)
            for index in 0..<72 {
                let time = Double(index) / 24
                state.drawerOpen = time >= 0.5 && time < 2.1
                state.focusedValue = state.drawerOpen ? "drawer.close" : "drawer.open.end"
                motion.beginFrame(at: time, reducedMotion: reduced)
                let presentation = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: 600,
                    scroll: galleryScroll(endingAt: 43, width: width, height: 600),
                    presentation: presentation)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: 600), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [12, 17, 36, 60].contains(index) {
                    let png = directory.appendingPathComponent(name + "-\(index).png")
                    try writePNG(image, to: png)
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(url.path)
        }
    }

    @MainActor static func reactionMotionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, reduced) in [(ColorTheme.light, false), (.sting, false), (.light, true)] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            let url = directory.appendingPathComponent(
                "native-reactions-\(theme.rawValue)\(reduced ? "-reduced":"").gif")
            let gif = try loopingGIF(at: url, frames: 72)
            var like = UILikeState(count: 149)
            for index in 0..<72 {
                let time = Double(index) / 24
                if index == 12 { like.toggle(at: 0.5) }
                var list = DisplayList(width: 480, height: 360)
                list.fill(Rect(0, 0, 480, 360), .background)
                list.commands.append(.rounded(Rect(20, 20, 440, 320), 14, .panel))
                list.text("A little delight", 40, 40, 400, size: 22)
                list.text(
                    "Native stars, rolling counts and celebration", 40, 76, 400, size: 12,
                    ink: .muted)
                UIRating.draw(
                    time >= 0.5 ? 5 : 0, id: "rating", in: Rect(40, 112, 260, 44),
                    chosenAt: time >= 0.5 ? 0.5 : nil, at: time, reduceMotion: reduced, into: &list)
                UILikeButton.draw(
                    like, id: "like", in: Rect(40, 180, 112, 44), at: time, reduceMotion: reduced,
                    into: &list)
                list.text(
                    time >= 0.5 ? "Nicely done!" : "Ready when you are.", 40, 270, 360, size: 14,
                    ink: .muted)
                UIConfetti.draw(
                    x: 310, y: 210, began: 0.5, at: time, viewport: Rect(20, 20, 440, 320),
                    reduceMotion: reduced, into: &list)
                renderer.frame = list
                let image = try renderer.image(size: CGSize(width: 480, height: 360), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [12, 17, 24, 60].contains(index) {
                    let png = directory.appendingPathComponent(
                        "reaction-\(theme.rawValue)\(reduced ? "-reduced":"")-\(index).png")
                    try writePNG(image, to: png)
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(url.path)
        }
    }

    @MainActor static func disclosureMotionFrames(device: MTLDevice, output: String) throws {
        let output = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for (theme, reduced) in [(ColorTheme.light, false), (.sting, false), (.light, true)] {
            var appearance = Appearance()
            appearance.theme = theme
            let renderer = try MetalBackend(device: device, appearance: appearance)
            let url = output.appendingPathComponent(
                "native-accordion-\(theme.rawValue)\(reduced ? "-reduced":"").gif")
            let gif = try loopingGIF(at: url, frames: 96)
            var motion = ControlMotion()
            for index in 0..<96 {
                let time = Double(index) / 24
                var state = UIAccordionState(
                    UILibrary.accordionItems,
                    mode: time >= 1.5 ? .multiple : .single(collapsible: true),
                    open: time < 0.5 ? ["shared"] : ["keyboard"])
                if time >= 1.5 {
                    state.setOpen(
                        time < 2.4 ? ["shared", "keyboard"] : (time < 3 ? [] : ["shared"]))
                }
                motion.beginFrame(at: time, reducedMotion: reduced)
                var positions: [String: Double] = [:]
                for item in state.items {
                    positions[item.id] = motion.value(
                        state.open.contains(item.id) ? 1 : 0, for: item.id,
                        style: UIAccordion.motionStyle)
                }
                motion.endFrame()
                var list = DisplayList(width: 460, height: 340)
                list.fill(Rect(0, 0, 460, 340), .background)
                list.commands.append(.rounded(Rect(20, 20, 420, 300), 14, .panel))
                list.text("Accordion", 40, 40, 380, size: 18)
                list.text(
                    state.mode == .multiple ? "Multiple sections" : "One section at a time", 40, 70,
                    380, size: 12, ink: .muted)
                UIAccordion.draw(
                    state, id: "motion", in: Rect(40, 104, 380, 200), positions: positions,
                    into: &list)
                renderer.frame = list
                CGImageDestinationAddImage(
                    gif, try renderer.image(size: CGSize(width: 460, height: 340), scale: 1),
                    [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1.0 / 24]]
                        as CFDictionary)
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(url.path)
        }
    }

    @MainActor static func formMotionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, reduced) in [(ColorTheme.light, false), (.sting, false), (.light, true)] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var motion = ControlMotion()
            let path = directory.appendingPathComponent(
                "native-forms-\(theme.rawValue)\(reduced ? "-reduced":"").gif")
            let gif = try loopingGIF(at: path, frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                var state = UILibraryState()
                if time >= 0.5 { state.password = "DemoPass1!" }
                if time >= 1.5 {
                    state.color = UIRGBColor(hex: "#16A34A")!
                    state.colorDraft = state.color.hex
                    state.colorHue = state.color.hue
                    state.colorRevision = 1
                }
                state.files.items = [
                    UIFileItem(
                        id: "notes", name: "Notes.md",
                        phase: time < 2.8
                            ? .reading(min(1, max(0, (time - 0.7) / 2))) : .ready(2048))
                ]
                state.skeletonReady = time >= 2.8
                motion.beginFrame(at: time, reducedMotion: reduced)
                let presentation = UILibraryPresentation(
                    state: state, at: reduced ? 0 : time, motion: &motion, reduceMotion: reduced)
                let list = UILibrary.draw(
                    state: state, width: 920, height: 780,
                    scroll: UILibrary.card(34, width: 920).y - UILibrary.contentTop + 8,
                    presentation: presentation)
                motion.endFrame()
                renderer.frame = list
                let image = try renderer.image(size: CGSize(width: 920, height: 780), scale: 1)
                appendGIF(image, to: gif, fps: 24)
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(path.path)
        }
    }

    @MainActor static func calendarMotionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let today = UICivilDate("2026-11-09")!
        for (theme, reduced) in [(ColorTheme.light, false), (.sting, false), (.light, true)] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var motion = ControlMotion()
            let path = directory.appendingPathComponent(
                "native-calendar-\(theme.rawValue)\(reduced ? "-reduced":"").gif")
            let gif = try loopingGIF(at: path, frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                var calendar = UICalendarState(mode: time >= 1.5 ? .range : .single, today: today)
                if time >= 1.5 {
                    calendar.select(UICivilDate("2026-11-03")!)
                    if time < 1.9 {
                        calendar.preview = UICivilDate("2026-11-19")
                    } else {
                        calendar.select(UICivilDate("2026-11-19")!)
                    }
                }
                if (time >= 0.5 && time < 0.8) || (time >= 2.4 && time < 2.8) {
                    calendar.shiftMonth(1)
                }
                var code = UIOneTimeCode()
                let entered = min(6, max(0, Int((time - 0.05) / 0.2)))
                if entered > 0 {
                    for digit in 0..<entered { code.insert(String(digit + 1), at: digit) }
                }
                if time >= 2.7 { code.insert(time < 3.1 ? "111111" : "123456", at: 0, paste: true) }
                let verified = code.complete && code.value == "123456"
                let began: Double? = verified ? (time >= 3.1 ? 3.1 : 1.25) : nil
                motion.beginFrame(at: time, reducedMotion: reduced)
                let position = motion.value(
                    Double(calendar.month.index), for: "calendar", style: UICalendar.motionStyle)
                let offsets = UIOneTimeCodeField.celebration(
                    at: time, completedAt: began, reduceMotion: reduced)
                var list = DisplayList(width: 920, height: 520)
                list.fill(Rect(0, 0, 920, 520), .background)
                for box in [
                    Rect(16, 16, 352, 488), Rect(384, 16, 520, 230), Rect(384, 262, 520, 242),
                ] {
                    list.commands.append(.rounded(box, 14, .panel))
                    list.commands.append(.roundedStroke(box, 14, 1, .line))
                }
                list.text(
                    calendar.mode == .range ? "Date range" : "Date picker", 32, 30, 320, size: 14)
                UICalendar.draw(
                    calendar, in: Rect(32, 62, 320, 348), monthPosition: position,
                    locale: Locale(identifier: "en_US"), firstWeekday: 1, into: &list)
                list.text("One-time code", 404, 36, 480, size: 16)
                list.text(
                    "Type or paste six digits. Try 123456.", 404, 68, 480, size: 12, ink: .muted)
                UIOneTimeCodeField.draw(
                    code, in: Rect(404, 104, 480, 48), verified: verified,
                    invalid: code.complete && !verified, offsets: offsets, into: &list)
                let feedback: (message: String, tone: UIControls.Tone)
                if verified {
                    feedback = ("Verified", .success)
                } else if code.complete {
                    feedback = ("That code didn’t match. Try 123456.", .danger)
                } else {
                    feedback = ("Enter the 6-digit demo code.", .information)
                }
                UIControls.inlineFeedback(
                    feedback.message, tone: feedback.tone,
                    in: Rect(404, 174, 480, 48), into: &list)
                list.text("Time picker", 404, 284, 480, size: 16)
                UIControls.select(
                    time < 2.9 ? "09:30" : "23:45", in: Rect(404, 324, 480, 40), action: nil,
                    into: &list)
                list.text(
                    "96 quarter-hour slots, with keyboard search.", 404, 390, 480, size: 12,
                    ink: .muted)
                motion.endFrame()
                renderer.frame = list
                let image = try renderer.image(size: CGSize(width: 920, height: 520), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [0, 16, 21, 33, 41, 48, 68, 80, 95].contains(index) {
                    try NSBitmapImageRep(cgImage: image).representation(
                        using: .png, properties: [:])!.write(
                            to: directory.appendingPathComponent(
                                "calendar-\(theme.rawValue)\(reduced ? "-reduced":"")-\(index).png")
                        )
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(path.path)
        }
    }

    @MainActor static func selectionMotionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, reduced) in [(ColorTheme.light, false), (.sting, false), (.light, true)] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var motion = ControlMotion()
            let width = 920.0, height = 780.0,
                path = directory.appendingPathComponent(
                    "native-selection-\(theme.rawValue)\(reduced ? "-reduced":"").gif")
            let gif = try loopingGIF(at: path, frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                var state = UILibraryState()
                state.volume = time < 0.4 ? 62 : (time < 1.2 ? 62 - 52 * (time - 0.4) / 0.8 : 10)
                if time >= 0.4 && time < 1.2 { state.draggedSlider = "slider:input.volume" }
                if time >= 1.3 {
                    state.priceRange = state.priceRange.changing(lower: 400, upper: 900)
                }
                if time >= 2.5 {
                    state.priceRange = state.priceRange.changing(lower: 120, upper: 500)
                }
                if time >= 0.7 { state.tags.insert("Motion") }
                if time >= 1.6 { state.tags.remove("Design") }
                if time >= 2.2 { state.tags.insert("Café 👩🏽‍💻") }
                if time >= 1.0 { state.labels.toggle("engineering") }
                if time >= 2.1 { state.labels.toggle("research") }
                if time >= 2.8 { state.labels.toggle("design") }
                motion.beginFrame(at: time, reducedMotion: reduced)
                let p = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                renderer.frame = UILibrary.draw(
                    state: state, width: width, height: height,
                    scroll: UILibrary.card(26, width: width).y - UILibrary.contentTop + 8,
                    presentation: p)
                motion.endFrame()
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [0, 20, 24, 40, 55, 72, 95].contains(index) {
                    try NSBitmapImageRep(cgImage: image).representation(
                        using: .png, properties: [:])!.write(
                            to: directory.appendingPathComponent(
                                "selection-\(theme.rawValue)\(reduced ? "-reduced":"")-\(index).png"
                            ))
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(path.path)
        }
    }

    @MainActor static func inputMotionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, reduced) in [(ColorTheme.light, false), (.sting, false), (.light, true)] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var motion = ControlMotion()
            let path = directory.appendingPathComponent(
                "native-inputs-\(theme.rawValue)\(reduced ? "-reduced":"").gif")
            let gif = try loopingGIF(at: path, frames: 96)
            for index in 0..<96 {
                let time = Double(index) / 24
                var state = UILibraryState()
                state.quantity = switch time {
                case ..<0.4: 3
                case ..<0.65: 6
                case ..<1.5: 4
                default: 8
                }
                state.rating = switch time {
                case ..<0.9: 0
                case ..<1.2: 4
                case ..<2.4: 2
                default: 5
                }
                motion.beginFrame(at: time, reducedMotion: reduced)
                let p = UILibraryPresentation(
                    state: state, at: time, motion: &motion, reduceMotion: reduced)
                var list = DisplayList(width: 640, height: 390)
                list.fill(Rect(0, 0, 640, 390), .panel)
                list.text("Native inputs and loading", 24, 20, 592, size: 18)
                list.text("Quantity", 24, 70, 280, size: 12, ink: .muted)
                UIStepper.draw(
                    "Quantity", value: String(state.quantity), id: "quantity",
                    in: Rect(24, 98, 244, 40), rollingValue: p.quantity, into: &list)
                list.text("Rating", 340, 70, 270, size: 12, ink: .muted)
                UIRating.draw(
                    state.rating, id: "rating", in: Rect(340, 96, 260, 44), fill: p.ratingFill,
                    into: &list)
                UIContentState.draw(
                    time < 2.6 ? "Loading preview…" : "Preview ready",
                    detail: time < 2.6 ? "Reading the file." : "Loading finished successfully.",
                    kind: time < 2.6 ? .loading : .success, icon: .check,
                    in: Rect(24, 174, 592, 192), at: time, reduceMotion: reduced, into: &list)
                motion.endFrame()
                renderer.frame = list
                let image = try renderer.image(size: CGSize(width: 640, height: 390), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [0, 12, 24, 48, 72, 95].contains(index) {
                    try NSBitmapImageRep(cgImage: image).representation(
                        using: .png, properties: [:])!.write(
                            to: directory.appendingPathComponent(
                                "inputs-\(theme.rawValue)\(reduced ? "-reduced":"")-\(index).png"))
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(path.path)
        }
    }

    @MainActor static func motionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var appearance = Appearance()
        appearance.selectTheme(.light)
        let renderer = try MetalBackend(device: device, appearance: appearance)
        var motion = ControlMotion()
        let width = 920.0, height = UILibrary.contentHeight(width: 920)
        let animation = directory.appendingPathComponent("native-motion.gif")
        let gif = try loopingGIF(at: animation, frames: 96)
        for frame in 0..<96 {
            let time = Double(frame) / 24
            var state = UILibraryState()
            state.notifications = time < 0.35 || time >= 0.85
            state.autosave = time >= 0.6 && time < 3.25
            state.emailUpdates = time < 0.3 || time >= 0.65
            state.weeklyDigest = time >= 1 && time < 3
            state.billingYearly = time >= 1.25 && time < 2.5
            state.selectedView = switch time {
            case 0.35..<0.8: 1
            case 0.8..<0.95: 2
            default: 0
            }
            state.saving = time >= 0.25 && time < 1.0
            state.saved = time >= 1.0 && time < 3.25
            state.running = time >= 1.35 && time < 2.65
            state.complete = time >= 2.65 && time < 3.25
            state.runProgress = time < 1.35 || time >= 3.25 ? 0 : min(1, (time - 1.35) / 1.3)
            state.recovered = time >= 2.65 && time < 3.25
            let pressed: String? = switch time {
            case 0.2..<0.35: "save"
            case 1.25..<1.4: "run"
            default: nil
            }
            let hovered = time < 1.1 ? "save" : "run"
            motion.beginFrame(at: time)
            let presentation = UILibraryPresentation(
                state: state, pressed: pressed, hovered: hovered, at: time, motion: &motion)
            renderer.frame = UILibrary.draw(
                state: state, width: width, height: height, presentation: presentation)
            motion.endFrame()
            let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
            appendGIF(image, to: gif, fps: 24)
            guard
                let png = NSBitmapImageRep(cgImage: image).representation(
                    using: .png, properties: [:])
            else { throw CocoaError(.fileWriteUnknown) }
            try png.write(
                to: directory.appendingPathComponent(String(format: "frame-%03d.png", frame)))
        }
        guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
        print("Exported 96 native motion frames to \(directory.path)")
        print(animation.path)
    }

    @MainActor static func chartMotionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (theme, reduced) in [(ColorTheme.light, false), (.sting, false), (.light, true)] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let renderer = try MetalBackend(device: device, appearance: appearance)
            var motion = UIChartMotion()
            let width = 640.0, height = 420.0, count = 96
            let path = directory.appendingPathComponent(
                "native-chart-motion-\(theme.rawValue)\(reduced ? "-reduced":"").gif")
            let gif = try loopingGIF(at: path, frames: count)
            for index in 0..<count {
                let time = Double(index) / 24
                let state = (1.1..<2.65).contains(time) ? 1 : 0
                let updated =
                    (time >= 0.3 && time < 0.55) || (time >= 1.5 && time < 2.2) || time >= 2.9
                var frame = DisplayList(width: width, height: height)
                frame.fill(Rect(0, 0, width, height), .panel)
                UIChart.draw(
                    UILibrary.chartExample(state, updated: updated), namespace: "motion",
                    in: Rect(12, 12, width - 24, height - 24), into: &frame)
                motion.apply(to: &frame, at: time, reduceMotion: reduced)
                renderer.frame = frame
                let image = try renderer.image(size: CGSize(width: width, height: height), scale: 1)
                appendGIF(image, to: gif, fps: 24)
                if [0, 9, 12, 15, 41, 52, 84, 95].contains(index) {
                    let png = directory.appendingPathComponent(
                        "chart-\(theme.rawValue)\(reduced ? "-reduced":"")-\(index).png")
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            png as CFURL, UTType.png.identifier as CFString, 1, nil)
                    else { throw CocoaError(.fileWriteUnknown) }
                    CGImageDestinationAddImage(destination, image, nil)
                    guard CGImageDestinationFinalize(destination) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
            }
            guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
            print(path.path)
        }
    }

    @MainActor static func tableMotionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var appearance = Appearance()
        appearance.selectTheme(.light)
        let renderer = try MetalBackend(device: device, appearance: appearance)
        let animation = directory.appendingPathComponent("native-table-motion.gif")
        let gif = try loopingGIF(at: animation, frames: 84)
        var motion = UIListMotion(), intermediateFrames = 0
        for frame in 0..<84 {
            let time = Double(frame) / 24
            var state = UILibraryState()
            if time >= 0.35 {
                state.tableSort = "score"
                state.tableDescending = true
            }
            if time >= 0.58 { state.tableDescending = false }
            if time >= 1.25 { state.tableSort = "role" }
            if time >= 2 { state.tableSort = "name" }
            state.tableSelection = "r1"
            let rows = UILibrary.tableRows(state)
            let targets = Dictionary(
                uniqueKeysWithValues: rows.enumerated().map {
                    ($0.element.id, Double($0.offset) * 36)
                })
            let positions = motion.positions(for: targets, at: time)
            if positions.contains(where: { abs($0.value - (targets[$0.key] ?? 0)) > 1 }) {
                intermediateFrames += 1
            }
            var list = DisplayList(width: 640, height: 300)
            list.fill(Rect(0, 0, 640, 300), .panel)
            list.text("Native table motion", 24, 18, 592, size: 16)
            list.text(
                "Sort, reverse mid-flight, and keep the selected row.", 24, 48, 592, size: 12,
                ink: .muted)
            UITable.draw(
                columns: [
                    .init("name", "Name", weight: 1.25, sortable: true),
                    .init("role", "Role", weight: 1.2, sortable: true),
                    .init(
                        "score", "Score", weight: 0.65, trailing: true, monospaced: true,
                        sortable: true),
                ],
                rows: rows, in: Rect(14, 82, 612, 212), selectedID: state.tableSelection,
                sortColumn: state.tableSort,
                descending: state.tableDescending, positions: positions, rowAction: .choose,
                into: &list)
            renderer.frame = list
            let image = try renderer.image(size: CGSize(width: 640, height: 300), scale: 1)
            appendGIF(image, to: gif, fps: 24)
            if [0, 12, 18, 36, 60, 83].contains(frame) {
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                    .write(
                        to: directory.appendingPathComponent(
                            String(format: "table-frame-%02d.png", frame)))
            }
        }
        precondition(
            intermediateFrames > 12 && !motion.isAnimating,
            "The native table must visibly move and settle")
        guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
        print(
            "Exported 84 native table motion frames; \(intermediateFrames) have intermediate row positions."
        )
        print(animation.path)
    }
    @MainActor static func tabMotionFrames(device: MTLDevice, output: String) throws {
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("native-tabs-navigation.gif")
        let gif = try loopingGIF(at: path, frames: 96)
        var appearance = Appearance()
        appearance.selectTheme(.light)
        let renderer = try MetalBackend(device: device, appearance: appearance)
        var motion = ControlMotion(), intermediate = 0
        for frame in 0..<96 {
            let time = Double(frame) / 24
            let selected: Int = switch time {
            case ..<0.35, 0.58..<1.1: 0
            case 1.1..<2.5: 2
            default: 1
            }
            let nav: QuickView = switch time {
            case ..<0.5: .all
            case ..<0.85: .running
            case ..<1.3: .local
            case ..<2.5: .files
            default: .chats
            }
            motion.beginFrame(at: time)
            let target = Double(selected) * 114
            let position = motion.value(target, for: "tabs", style: .gentle)
            let navPosition = motion.value(
                Double(WorkspaceNavigation.index(of: nav)) * 38, for: "navigation", style: .gentle)
            if abs(position - target) > 0.5 { intermediate += 1 }
            var list = DisplayList(width: 640, height: 360)
            list.fill(Rect(0, 0, 640, 360), .panel)
            list.text("Native tabs and navigation", 24, 18, 592, size: 16)
            UITabs.draw(
                UILibrary.demoTabs, selectedID: "tab.\(selected)",
                layout: UITabStripLayout(in: Rect(20, 54, 600, 36), count: 3, preferredExtent: 114),
                selectionPosition: position, into: &list)
            WorkspaceNavigation.draw(
                selected: nav, in: Rect(20, 112, 220, 238), position: navPosition, into: &list)
            list.text(["Overview", "Activity", "Settings"][selected], 280, 142, 330, size: 20)
            list.text(
                "Retargeting keeps the current spring velocity.", 280, 182, 330, size: 12,
                ink: .muted)
            motion.endFrame()
            renderer.frame = list
            let image = try renderer.image(size: CGSize(width: 640, height: 360), scale: 1)
            appendGIF(image, to: gif, fps: 24)
            if [0, 12, 18, 40, 72, 95].contains(frame) {
                try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                    .write(
                        to: directory.appendingPathComponent(
                            String(format: "tabs-frame-%02d.png", frame)))
            }
        }
        precondition(intermediate > 12 && !motion.isAnimating)
        guard CGImageDestinationFinalize(gif) else { throw CocoaError(.fileWriteUnknown) }
        print(
            "Exported 96 native tab/navigation frames; \(intermediate) contain intermediate underline positions."
        )
        print(path.path)
    }
}
