import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingRender
import OneShotUICatalogSupport
import StingRuntime
import StingProviders

@MainActor private final class ChartFixtureWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// Real chart panes and detached readers, with temporary data and a captured
/// clipboard boundary. No user files, providers or pasteboard are touched.
@MainActor enum ChartSurfaceChecks {
    static func run(output: URL, device: MTLDevice) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-charts-" + UUID().uuidString)
        let domain = "run.lambda.sting.charts." + UUID().uuidString,
            defaults = UserDefaults(suiteName: domain)!
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        func json(_ plot: Plot) throws -> String {
            String(decoding: try JSONEncoder().encode(plot), as: UTF8.self)
        }
        let initial = UILibrary.chartExample(0), initialText = try json(initial),
            bar = UILibrary.chartExample(1)
        let chartFile = directory.appendingPathComponent("example.chart.json")
        try Data(initialText.utf8).write(to: chartFile)
        let nodes = [
            ResourceNode(id: "chart", title: "Weekly activity", content: .note(body: initialText)),
            ResourceNode(
                id: "detached", title: "Detached chart",
                content: .textFile(path: chartFile.path, body: initialText)),
            ResourceNode(
                id: "other", title: "Other document", content: .note(body: "Another document.")),
        ]
        let file = directory.appendingPathComponent("workspace.json")
        try WireCodec.encoder().encode(WorkspaceSnapshot(nodes: nodes)).write(to: file)
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let engine = try WorkspaceEngine(
            file: file, projectsHome: directory,
            browsing: .init(includedDirectories: [], projectSearchDirectories: []))
        let store = WorkspaceStore(
            engine: engine, workingDirectory: directory.path, settings: settings,
            dataDirectory: directory, chatGPT: ChatGPTAccount(restoreCredentials: false),
            notificationDefaults: defaults)
        func wait(_ condition: () -> Bool, line: Int = #line) async throws {
            try await NativeCheckSupport.wait(
                condition, failure: WorkspaceError.invalid("Chart fixture did not reach its state at line \(line)"))
        }
        try await wait { store.receivedFirstSnapshot }
        store.showSidebar = false
        store.showInspector = false
        store.selectedID = "chart"
        var pane = Pane(id: "chart-pane")
        pane.open("chart", view: .chart)
        var copies: [String] = []
        let view = try MetalWorkspaceView(
            store: store, initialPanes: .leaf(pane), copyText: { copies.append($0) })
        let window = ChartFixtureWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        view.frame = NSRect(x: 0, y: 0, width: 1000, height: 720)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        defer { window.close() }
        func frame() -> DisplayList {
            view.draw()
            return view.displayList
        }
        func key(_ code: UInt16, _ characters: String, shift: Bool = false) {
            view.keyDown(
                with: NativeCheckSupport.key(code, windowNumber: window.windowNumber,
                characters: characters, ignoringModifiers: characters,
                modifiers: shift ? .shift : []))
        }
        func copyAX() -> NSAccessibilityElement {
            _ = frame()
            return (view.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
                .first { $0.accessibilityLabel() == "Copy chart data" }!
        }
        func export(_ name: String, settled: Bool = true) async throws {
            if settled {
                try await wait {
                    _ = frame()
                    return !view.chartIsAnimating
                }
            }
            for theme in [ColorTheme.light, .sting] {
                try PreviewSurfaces.export(
                    frame(), from: view, name: name + "-" + theme.rawValue, theme: theme,
                    device: device, output: output)
            }
        }
        func set(_ text: String) async throws {
            let document = try await engine.openDocument("chart")!
            _ = try await engine.saveDocument(document, text: text)
            try await wait { store.snapshot.node("chart")?.content.text == text }
        }
        try await wait { frame().hits.contains { $0.accessibility.label == "Copy chart data" } }
        let old = copyAX(), initialData = UIChart.data(initial)
        let status = (view.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first {
            $0.accessibilityRole() == .staticText && $0.accessibilityLabel() == "Weekly activity"
        }!
        precondition(
            (status.accessibilityValue() as? String)?.contains("2 series, 14 measurements") == true)
        key(48, "\t")
        let copy = frame().hits.first { $0.accessibility.label == "Copy chart data" }!
        precondition(
            frame().commands.contains {
                if case .roundedStroke(let r, _, 2, let ink) = $0 {
                    r == copy.rect.inset(-3) && ink.role == .accent
                } else {
                    false
                }
            })
        key(36, "\r")
        precondition(copies == [initialData])
        precondition(old.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(copies == [initialData, initialData])
        view.mouseDown(
            with: NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: view.convert(NSPoint(x: copy.rect.x + 10, y: copy.rect.y + 10), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)!)
        precondition(copies.count == 3 && copies.last == initialData)
        try await export("chart-line-wide")
        func pointY(_ list: DisplayList) -> Double {
            list.commands.compactMap {
                if case .ellipse(let r, let ink) = $0, r.width == 5, ink.role == .accent,
                    ink.a > 0.99
                {
                    return r.y + 2.5
                }
                return nil
            }.first!
        }
        let initialY = pointY(frame()), updated = UILibrary.chartExample(0, updated: true)
        try await set(json(updated))
        _ = frame()
        let shouldMove =
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && window.occlusionState.contains(.visible)
        precondition(view.chartIsAnimating == shouldMove)
        try await Task.sleep(for: .milliseconds(80))
        let middleY = pointY(frame())
        try await export("chart-line-changing", settled: false)
        precondition(old.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(copies.count == 3)
        precondition(copyAX().accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(
            copies.count == 4 && copies.last == UIChart.data(updated),
            "Copy and accessibility use current values during motion")
        try await set(initialText)
        _ = frame()
        precondition(view.chartIsAnimating == shouldMove)
        try await wait {
            _ = frame()
            return !view.chartIsAnimating
        }
        precondition(abs(pointY(frame()) - initialY) < 0.001)
        if shouldMove {
            precondition(
                abs(middleY - initialY) > 0.1, "Native chart updates move the actual marks")
        }
        window.orderOut(nil)
        _ = frame()
        precondition(!view.chartIsAnimating && view.chartTrackedCount == 0)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        _ = frame()
        precondition(
            !view.chartIsAnimating, "Reappearing charts start with their current data settled")
        window.setContentSize(NSSize(width: 360, height: 540))
        view.frame.size = NSSize(width: 360, height: 540)
        for _ in 0..<22 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        precondition(frame().hits.first(where: UIDocumentControls.isCopy)?.value == initialData)
        try await export("chart-line-narrow")
        try await set(json(bar))
        _ = frame()
        precondition(old.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(copies.count == 4, "Edited charts reject retained exports")
        key(48, "\t", shift: true)
        key(49, " ")
        precondition(copies.count == 5 && copies.last == UIChart.data(bar))
        try await export("chart-signed-grouped-bars")
        try await set(json(UILibrary.chartExample(2)))
        try await export("chart-single-point")
        window.setContentSize(NSSize(width: 200, height: 300))
        view.frame.size = NSSize(width: 200, height: 300)
        for _ in 0..<22 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        precondition(frame().hits.contains { $0.value.hasPrefix("Chart needs more room.") })
        precondition(frame().hits.contains(where: UIDocumentControls.isCopy))
        try await export("chart-small-data-recovery")
        window.setContentSize(NSSize(width: 1000, height: 720))
        view.frame.size = NSSize(width: 1000, height: 720)
        for _ in 0..<22 {
            _ = frame()
            try await Task.sleep(for: .milliseconds(16))
        }
        let huge = Double.greatestFiniteMagnitude
        let extremes = Plot(
            title: "Extreme ranges", xLabel: "Input", yLabel: "Value",
            series: (0..<16).map {
                .init(
                    "Series \($0+1)", style: $0 % 2 == 0 ? .line : .scatter,
                    points: [.init(-huge, -huge), .init(0, 0), .init(huge, huge)])
            })
        try await set(json(extremes))
        try await export("chart-extreme-many-series")
        try await set("{\"series\":[]}")
        precondition(frame().hits.contains { $0.value.hasPrefix("No measurements yet.") })
        precondition(!frame().hits.contains(where: UIDocumentControls.isCopy))
        try await export("chart-empty")
        key(48, "\t")
        key(36, "\r")
        precondition(
            frame().textDocuments.contains { $0.text.contains("{\"series\":[]}") },
            "Empty chart source recovery stays in its owning pane")
        precondition(store.onPresentResource?("chart", .chart) == true)
        try await set("{ invalid chart")
        precondition(frame().hits.contains { $0.value.hasPrefix("Couldn’t display chart.") })
        try await export("chart-invalid")
        precondition(store.onPresentResource?("other", .markdown) == true)
        _ = frame()
        precondition(old.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(copies.count == 5)
        precondition(!view.chartIsAnimating && view.chartTrackedCount == 0)
        var detachedCopies: [String] = []
        let detached = try ResourceWindowController(
            store: store, id: "detached", copyText: { detachedCopies.append($0) })
        detached.showWindow(nil)
        try await wait { detached.window?.isVisible == true }
        detached.surface.draw()
        let retained = (detached.surface.accessibilityChildren() ?? []).compactMap {
            $0 as? NSAccessibilityElement
        }.first { $0.accessibilityLabel() == "Copy chart data" }!
        detached.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: detached.window!.windowNumber, context: nil, characters: "\t",
                charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)!)
        detached.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: detached.window!.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        precondition(detachedCopies == [initialData])
        for theme in [ColorTheme.light, .sting] {
            try PreviewSurfaces.export(
                detached, name: "chart-detached-" + theme.rawValue, theme: theme, device: device,
                output: output)
        }
        let changedDocument = try await engine.openDocument("detached")!
        let changedText = try json(updated)
        _ = try await engine.saveDocument(changedDocument, text: changedText)
        try await wait { store.snapshot.node("detached")?.content.text == changedText }
        detached.surface.draw()
        let detachedShouldMove =
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && detached.window!.occlusionState.contains(.visible)
        precondition(detached.surface.chartIsAnimating == detachedShouldMove)
        detached.surface.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: detached.window!.windowNumber, context: nil, characters: "\r",
                charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        precondition(detachedCopies.count == 2 && detachedCopies.last == UIChart.data(updated))
        detached.close()
        precondition(!detached.surface.chartIsAnimating)
        detached.showWindow(nil)
        try await wait { detached.window?.isVisible == true }
        detached.surface.draw()
        precondition(!detached.surface.chartIsAnimating)
        let detachedDocument = try await engine.openDocument("detached")!
        _ = try await engine.saveDocument(detachedDocument, text: "{\"series\":[]}")
        try await wait { store.snapshot.node("detached")?.content.text == "{\"series\":[]}" }
        detached.surface.draw()
        precondition(PreviewSurfaces.frame(detached).hits.contains { $0.action == .resourceText })
        for code: UInt16 in [48, 36] {
            let characters = code == 48 ? "\t" : "\r"
            detached.surface.keyDown(
                with: NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: detached.window!.windowNumber, context: nil,
                    characters: characters, charactersIgnoringModifiers: characters,
                    isARepeat: false, keyCode: code)!)
        }
        detached.surface.draw()
        precondition(
            PreviewSurfaces.frame(detached).textDocuments.contains {
                $0.text.contains("{\"series\":[]}")
            }, "Detached empty charts can recover their source with the keyboard")
        detached.close()
        precondition(retained.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(detachedCopies.count == 2)
        window.close()
        precondition(old.accessibilityPerformPress())
        try await Task.sleep(for: .milliseconds(20))
        precondition(copies.count == 5 && !view.chartIsAnimating)
        await settings.flush()
        await engine.shutdown()
        print(
            "Chart native checks passed: workspace/detached data motion, interrupted reversal, settling without idle ticks, current data copy during motion, hide/close/reopen lifecycle, signed grouped bars, singleton/finite extremes, narrow/short recovery, accessible summaries, keyboard/pointer/AX exact copy, empty source recovery and edited/replaced/closed rejection"
        )
    }
}
