import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum OverlayPose: String, CaseIterable {
        case tourSource = "tour-source"
        case tourFirst = "tour-first"
        case tourThirdMoving = "tour-third-moving"
        case basicOpen = "palette-basic-open"
        case basicQuery = "palette-basic-query"
        case asyncLoading = "palette-async-loading"
        case asyncResults = "palette-async-results"
        case asyncPeople = "palette-async-people"
        case asyncDeep = "palette-async-deep"
        case alertPending = "alert-pending"
        case alertError = "alert-error"
        case alertSuccess = "alert-success-toast"
        var card: Int {
            switch self {
            case .tourSource, .tourFirst, .tourThirdMoving: 131
            case .basicOpen, .basicQuery: 132
            case .asyncLoading, .asyncResults, .asyncPeople, .asyncDeep: 133
            default: 134
            }
        }
        var frames: Int {
            switch self {
            case .tourSource: 48
            case .tourFirst, .basicOpen: 96
            case .tourThirdMoving, .asyncPeople: 138
            case .basicQuery: 110
            case .asyncLoading: 90
            case .asyncResults, .asyncDeep: 126
            case .alertPending: 102
            case .alertError: 150
            case .alertSuccess: 234
            }
        }
        var time: Double { Double(frames) / 60 }
    }
    private enum OverlayRenderError: Error { case invalid(String) }
    private struct OverlayRequestEvidence: Codable {
        let generation: Int, loader: String, page: [String], query: String
    }
    private struct OverlayRowEvidence: Codable {
        let owner, id, label: String
        let hitIndex, rowIndex: Int
        let active, onScreen: Bool
        let bounds, visibleBounds: Rect
    }
    private struct OverlayPaletteEvidence: Codable {
        let owner: String, open, mounted, loading, virtualized: Bool
        let query: String, pages: [String], active, listCount, sourceCommandCount: Int
        let labels: [String], renderedRows: [Int], renderedOptionCount: Int
        let panel, header, input, list, footer: Rect?
        let scrollOffset, maximumScroll: Double
        let error: String?, request: OverlayRequestEvidence?
        let debounceDeadline, ownerDeadline: Double?
    }
    private struct OverlayEvidence: Codable {
        let file, pose, theme, sourceCommit: String
        let targetCard, frame, catalogComponentCount: Int
        let coverageCards: [Int]
        let width, height, time, scroll: Double
        let commands, hits: Int
        let cards, bodies, panels: [String: Rect]
        let states: [String: String], counts: [String: Int], clocks, deadlines: [String: Double]
        let palettes: [OverlayPaletteEvidence], virtualRows: [OverlayRowEvidence]
        let floatingBackdrops: [Rect], hitValues: [String]
        let finiteCommands, balancedClips, actualCardVisible, globalModalViewport,
            modalInputMaskVerified: Bool
        let focusVerification: String
    }

    /// Twelve real root-catalog states × two widths × three semantic palettes.
    /// Only the caller-supplied device and private renderer textures are used.
    /// This code creates no app, window, native editor or OS input/focus event.
    @MainActor static func renderOverlayPorts(to output: URL, device: MTLDevice) throws {
        guard UILibrary.componentCount >= 135 else {
            throw OverlayRenderError.invalid("Expected at least135 integrated catalog cards")
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var evidence: [OverlayEvidence] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for pose in OverlayPose.allCases {
                    let height = 1400.0, viewport = Rect(0, 0, width, height)
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    prepareOverlayBackground(&state, width: width, height: height)
                    var scroll = placeOverlayFrame(
                        &state, width: width, height: height, pose: pose, at: 0)
                    var modeledRestores = 0
                    for frame in 1...pose.frames {
                        let now = Double(frame) / 60
                        scroll = placeOverlayFrame(
                            &state, width: width, height: height, pose: pose, at: now)
                        try applyOverlayActions(pose, frame: frame, to: &state, at: now)
                        drainOverlayFocus(&state, at: now, modeledRestores: &modeledRestores)
                        scroll = placeOverlayFrame(
                            &state, width: width, height: height, pose: pose, at: now)
                        drainOverlayFocus(&state, at: now, modeledRestores: &modeledRestores)
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = pose.time
                    presentation.hintTime = pose.time
                    presentation.reduceMotion = false
                    try withOverlayHeights(state: state, at: pose.time) {
                        let bodies = UILibrary.overlayPortBodies(width: width, scroll: scroll)
                        guard let body = bodies[pose.card] else {
                            throw OverlayRenderError.invalid("Missing actual overlay body")
                        }
                        let card = UILibrary.card(pose.card, width: width, scroll: scroll)
                        let readable = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                        guard card.height > 0, body.height > 0, body.width > 0,
                            card.clipped(to: readable).height > 0,
                            body.x == card.x + 20, body.y == card.y, body.width == card.width - 40,
                            body.height == card.height
                        else {
                            throw OverlayRenderError.invalid(
                                "Target card or actual body is not visible/placed")
                        }
                        for index in 131...134 {
                            guard let expected = state.overlayPorts.heights[index], expected > 0,
                                abs(
                                    UILibrary.card(index, width: width, scroll: scroll).height
                                        - expected) < 1e-8
                            else {
                                throw OverlayRenderError.invalid(
                                    "Overlay component-height snapshot is not shared")
                            }
                        }
                        try assertOverlayPose(pose, state: state, body: body, viewport: viewport)
                        // Real shared glyph rendering is the fallback; no native
                        // text fields or placeholder screenshots are manufactured.
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            nativeField: false, presentation: presentation)
                        var overlays = DisplayList(width: width, height: height)
                        state.overlayPorts.drawOverlays(
                            viewport: viewport, focused: state.focusedValue, into: &overlays)
                        let backdrops = overlays.commands.compactMap { command -> Rect? in
                            if case .backdrop(let r, _, _) = command { return r }
                            return nil
                        }
                        try assertOverlayDisplay(
                            pose, state: state, list: list, overlays: overlays,
                            backdrops: backdrops, viewport: viewport)
                        let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard
                            let destination = CGImageDestinationCreateWithURL(
                                output.appendingPathComponent(name) as CFURL,
                                UTType.png.identifier as CFString, 1, nil)
                        else { throw OverlayRenderError.invalid("PNG destination") }
                        CGImageDestinationAddImage(destination, image, nil)
                        guard CGImageDestinationFinalize(destination) else {
                            throw OverlayRenderError.invalid("PNG write")
                        }
                        evidence.append(
                            overlayEvidence(
                                state: state, pose: pose, file: name, theme: theme.rawValue,
                                width: width, height: height, scroll: scroll, bodies: bodies,
                                list: list, backdrops: backdrops, modeledRestores: modeledRestores))
                    }
                }
            }
        }
        guard evidence.count == 72, Set(evidence.map(\.file)).count == 72 else {
            throw OverlayRenderError.invalid("Expected exactly 72 unique overlay exports")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(evidence).write(
            to: output.appendingPathComponent("overlays-fixtures.json"), options: .atomic)
        print(
            "Exported 72 offscreen overlay PNGs and model evidence for cards 131–134. No OS focus, desktop testing, or browser pixel-equivalence claim."
        )
    }

    private static func prepareOverlayBackground(
        _ state: inout UILibraryState, width: Double, height: Double
    ) {
        let readable = Rect(0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
        let column = max(0, UILibrary.card(132, width: width).width - 40)
        state.tagsOverTime.prepare(width: full, at: 0, visible: false, reducedMotion: true)
        state.upgradePrompt.prepare(width: max(0, UILibrary.card(112, width: width).width - 40))
        state.upgradePrompt.advance(at: 0, visible: false, reducedMotion: true)
        state.advancedTabs.prepare(
            width: column, viewportWidth: width, at: 0, visible: false, reducedMotion: true)
        state.toolbar.prepare(width: column)
        state.toolbar.advance(at: 0, visible: false, reducedMotion: true)
        state.linksAsButtons.prepare(width: column)
        state.linksAsButtons.advance(at: 0, visible: false, reducedMotion: true)
        state.asyncOptions.prepare(
            width: full, viewportWidth: width, viewportHeight: readable.height, at: 0,
            comboVisible: false, multipleVisible: false, reducedMotion: true)
        state.emojiPicker.advance(at: 0, visible: false, reducedMotion: true)
        state.emojiPicker.prepare(width: column, viewportHeight: readable.height)
        state.datePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: readable,
                at: 0,
                reducedMotion: true))
        state.diagramPorts.measure(
            .init(
                fullWidth: full,
                viewport: readable,
                at: 0,
                reducedMotion: true))
        state.collaborationPorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: readable))
    }
    @discardableResult private static func placeOverlayFrame(
        _ state: inout UILibraryState, width: Double, height: Double, pose: OverlayPose,
        at now: Double
    ) -> Double {
        let viewport = Rect(0, 0, width, height),
            column = max(0, UILibrary.card(132, width: width).width - 40)
        state.overlayPorts.measure(
            .init(
                fullWidth: column,
                viewport: viewport))
        var scroll = 0.0
        // Intrinsic sizing is pure. Prepare only after actual navigation/card
        // placement; one bounded second pass handles any changed card extent.
        for _ in 0..<2 {
            let previous = state.overlayPorts.heights
            scroll = withOverlayHeights(state: state, at: now) {
                let value = UILibrary.navigationScrollTarget(
                    pose.card, width: width, height: height)
                state.overlayPorts.prepare(
                    .init(
                        bodies: UILibrary.overlayPortBodies(width: width, scroll: value),
                        viewport: viewport,
                        at: now,
                        available: true,
                        reducedMotion: false))
                return value
            }
            state.overlayPorts.measure(
                .init(
                    fullWidth: column,
                    viewport: viewport))
            if previous == state.overlayPorts.heights { break }
        }
        return scroll
    }
    private static func applyOverlayActions(
        _ pose: OverlayPose, frame: Int, to state: inout UILibraryState, at now: Double
    ) throws {
        if frame == 60 {
            let accepted: Bool
            switch pose {
            case .tourSource: return
            case .tourFirst, .tourThirdMoving:
                accepted = state.overlayPorts.tour.activate("overlays.tour.start", at: now)
            case .basicOpen, .basicQuery:
                accepted = state.overlayPorts.basic.activate("overlays.palette.basic.open", at: now)
            case .asyncLoading, .asyncResults, .asyncPeople, .asyncDeep:
                accepted = state.overlayPorts.advanced.activate(
                    "overlays.palette.async.open", at: now)
            case .alertPending, .alertError, .alertSuccess:
                accepted = state.overlayPorts.alert.activate(
                    "overlays.alert.async.trigger", at: now)
            }
            guard accepted else {
                throw OverlayRenderError.invalid("Source open action rejected for \(pose.rawValue)")
            }
        }
        if frame == 72 {
            switch pose {
            case .basicQuery: state.overlayPorts.basic.input("chart", at: now)
            case .asyncLoading, .asyncResults: state.overlayPorts.advanced.input("fix", at: now)
            case .alertPending, .alertError, .alertSuccess:
                guard state.overlayPorts.alert.activate("overlays.alert.async.confirm", at: now)
                else { throw OverlayRenderError.invalid("First confirmation rejected") }
            default: break
            }
        }
        if frame == 90 {
            if pose == .asyncPeople {
                guard
                    state.overlayPorts.advanced.activate("overlays.palette.async.option.1", at: now)
                else { throw OverlayRenderError.invalid("Assign to page rejected") }
            }
            if pose == .asyncDeep {
                guard
                    state.overlayPorts.advanced.activate("overlays.palette.async.option.3", at: now)
                else { throw OverlayRenderError.invalid("Add label page rejected") }
            }
        }
        if frame == 96 {
            if pose == .tourThirdMoving {
                guard state.overlayPorts.tour.activate("overlays.tour.next", at: now) else {
                    throw OverlayRenderError.invalid("Tour second step rejected")
                }
            }
            if pose == .asyncPeople { state.overlayPorts.advanced.input("Bea", at: now) }
            if pose == .asyncDeep {
                guard
                    state.overlayPorts.advanced.activate("overlays.palette.async.option.0", at: now)
                else { throw OverlayRenderError.invalid("Type label page rejected") }
            }
        }
        if frame == 132, pose == .tourThirdMoving {
            guard state.overlayPorts.tour.activate("overlays.tour.next", at: now) else {
                throw OverlayRenderError.invalid("Tour third step rejected")
            }
        }
        if frame == 150, pose == .alertSuccess {
            guard state.overlayPorts.alert.dialog.error == UILibraryAsyncAlertDialogState.failure,
                state.overlayPorts.alert.activate("overlays.alert.async.confirm", at: now)
            else { throw OverlayRenderError.invalid("Source error/retry sequence missing") }
        }
    }
    private static func drainOverlayFocus(
        _ state: inout UILibraryState, at now: Double, modeledRestores: inout Int
    ) {
        for effect in state.overlayPorts.tour.takeEffects() {
            if case .focusNext = effect { state.focusedValue = "overlays.tour.next" }
        }
        for effect in state.overlayPorts.basic.takeEffects() {
            switch effect {
            case .focusSearch: state.focusedValue = state.overlayPorts.basic.editorID
            case .restoreFocus(let token):
                modeledRestores += 1
                state.focusedValue = "overlays.palette.basic.open"
                state.overlayPorts.basic.didRestoreFocus(token: token, at: now)
            default: break
            }
        }
        for effect in state.overlayPorts.advanced.takeEffects() {
            switch effect {
            case .focusSearch: state.focusedValue = state.overlayPorts.advanced.editorID
            case .restoreFocus(let token):
                modeledRestores += 1
                state.focusedValue = "overlays.palette.async.open"
                state.overlayPorts.advanced.didRestoreFocus(token: token, at: now)
            default: break
            }
        }
        for effect in state.overlayPorts.alert.takeEffects() {
            switch effect {
            case .focus(let focus):
                switch focus {
                case .cancel: state.focusedValue = "overlays.alert.async.cancel"
                case .confirm: state.focusedValue = "overlays.alert.async.confirm"
                case .panel: state.focusedValue = "overlays.alert.async.panel"
                }
            case .restoreFocus:
                modeledRestores += 1
                state.focusedValue = "overlays.alert.async.trigger"
            default: break
            }
        }
    }

    private static func assertOverlayPose(
        _ pose: OverlayPose, state: UILibraryState, body: Rect, viewport: Rect
    ) throws {
        let ports = state.overlayPorts, basic = ports.basic.model, advanced = ports.advanced.model,
            alert = ports.alert
        guard ports.basic.model.commands.contains(where: { $0.id == "component.131" }),
            ports.basic.model.commands.contains(where: { $0.id == "component.134" }),
            ports.advanced.model.commands.map(\.id) == [
                "new-issue", "assign", "status", "labels", "inbox", "settings", "theme",
            ]
        else {
            throw OverlayRenderError.invalid(
                "Native global commands or pinned async root commands changed")
        }
        for panel in ports.overlayPanels {
            guard viewport.contains(panel), panel.width > 0, panel.height > 0 else {
                throw OverlayRenderError.invalid("Global popup escaped viewport")
            }
        }
        switch pose {
        case .tourSource:
            guard ports.tour.model.step == -1, !ports.tour.model.open, !ports.isModal else {
                throw OverlayRenderError.invalid("Source tour must start closed and nonmodal")
            }
        case .tourFirst:
            guard ports.tour.model.step == 0, ports.tour.model.ready, !ports.isModal,
                let g = ports.tour.model.layout(in: ports.tour.contentBounds(in: body)),
                g.index == 0, g.titleLines.joined() == "Your projects", g.tooltipOpacity > 0.99
            else {
                throw OverlayRenderError.invalid("Tour first target/tooltip missing")
            }
        case .tourThirdMoving:
            let fixture = ports.tour.fixture(in: body)
            guard ports.tour.model.step == 2, ports.tour.model.ready, ports.tour.model.isAnimating,
                !ports.isModal,
                let g = ports.tour.model.layout(in: fixture.region), g.index == 2,
                g.titleLines.joined() == "Find anything"
            else {
                throw OverlayRenderError.invalid("Tour third moving pose missing")
            }
            let target = fixture.search.inset(-4)
            guard
                abs(g.spotlight.x - target.x) + abs(g.spotlight.y - target.y)
                    + abs(g.spotlight.width - target.width)
                    + abs(g.spotlight.height - target.height) > 0.01
            else {
                throw OverlayRenderError.invalid("Tour spotlight already settled instead of moving")
            }
        case .basicOpen:
            guard basic.open, basic.query.isEmpty, basic.pages.isEmpty, basic.commands.count > 135,
                basic.list.count > 60
            else { throw OverlayRenderError.invalid("Real native global palette not open") }
        case .basicQuery:
            guard basic.open, basic.query == "chart", basic.pages.isEmpty, !basic.list.isEmpty,
                basic.list.contains(where: {
                    $0.command.label.lowercased().contains("chart")
                        || $0.command.keywords.contains(where: { $0.lowercased().contains("chart") }
                        )
                })
            else {
                throw OverlayRenderError.invalid(
                    "Native chart query did not filter real catalog commands")
            }
        case .asyncLoading:
            guard advanced.open, advanced.query == "fix", advanced.loading,
                advanced.issuedRequest?.loader == "issues",
                advanced.issuedRequest?.query == "fix",
                ports.advanced.nextOwnerDeadline.map({ $0 > pose.time }) == true
            else {
                throw OverlayRenderError.invalid(
                    "Debounced .15 + provider .33 pending issue request missing")
            }
        case .asyncResults:
            guard advanced.open, advanced.query == "fix", !advanced.loading,
                advanced.list.count == 240, advanced.virtualized,
                let g = advanced.layout, !g.renderedRows.isEmpty, g.renderedRows.count < 60,
                g.renderedRows.count < g.rows.count,
                advanced.list.allSatisfy({ $0.command.id.hasPrefix("i:") })
            else {
                throw OverlayRenderError.invalid(
                    "Expected 240 issue hits and bounded mounted virtual rows")
            }
        case .asyncPeople:
            guard advanced.open, advanced.pageIDs == ["assign"], advanced.query == "Bea",
                !advanced.loading,
                advanced.list.map({ $0.command.label }) == ["Bea Kim"], advanced.loader == "people",
                ports.advanced.nextOwnerDeadline == nil
            else {
                throw OverlayRenderError.invalid(
                    "Assign page exact 250ms Bea query completion missing")
            }
        case .asyncDeep:
            guard advanced.open, advanced.pageIDs == ["labels", "l-type"], advanced.query.isEmpty,
                advanced.list.map({ $0.command.label }) == ["Bug", "Feature", "Chore"],
                !advanced.loading
            else {
                throw OverlayRenderError.invalid("Add label → Type two-level page missing")
            }
        case .alertPending:
            guard alert.open, alert.pending, alert.dialog.busy, alert.dialog.error == nil,
                alert.providerDeadline.map({ $0 > pose.time }) == true,
                alert.dialog.focusCandidates == [.panel]
            else {
                throw OverlayRenderError.invalid("1100ms first confirmation pending state missing")
            }
        case .alertError:
            guard alert.open, !alert.pending,
                alert.dialog.error == UILibraryAsyncAlertDialogState.failure,
                !alert.fail, !alert.revoked, alert.providerDeadline == nil
            else {
                throw OverlayRenderError.invalid(
                    "First failure must leave an announced retryable error")
            }
        case .alertSuccess:
            guard !alert.open, !alert.mounted, !alert.pending, alert.revoked,
                alert.providerDeadline == nil,
                alert.toasts.count == 1, alert.toasts.first?.title == "API key revoked",
                alert.toasts.first?.description == "sk_live_…4f2a",
                alert.toasts.first?.tone == "bad", alert.toasts.first?.exitAt == nil,
                !alert.toastBounds.isEmpty
            else {
                throw OverlayRenderError.invalid(
                    "Second confirmation did not close and expose the source success toast")
            }
        }
    }
    private static func assertOverlayDisplay(
        _ pose: OverlayPose, state: UILibraryState, list: DisplayList, overlays: DisplayList,
        backdrops: [Rect], viewport: Rect
    ) throws {
        try validateFiniteDrawing(list)
        try validateFiniteDrawing(overlays)
        let text = list.commands.flatMap { command -> [String] in
            switch command {
            case .text(_, let text, _, _, _), .centerText(_, let text, _, _, _),
                .rightText(_, let text, _, _, _):
                return [text]
            case .styledText(_, let runs, _, _): return [runs.map(\.text).joined()]
            default: return []
            }
        }
        guard text.contains("UI library") else {
            throw OverlayRenderError.invalid("Root catalog header omitted")
        }
        if viewport.width == 1280 {
            guard text.contains("SECTIONS") else {
                throw OverlayRenderError.invalid("Root sidebar omitted")
            }
        }
        let prefix: String?
        switch state.overlayPorts.activeModal {
        case .basic: prefix = "overlays.palette.basic."
        case .advanced: prefix = "overlays.palette.async."
        case .alert: prefix = "overlays.alert.async."
        case .parts: prefix = "overlays.parts."
        case nil: prefix = nil
        }
        if let prefix {
            guard !list.hits.isEmpty, list.hits.allSatisfy({ $0.value.hasPrefix(prefix) }),
                list.hits.contains(where: { $0.value == prefix + "outside" && $0.rect == viewport }
                ),
                list.hits.contains(where: { $0.accessibilityModal == true })
            else {
                throw OverlayRenderError.invalid(
                    "Root modal did not mask background input across the whole viewport")
            }
        }
        if pose == .alertPending {
            let buttons = list.hits.filter {
                $0.value == "overlays.alert.async.cancel"
                    || $0.value == "overlays.alert.async.confirm"
            }
            guard buttons.count == 2,
                buttons.allSatisfy({ $0.accessibilityEnabled == false && !$0.acceptsInput }),
                list.hits.contains(where: {
                    $0.value == "overlays.alert.async.dialog" && $0.accessibilityBusy == true
                })
            else {
                throw OverlayRenderError.invalid(
                    "Pending alert buttons or busy metadata not retained disabled")
            }
        }
        if pose == .alertError {
            guard
                list.hits.contains(where: {
                    $0.value == "overlays.alert.async.error"
                        && $0.accessibilityLabel == UILibraryAsyncAlertDialogState.failure
                })
            else { throw OverlayRenderError.invalid("Error announcement metadata missing") }
        }
        if pose == .alertSuccess {
            guard
                list.hits.contains(where: {
                    $0.value == "overlays.alert.async.toast.close.1" && $0.acceptsInput
                })
            else {
                throw OverlayRenderError.invalid("Closed-modal success toast close control missing")
            }
        }
        if pose.card == 132 || pose.card == 133 {
            let owner = pose.card == 132 ? state.overlayPorts.basic : state.overlayPorts.advanced
            guard
                list.hits.contains(where: {
                    $0.value == owner.editorID && $0.accessibilityHidden != true
                }),
                text.contains(
                    owner.model.query.isEmpty ? owner.model.searchPlaceholder : owner.model.query)
            else {
                throw OverlayRenderError.invalid(
                    "Actual GPU fallback search text or editor metadata missing")
            }
        }
        var clips = DisplayClipStack(viewport: viewport), found = 0
        for command in list.commands {
            if case .backdrop(let rect, _, _) = command, backdrops.contains(rect) {
                guard clips.current == viewport else {
                    throw OverlayRenderError.invalid(
                        "Global popup inherited a card/readable-area clip")
                }
                found += 1
            }
            clips.consume(command)
        }
        guard found >= backdrops.count else {
            throw OverlayRenderError.invalid("Full root catalog omitted global overlay backdrops")
        }
        for hit in overlays.hits where hit.acceptsInput {
            guard viewport.contains(hit.rect) else {
                throw OverlayRenderError.invalid("Overlay input escaped viewport")
            }
        }
    }
    private static func overlayEvidence(
        state: UILibraryState, pose: OverlayPose, file: String, theme: String, width: Double,
        height: Double, scroll: Double, bodies: [Int: Rect], list: DisplayList, backdrops: [Rect],
        modeledRestores: Int
    ) -> OverlayEvidence {
        let ports = state.overlayPorts, tour = ports.tour.model, alert = ports.alert
        var cards: [String: Rect] = [:], bodyEvidence: [String: Rect] = [:],
            panels: [String: Rect] = [:], deadlines: [String: Double] = [:]
        for index in 131...134 {
            cards[String(index)] = UILibrary.card(index, width: width, scroll: scroll)
            bodyEvidence[String(index)] = bodies[index]
        }
        if let body = bodies[131], let layout = tour.layout(in: ports.tour.contentBounds(in: body))
        {
            panels["tour.region"] = layout.bounds
            panels["tour.spotlight"] = layout.spotlight
            panels["tour.tooltip"] = layout.tooltip
        }
        for (owner, model) in [("basic", ports.basic.model), ("async", ports.advanced.model)] {
            if let g = model.layout {
                panels[owner + ".panel"] = g.panel
                panels[owner + ".input"] = g.input
                panels[owner + ".list"] = g.list
            }
        }
        if alert.mounted { panels["alert.panel"] = alert.modalBounds }
        for (index, rect) in alert.toastBounds.enumerated() {
            panels["alert.toast.\(index)"] = rect
        }
        for (name, value) in [
            ("tour", ports.tour.nextDeadline), ("basic", ports.basic.nextDeadline),
            ("basic.owner", ports.basic.nextOwnerDeadline),
            ("async", ports.advanced.nextDeadline),
            ("async.owner", ports.advanced.nextOwnerDeadline),
            ("alert", alert.nextDeadline), ("alert.provider", alert.providerDeadline),
        ] { if let value { deadlines[name] = value } }
        let modal: String
        switch ports.activeModal {
        case .basic: modal = "basic"
        case .advanced: modal = "async"
        case .alert: modal = "alert"
        case .parts: modal = "parts"
        case nil: modal = "none"
        }
        var rows: [OverlayRowEvidence] = []
        for (owner, model) in [("basic", ports.basic.model), ("async", ports.advanced.model)] {
            if let g = model.layout {
                for rowIndex in g.renderedRows {
                    guard g.rows.indices.contains(rowIndex),
                        case .option(let index) = g.rows[rowIndex].kind,
                        model.list.indices.contains(index), let rect = g.rowRect(rowIndex)
                    else { continue }
                    let visible = rect.clipped(to: g.list), hit = model.list[index]
                    rows.append(
                        .init(
                            owner: owner, id: hit.command.id, label: hit.command.label,
                            hitIndex: index, rowIndex: rowIndex, active: index == model.active,
                            onScreen: visible.width > 0 && visible.height > 0, bounds: rect,
                            visibleBounds: visible))
                }
            }
        }
        let states: [String: String] = [
            "modal.owner": modal, "focus.modeledValue": state.focusedValue ?? "",
            "tour.sourceOpen": tour.open ? "true" : "false",
            "tour.currentTarget": tour.steps.indices.contains(tour.step)
                ? tour.steps[tour.step].target : "",
            "tour.ready": tour.ready ? "true" : "false",
            "tour.animating": tour.isAnimating ? "true" : "false",
            "basic.sourceOpen": ports.basic.isOpen ? "true" : "false",
            "basic.query": ports.basic.model.query,
            "async.sourceOpen": ports.advanced.isOpen ? "true" : "false",
            "async.query": ports.advanced.model.query,
            "async.pages": ports.advanced.model.pageIDs.joined(separator: "/"),
            "alert.sourceOpen": alert.open ? "true" : "false",
            "alert.pending": alert.pending ? "true" : "false",
            "alert.error": alert.dialog.error ?? "",
            "alert.revoked": alert.revoked ? "true" : "false",
            "alert.firstFailureArmed": alert.fail ? "true" : "false",
            "alert.toastTitle": alert.toasts.last?.title ?? "",
            "alert.toastDescription": alert.toasts.last?.description ?? "",
            "alert.toastTone": alert.toasts.last?.tone ?? "",
        ]
        let counts: [String: Int] = [
            "tour.step": tour.step, "tour.steps": tour.steps.count,
            "tour.metricRevision": tour.metricRevision, "tour.layoutRevision": tour.layoutRevision,
            "basic.commands": ports.basic.model.commands.count,
            "basic.results": ports.basic.model.list.count,
            "async.fixtureIssues": UILibraryCommandPalettesState.issues.count,
            "async.results": ports.advanced.model.list.count,
            "async.pages": ports.advanced.model.pages.count,
            "async.renderedRows": ports.advanced.model.layout?.renderedRows.count ?? 0,
            "async.logicalRows": ports.advanced.model.layout?.rows.count ?? 0,
            "alert.toasts": alert.toasts.count,
            "modeledFocusRestoreAcknowledgments": modeledRestores,
            "sidebar.visible": width >= 1120 ? 1 : 0,
        ]
        let clocks: [String: Double] = [
            "injectedFrame": Double(pose.frames), "injectedHz": 60, "tour": tour.lastTime,
            "basic": ports.basic.model.lastTime, "async": ports.advanced.model.lastTime,
            "alert": alert.dialog.lastTime, "alert.errorProgress": alert.dialog.errorProgress,
            "alert.panelOpacity": alert.dialog.opacity,
            "alert.spinnerRotation": alert.dialog.spinnerRotation,
            "alert.toastRemaining": alert.toasts.last?.remaining ?? 0,
        ]
        return .init(
            file: file, pose: pose.rawValue, theme: theme,
            sourceCommit: "83a885a0c3893547752ca8f33aea8c3add2ede92", targetCard: pose.card,
            frame: pose.frames, catalogComponentCount: UILibrary.componentCount,
            coverageCards: [131, 132, 133, 134], width: width, height: height, time: pose.time,
            scroll: scroll, commands: list.commands.count, hits: list.hits.count, cards: cards,
            bodies: bodyEvidence, panels: panels, states: states, counts: counts, clocks: clocks,
            deadlines: deadlines,
            palettes: [
                overlayPaletteEvidence(ports.basic), overlayPaletteEvidence(ports.advanced),
            ], virtualRows: rows, floatingBackdrops: backdrops, hitValues: list.hits.map(\.value),
            finiteCommands: true, balancedClips: true, actualCardVisible: true,
            globalModalViewport: true, modalInputMaskVerified: true,
            focusVerification:
                "Model-only focus effects/restore acknowledgment; no native responder, OS focus, IME, or VoiceOver execution"
        )
    }
    private static func overlayPaletteEvidence(_ owner: UILibraryCommandPalettesState)
        -> OverlayPaletteEvidence
    {
        let model = owner.model, g = model.layout
        let request = model.issuedRequest.map {
            OverlayRequestEvidence(
                generation: $0.generation, loader: $0.loader, page: $0.page, query: $0.query)
        }
        let optionCount =
            g.map { layout in
                layout.renderedRows.reduce(0) { sum, index in
                    guard layout.rows.indices.contains(index) else { return sum }
                    if case .option = layout.rows[index].kind { return sum + 1 }
                    return sum
                }
            } ?? 0
        return .init(
            owner: owner.id, open: model.open, mounted: model.mounted, loading: model.loading,
            virtualized: model.virtualized, query: model.query, pages: model.pageIDs,
            active: model.active, listCount: model.list.count,
            sourceCommandCount: model.commands.count,
            labels: model.list.prefix(12).map { $0.command.label },
            renderedRows: g?.renderedRows ?? [], renderedOptionCount: optionCount, panel: g?.panel,
            header: g?.header, input: g?.input, list: g?.list, footer: g?.footer,
            scrollOffset: g?.scrollOffset ?? 0, maximumScroll: g?.maximumScroll ?? 0,
            error: model.currentError, request: request, debounceDeadline: model.nextLoadDeadline,
            ownerDeadline: owner.nextOwnerDeadline)
    }
    private static func withOverlayHeights<T>(
        state: UILibraryState, at now: Double, perform: () throws -> T
    ) rethrows -> T {
        try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: now)) {
            try UILibrary.withUpgradeHeight(UILibrary.upgradePromptCardHeight(state: state)) {
                try UILibrary.withNavigationHeights(state: state) {
                    try UILibrary.withComponentHeights(state: state, perform: perform)
                }
            }
        }
    }
}
