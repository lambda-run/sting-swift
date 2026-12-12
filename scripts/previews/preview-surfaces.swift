import OneShotUIAppKit
import StingAppKit
import AppKit
import MetalKit
import StingProtocol
import StingProviders
import StingRuntime
import StingRender

/// Production controllers with isolated settings and an in-memory runtime.
/// Exports composite the actual Metal output with native field values, fonts
/// and cell drawing frames. Editing carets/selections are outside this export.
@main enum PreviewSurfaces {
    @MainActor static func main() async throws {
        setenv("STING_PROFILE_OFFLINE", "1", 1)
        _ = NSApplication.shared
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw MetalBackend.RenderError.unavailable
        }
        let args = Array(CommandLine.arguments.dropFirst())
        let notificationsOnly = args.first == "--notifications"
        let formsOnly = args.first == "--forms"
        let connectionsOnly = args.first == "--connections"
        let choicesOnly = args.first == "--choices"
        let dialogsOnly = args.first == "--dialogs"
        let listsOnly = args.first == "--lists"
        let openViewsOnly = args.first == "--open-views"
        let sessionsOnly = args.first == "--sessions"
        let responsesOnly = args.first == "--responses"
        let sourcesOnly = args.first == "--sources"
        let documentsOnly = args.first == "--documents"
        let linksOnly = args.first == "--links"
        let chartsOnly = args.first == "--charts"
        let preparationOnly = args.first == "--document-preparation"
        let editorsOnly = args.first == "--editors"
        let mediaOnly = args.first == "--media"
        let imagesOnly = args.first == "--images"
        let contentOnly = args.first == "--content"
        let tabsOnly = args.first == "--tabs"
        let checking =
            args.first == "--check" || notificationsOnly || formsOnly || connectionsOnly
            || choicesOnly || dialogsOnly || listsOnly || openViewsOnly || tabsOnly || contentOnly
            || imagesOnly || mediaOnly || editorsOnly || sessionsOnly || responsesOnly
            || sourcesOnly || documentsOnly || linksOnly || chartsOnly || preparationOnly
        let output = URL(
            fileURLWithPath: (checking ? args.dropFirst().first : args.first)
                ?? "dist/surfaces/after", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        if choicesOnly {
            try await ChoiceSurfaceChecks.run(output: output, device: device)
            return
        }
        if dialogsOnly {
            try await DialogSurfaceChecks.run(output: output, device: device)
            return
        }
        if listsOnly {
            try await ListSurfaceChecks.run(output: output, device: device)
            return
        }
        if openViewsOnly {
            try await OpenViewsSurfaceChecks.run(output: output, device: device)
            return
        }
        if sessionsOnly {
            try await SessionSurfaceChecks.run(output: output, device: device)
            return
        }
        if responsesOnly {
            try await ResponseSurfaceChecks.run(output: output, device: device)
            return
        }
        if sourcesOnly {
            try await SourceSurfaceChecks.run(output: output, device: device)
            return
        }
        if documentsOnly {
            try await DocumentSurfaceChecks.run(output: output, device: device)
            return
        }
        if linksOnly {
            try await LinkSurfaceChecks.run(output: output, device: device)
            return
        }
        if chartsOnly {
            try await ChartSurfaceChecks.run(output: output, device: device)
            return
        }
        if preparationOnly {
            try await DocumentPreparationSurfaceChecks.run(output: output, device: device)
            return
        }
        if editorsOnly {
            try await EditorSurfaceChecks.run(output: output, device: device)
            return
        }
        if mediaOnly {
            try await MediaSurfaceChecks.run(output: output, device: device)
            return
        }
        if imagesOnly {
            try await ImageSurfaceChecks.run(output: output, device: device)
            return
        }
        if contentOnly {
            try await ContentSurfaceChecks.run(output: output, device: device)
            return
        }
        if tabsOnly {
            try await TabSurfaceChecks.run(output: output, device: device)
            return
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-surfaces-" + UUID().uuidString)
        let domain = "run.lambda.sting.surfaces." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: directory)
        }
        let settings = DesktopSettings(defaults: defaults)
        await settings.connect(directory: directory)
        let engine = try WorkspaceEngine()
        let store = WorkspaceStore(
            engine: engine, workingDirectory: directory.path, settings: settings,
            dataDirectory: directory, chatGPT: ChatGPTAccount(restoreCredentials: false),
            notificationDefaults: defaults)
        if notificationsOnly {
            try await NotificationSurfaceChecks.run(store: store, output: output, device: device)
            await settings.flush()
            await engine.shutdown()
            return
        }
        if formsOnly {
            try await FormSurfaceChecks.run(store: store, output: output, device: device)
            await settings.flush()
            await engine.shutdown()
            return
        }
        let preferences = try KeyboardSettingsController(store: store)
        let palette = try MetalCommandPalette(store: store, showSetting: preferences.showSetting)
        let connections = try ConnectionController(store: store)
        let notifications = try NotificationController(store: store)
        defer {
            preferences.close()
            palette.close()
            connections.close()
            notifications.close()
        }
        if connectionsOnly {
            try await FeedbackSurfaceChecks.run(
                store: store, notifications: notifications, output: output, device: device)
            await settings.flush()
            await engine.shutdown()
            return
        }
        var metrics: [String: Double] = [:]
        for theme in [ColorTheme.light, .sting] {
            for (name, controller) in [
                ("settings", preferences as SurfaceWindowController),
                ("palette", palette as SurfaceWindowController),
                ("connections", connections as SurfaceWindowController),
                ("notifications-empty", notifications as SurfaceWindowController),
            ] {
                try export(
                    controller, name: "\(name)-\(theme.rawValue)", theme: theme, device: device,
                    output: output)
            }
        }
        store.recordNotice(
            kind: .finished, title: "Workspace ready",
            detail: "The review is complete and ready to open.")
        store.recordNotice(
            kind: .connection, title: "Model connected", detail: "Your selected model is ready.")
        store.recordNotice(
            kind: .error, title: "Model load failed",
            detail: "The service is unavailable. Your saved settings are unchanged.")
        for theme in [ColorTheme.light, .sting] {
            try export(
                notifications, name: "notifications-populated-\(theme.rawValue)", theme: theme,
                device: device, output: output)
        }
        for group in try SettingsRegistry(GeneralSettings.definitions).groups {
            preferences.handle(HitRegion(Rect(0, 0, 1, 1), .choose, group.id.rawValue))
            for theme in [ColorTheme.light, .sting] {
                try export(
                    preferences, name: "category-" + group.id.rawValue + "-" + theme.rawValue,
                    theme: theme, device: device, output: output)
            }
        }
        preferences.handle(HitRegion(Rect(24, 54, 130, 36), .choose, "keyboard"))
        preferences.scroll(33.5)
        try export(
            preferences, name: "keyboard-scrolled-light", theme: .light, device: device,
            output: output)
        let keyboard = frame(preferences)
        let viewport = keyboard.commands.compactMap { command -> Rect? in
            if case .clip(let rect) = command { return rect }
            return nil
        }.first!
        let clipped = keyboard.hits.filter {
            $0.action == .select
                && ($0.rect.y < viewport.y
                    || $0.rect.y + $0.rect.height > viewport.y + viewport.height)
        }
        metrics["keyboardTargetsOutsideViewport"] = Double(clipped.count)
        let field = palette.surface.subviews.compactMap { $0 as? NSTextField }.first!
        for (name, query) in [("query", "pane close"), ("empty", "no-such-command-9217")] {
            field.stringValue = query
            palette.controlTextDidChange(
                Notification(name: NSControl.textDidChangeNotification, object: field))
            try export(
                palette, name: "palette-\(name)-light", theme: .light, device: device,
                output: output)
        }
        field.stringValue = ""
        palette.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
        for (name, controller) in [
            ("settings", preferences as SurfaceWindowController),
            ("palette", palette as SurfaceWindowController),
        ] {
            let began = ProcessInfo.processInfo.systemUptime
            for _ in 0..<200 { _ = frame(controller) }
            metrics[name + "ComposeMilliseconds"] =
                (ProcessInfo.processInfo.systemUptime - began) * 5
        }
        let json = try JSONSerialization.data(
            withJSONObject: metrics, options: [.prettyPrinted, .sortedKeys])
        try json.write(to: output.appendingPathComponent("metrics.json"))
        print(String(decoding: json, as: UTF8.self))
        if checking {
            try await check(
                preferences: preferences, palette: palette, settings: settings, output: output,
                device: device)
            try await FeedbackSurfaceChecks.run(
                store: store, notifications: notifications, output: output, device: device)
            try await FormSurfaceChecks.run(store: store, output: output, device: device)
            try await ChoiceSurfaceChecks.run(output: output, device: device)
            try await DialogSurfaceChecks.run(store: store, output: output, device: device)
            try await ListSurfaceChecks.run(output: output, device: device)
            try await OpenViewsSurfaceChecks.run(output: output, device: device)
            try await TabSurfaceChecks.run(output: output, device: device)
            try await ContentSurfaceChecks.run(output: output, device: device)
            try await ImageSurfaceChecks.run(output: output, device: device)
            try await MediaSurfaceChecks.run(output: output, device: device)
            try await EditorSurfaceChecks.run(output: output, device: device)
            try await SessionSurfaceChecks.run(output: output, device: device)
            try await ResponseSurfaceChecks.run(output: output, device: device)
            try await SourceSurfaceChecks.run(output: output, device: device)
            try await DocumentSurfaceChecks.run(output: output, device: device)
            try await LinkSurfaceChecks.run(output: output, device: device)
            try await ChartSurfaceChecks.run(output: output, device: device)
            try await DocumentPreparationSurfaceChecks.run(output: output, device: device)
        }
        await settings.flush()
        await engine.shutdown()
    }

    @MainActor static func frame(_ controller: SurfaceWindowController) -> DisplayList {
        let size = controller.surface.bounds.size
        return controller.surface.compose?(size.width, size.height)
            ?? DisplayList(width: size.width, height: size.height)
    }
    @MainActor static func export(
        _ controller: SurfaceWindowController, name: String, theme: ColorTheme,
        device: MTLDevice, output: URL
    ) throws {
        // Static review frames show settled semantic state. Motion itself is
        // verified by the separate spring tests and animation-frame exporter.
        controller.motion.reset()
        try export(
            frame(controller), from: controller.surface, name: name, theme: theme, device: device,
            output: output)
    }
    @MainActor static func export(
        _ list: DisplayList, from view: NSView, name: String, theme: ColorTheme, device: MTLDevice,
        output: URL
    ) throws {
        var appearance = Appearance()
        appearance.selectTheme(theme)
        let renderer = try MetalBackend(device: device, appearance: appearance)
        renderer.frame = list
        if let backend = (view as? MTKView)?.delegate as? MetalBackend {
            renderer.copyPreparedImages(from: backend)
        }
        // Docked composers inherit their pane's canvas in the app. Supply that
        // same opaque backing when rendering the isolated child surface.
        renderer.frame.commands.insert(
            .fill(Rect(0, 0, list.width, list.height), theme.resolve(.panel)), at: 0)
        let size = CGSize(width: list.width, height: list.height), scale = 2.0
        let metal = try renderer.image(size: size, scale: scale)
        let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
            bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        NSImage(cgImage: metal, size: size).draw(in: NSRect(origin: .zero, size: size))
        // Composite embedded production surfaces and their native fields too.
        for child in view.subviews.compactMap({ $0 as? MTKView }) where !child.isHidden {
            guard let backend = child.delegate as? MetalBackend else { continue }
            let childRenderer = try MetalBackend(device: device, appearance: appearance)
            if let canvas = child as? SurfaceCanvas {
                childRenderer.frame =
                    canvas.compose?(canvas.bounds.width, canvas.bounds.height) ?? backend.frame
            } else {
                childRenderer.frame = backend.frame
            }
            childRenderer.copyPreparedImages(from: backend)
            let childImage = try childRenderer.image(size: child.bounds.size, scale: scale)
            NSImage(cgImage: childImage, size: child.bounds.size).draw(
                in: child.convert(child.bounds, to: view))
        }
        func visibleSubviews(_ parent: NSView) -> [NSView] {
            parent.subviews.filter { !$0.isHidden }.flatMap { [$0] + visibleSubviews($0) }
        }
        NSAppearance(named: theme.isLight ? .aqua : .darkAqua)!.performAsCurrentDrawingAppearance {
            for field in visibleSubviews(view).compactMap({ $0 as? NSTextField })
            where !field.isHidden {
                let placeholder = field.stringValue.isEmpty
                let value =
                    placeholder
                    ? (field.placeholderString ?? "")
                    : (field is NSSecureTextField
                        ? String(repeating: "•", count: field.stringValue.count)
                        : field.stringValue)
                let paragraph = NSMutableParagraphStyle()
                paragraph.lineBreakMode = .byTruncatingTail
                paragraph.alignment = field.alignment
                let bounds = field.cell?.drawingRect(forBounds: field.bounds) ?? field.bounds
                let rect = field.convert(bounds, to: view)
                NSAttributedString(
                    string: value,
                    attributes: [
                        .font: field.font ?? NSFont.systemFont(ofSize: 13),
                        .foregroundColor: placeholder
                            ? NSColor.placeholderTextColor : (field.textColor ?? .labelColor),
                        .paragraphStyle: paragraph,
                    ]
                ).draw(in: rect)
            }
            for scroll in visibleSubviews(view).compactMap({ $0 as? NSScrollView })
            where !scroll.isHidden {
                guard let editor = scroll.documentView as? NSTextView,
                    let container = editor.textContainer
                else { continue }
                context.saveGState()
                context.clip(to: scroll.contentView.convert(scroll.contentView.bounds, to: view))
                let origin = editor.convert(editor.textContainerOrigin, to: view)
                if editor.string.isEmpty, let placeholder = NativeTextArea.placeholder(for: editor) {
                    NSAttributedString(
                        string: placeholder,
                        attributes: [
                            .font: editor.font ?? NSFont.systemFont(ofSize: 13),
                            .foregroundColor: NSColor.placeholderTextColor,
                        ]
                    )
                    .draw(
                        in: NSRect(
                            origin: origin,
                            size: NSSize(
                                width: container.containerSize.width, height: editor.bounds.height))
                    )
                } else {
                    let content = NSMutableAttributedString(
                        attributedString: editor.attributedString())
                    let ranges =
                        content.string.isEmpty ? [] : [NSRange(location: 0, length: content.length)]
                    for range in ranges {
                        content.enumerateAttribute(.stingResourceID, in: range) {
                            reference, range, _ in
                            let ink = theme.resolve(
                                reference == nil ? (editor.isEditable ? .text : .muted) : .accent)
                            content.addAttribute(
                                .foregroundColor,
                                value: NSColor(
                                    calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: 1),
                                range: range)
                        }
                    }
                    let storage = NSTextStorage(attributedString: content),
                        manager = NSLayoutManager()
                    let copy = NSTextContainer(size: container.containerSize)
                    copy.lineFragmentPadding = container.lineFragmentPadding
                    storage.addLayoutManager(manager)
                    manager.addTextContainer(copy)
                    manager.ensureLayout(for: copy)
                    let range = manager.glyphRange(for: copy)
                    manager.drawBackground(forGlyphRange: range, at: origin)
                    manager.drawGlyphs(forGlyphRange: range, at: origin)
                }
                context.restoreGState()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = context.makeImage()!
        let path = output.appendingPathComponent(name + ".png")
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(
            to: path)
        print(path.path)
    }

    @MainActor static func check(
        preferences: KeyboardSettingsController, palette: MetalCommandPalette,
        settings: DesktopSettings,
        output: URL, device: MTLDevice
    ) async throws {
        func search(_ controller: SurfaceWindowController) -> NSTextField {
            controller.surface.subviews.compactMap { $0 as? NSTextField }.first!
        }
        func type(_ text: String, in controller: SurfaceWindowController) {
            let field = search(controller)
            field.stringValue = text
            let note = Notification(name: NSControl.textDidChangeNotification, object: field)
            if let settings = controller as? KeyboardSettingsController {
                settings.controlTextDidChange(note)
            }
            if let palette = controller as? MetalCommandPalette {
                palette.controlTextDidChange(note)
            }
        }
        func contains(_ text: String, in list: DisplayList) -> Bool {
            list.commands.contains { command in
                switch command {
                case .text(_, let value, _, _, _), .centerText(_, let value, _, _, _),
                    .rightText(_, let value, _, _, _):
                    value == text
                default: false
                }
            }
        }
        func key(_ code: UInt16, _ characters: String, modifiers: NSEvent.ModifierFlags = [])
            -> NSEvent
        {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: preferences.window!.windowNumber, context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        }
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        for group in registry.groups {
            preferences.handle(HitRegion(Rect(0, 0, 1, 1), .choose, group.id.rawValue))
            let definitions = registry.definitions(in: group),
                expected = Set(definitions.map { $0.id.rawValue })
            var reached = Set<String>()
            preferences.scroll(-1_000_000)
            // Categories can contain action rows and more rows than one viewport.
            // Verify complete reachability without pretending clipped rows are visible.
            for _ in 0..<(definitions.count * 3 + 4) {
                let list = frame(preferences),
                    visibleIDs = Set(list.hits.filter { $0.action == .select }.map(\.value))
                precondition(
                    visibleIDs.isSubset(of: expected),
                    "Categories must not leak settings from another group")
                reached.formUnion(visibleIDs)
                for definition in definitions {
                    if case .action(let command) = definition.control,
                        list.hits.contains(where: {
                            $0.action == .run && $0.value == command.rawValue
                        })
                    {
                        reached.insert(definition.id.rawValue)
                    }
                }
                if reached == expected { break }
                preferences.scroll(64)
            }
            precondition(
                reached == expected,
                "Every category setting must be reachable, including action rows")
            preferences.scroll(-1_000_000)
            let list = frame(preferences)
            precondition(
                list.hits.contains {
                    $0.value == group.id.rawValue
                        && $0.accessibility.label == group.title + ", selected"
                })
            for hit in list.hits where hit.action == .select {
                precondition(
                    hit.rect.x >= 220, "Preference targets cannot cover the category sidebar")
            }
        }
        preferences.handle(
            HitRegion(Rect(0, 0, 1, 1), .choose, AppearanceSettings.group.id.rawValue))
        type("dictation", in: preferences)
        precondition(
            frame(preferences).hits.contains {
                $0.action == .select && $0.value == GeneralSettings.voice.id.rawValue
            },
            "Searching Appearance must also find Voice settings")
        preferences.handle(
            frame(preferences).hits.first { $0.accessibility.label == "Clear search" }!)
        precondition(
            frame(preferences).hits.contains {
                $0.action == .select && $0.value == AppearanceSettings.theme.id.rawValue
            },
            "Clearing search must restore the selected category")
        preferences.showSetting(AppearanceSettings.paneGap.id)
        let originalGap = settings.value.appearance.paneGap
        var bounded = settings.value
        bounded.appearance.paneGap = AppearanceSettings.paneGapRange.upperBound
        try settings.apply(bounded, base: settings.value)
        let gapID = AppearanceSettings.paneGap.id.rawValue, boundary = frame(preferences)
        precondition(
            !boundary.hits.contains { $0.value == gapID && $0.action == .up },
            "The shared Settings stepper must disable its upper boundary")
        let decrease = boundary.hits.first { $0.value == gapID && $0.action == .down }!
        precondition(decrease.keyboardID == "stepper:\(gapID):down")
        preferences.handle(decrease)
        precondition(
            settings.value.appearance.paneGap == AppearanceSettings.paneGapRange.upperBound - 2)
        var restored = settings.value
        restored.appearance.paneGap = originalGap
        try settings.apply(restored, base: settings.value)
        precondition(
            frame(preferences).hits.contains {
                $0.value == AppearanceSettings.layoutGroup.id.rawValue
                    && $0.accessibility.label == "Layout, selected"
            },
            "Palette links must open the setting's category")
        precondition(preferences.surface.keyAction?(key(48, "\t")) == true)
        precondition(
            frame(preferences).hits.contains {
                $0.value == GeneralSettings.group.id.rawValue
                    && $0.accessibility.label == "Workspace, selected"
            })
        precondition(preferences.surface.keyAction?(key(48, "\t", modifiers: .shift)) == true)
        precondition(
            frame(preferences).hits.contains {
                $0.value == AppearanceSettings.layoutGroup.id.rawValue
                    && $0.accessibility.label == "Layout, selected"
            })
        preferences.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "general"))
        type("column dividers", in: preferences)
        var list = frame(preferences)
        precondition(
            list.hits.filter { $0.action == .select }.count == 1,
            "Settings search must filter by aliases and words")
        precondition(contains("Tree column dividers", in: list))
        try export(
            preferences, name: "settings-filtered-light", theme: .light, device: device,
            output: output)
        type("no-such-setting-7821", in: preferences)
        list = frame(preferences)
        precondition(
            contains("No settings found", in: list) && !list.hits.contains { $0.action == .select })
        try export(
            preferences, name: "settings-empty-light", theme: .light, device: device, output: output
        )
        preferences.handle(list.hits.first { $0.accessibility.label == "Clear search" }!)
        precondition(search(preferences).stringValue.isEmpty)
        preferences.window?.makeFirstResponder(preferences.surface)
        let compose = preferences.surface.compose
        var focusedPaint = false
        preferences.surface.compose = { width, height in
            let list = compose?(width, height) ?? DisplayList(width: width, height: height)
            let field = search(preferences).frame
            focusedPaint =
                focusedPaint
                || list.commands.contains { command in
                    if case .roundedStroke(let rect, _, 2, let ink) = command {
                        return ink.role == .accent && rect.contains(field.midX, field.midY)
                    }
                    return false
                }
            return list
        }
        preferences.surface.needsDisplay = false
        preferences.window?.makeFirstResponder(search(preferences))
        precondition(
            preferences.surface.needsDisplay || focusedPaint,
            "Focusing a native field must paint or invalidate its GPU focus outline before typing")
        preferences.surface.compose = compose
        preferences.window?.makeFirstResponder(preferences.surface)
        precondition(
            preferences.surface.performKeyEquivalent(with: key(3, "f", modifiers: .command)))
        precondition(
            search(preferences).currentEditor() != nil,
            "Command-F must focus the actual native search field")
        preferences.window?.makeFirstResponder(preferences.surface)
        preferences.surface.setBoundsSize(NSSize(width: 860, height: 350))
        preferences.scroll(10_000)
        precondition(
            !contains(GeneralSettings.navigation.title, in: frame(preferences)),
            "The short viewport must actually scroll its first row out of view")
        preferences.surface.setBoundsSize(NSSize(width: 980, height: 1400))
        precondition(
            contains(GeneralSettings.navigation.title, in: frame(preferences)),
            "Enlarging the viewport must clamp a stale scroll offset in the selected Workspace category"
        )
        preferences.surface.setBoundsSize(NSSize(width: 860, height: 680))
        preferences.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "keyboard"))
        preferences.scroll(33.5)
        list = frame(preferences)
        let area = list.commands.compactMap {
            if case .clip(let rect) = $0 { return rect }
            return nil
        }.first!
        for hit in list.hits where hit.action == .select {
            precondition(
                hit.rect.y >= area.y && hit.rect.y + hit.rect.height <= area.y + area.height,
                "Clipped shortcut rows must not expose hidden targets")
        }
        let partial = list.hits.first { $0.action == .select && $0.rect.height < 32 }!
        preferences.handle(partial)
        list = frame(preferences)
        let binding = preferences.surface.subviews.compactMap { $0 as? NSTextField }.last!
        precondition(
            !binding.isHidden, "Clicking a partial row must reveal the editor before focusing it")
        precondition(
            (binding.currentEditor() as? NSTextView)?.string == binding.stringValue,
            "The active native editor must display the selected binding")
        for command in list.commands {
            if case .roundedStroke(let rect, _, 2, let ink) = command, ink.role == .accent {
                precondition(
                    rect.y >= area.y && rect.y + rect.height <= area.y + area.height,
                    "A revealed editor's focus ring must not clip at the list edge")
            }
        }
        type("theme light", in: preferences)
        let command = frame(preferences).hits.first {
            $0.action == .select && $0.value == CommandID.themeLight.rawValue
        }!
        preferences.handle(command)
        func edit(_ text: String) {
            binding.stringValue = text
            preferences.controlTextDidChange(
                Notification(name: NSControl.textDidChangeNotification, object: binding))
        }
        edit("ctrl+alt+shift+9")
        preferences.handle(
            HitRegion(Rect(0, 0, 1, 1), .choose, GeneralSettings.voiceGroup.id.rawValue))
        preferences.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "keyboard"))
        type("theme light", in: preferences)
        let restoredCommand = frame(preferences).hits.first {
            $0.action == .select && $0.value == CommandID.themeLight.rawValue
        }!
        preferences.handle(restoredCommand)
        precondition(
            binding.stringValue == "ctrl+alt+shift+9",
            "Switching categories must preserve pending shortcut edits")
        preferences.handle(HitRegion(Rect(0, 0, 1, 1), .apply))
        edit("ctrl+alt+shift+8")
        await settings.flush()
        for _ in 0..<100
        where !contains("Saved. New shortcut edits are pending.", in: frame(preferences)) {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            binding.stringValue == "ctrl+alt+shift+8",
            "An in-flight save must not replace newer typed edits")
        precondition(contains("Saved. New shortcut edits are pending.", in: frame(preferences)))
        preferences.handle(HitRegion(Rect(0, 0, 1, 1), .apply))
        await settings.flush()
        for _ in 0..<100 where contains("Saving…", in: frame(preferences)) {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(
            settings.value.keyboard.bindings[CommandID.themeLight.rawValue] == "ctrl+alt+shift+8")
        let persisted = try JSONDecoder().decode(
            UserSettings.self, from: Data(contentsOf: settings.file!))
        precondition(
            persisted.keyboard.bindings[CommandID.themeLight.rawValue] == "ctrl+alt+shift+8")
        precondition(
            !frame(preferences).hits.contains { $0.action == .apply },
            "Apply must be inactive after its draft is saved")
        try export(
            preferences, name: "keyboard-saved-light", theme: .light, device: device, output: output
        )
        type("pane close", in: palette)
        precondition(
            frame(palette).hits.contains {
                $0.accessibility.label?.hasPrefix("Close Active Pane") == true
            }, "Palette search must accept words in a different order")
        type("theme light", in: palette)
        precondition(
            contains("⌃⌥⇧8", in: frame(palette)),
            "Cached palette entries must refresh when shortcuts change")
        palette.handle(frame(palette).hits.first { $0.accessibility.label == "Clear search" }!)
        precondition(search(palette).stringValue.isEmpty)
        func selectedResult() -> String? {
            frame(palette).hits.first {
                $0.action == .run && $0.accessibility.label?.hasSuffix(", selected") == true
            }?.value
        }
        let first = selectedResult()
        palette.scroll(5)
        precondition(
            selectedResult() == first, "A small trackpad delta must not skip a whole command")
        palette.scroll(32)
        precondition(
            selectedResult() != first, "A row of accumulated movement must advance selection")
        preferences.surface.setBoundsSize(NSSize(width: 920, height: 760))
        let windowsBefore = NSApp.windows.filter { $0.isVisible }.count
        preferences.showModelAccounts()
        let connectionsFrame = frame(preferences)
        precondition(
            connectionsFrame.hits.contains {
                $0.value == "connections" && $0.accessibility.label == "Connections, selected"
            })
        precondition(
            !connectionsFrame.hits.contains { $0.action == .connections },
            "Connections must be a category, not a popup launcher")
        let embedded = preferences.surface.subviews.compactMap { $0 as? SurfaceCanvas }.first!
        precondition(!embedded.isHidden && embedded.window === preferences.window)
        let embeddedFrame = embedded.compose!(embedded.bounds.width, embedded.bounds.height)
        precondition(
            !embeddedFrame.hits.contains { $0.action == .windowClose },
            "The embedded form must not have another window header")
        precondition(
            NSApp.windows.filter { $0.isVisible }.count <= windowsBefore + 1,
            "Opening Connections must not stack another window")
        try export(
            preferences, name: "settings-connections-light", theme: .light, device: device,
            output: output)
        try export(
            preferences, name: "settings-connections-dark", theme: .atomDark, device: device,
            output: output)
        preferences.handle(HitRegion(Rect(0, 0, 1, 1), .choose, "keyboard"))
        _ = frame(preferences)
        precondition(embedded.isHidden, "Leaving Connections must hide its native fields")
        print(
            "Production surface checks passed: category isolation, global settings search, category restore, palette routing, Tab/Shift-Tab, shortcut draft preservation, settings search, empty/clear, native focus, resize clamping, clipped targets, row reveal, in-flight save preservation, ranked palette search and shortcut cache refresh"
        )
    }
}
