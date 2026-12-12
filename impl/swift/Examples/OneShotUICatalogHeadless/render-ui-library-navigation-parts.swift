import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Metal
@testable import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum NavigationPartsPose: String, CaseIterable {
        case sidebarExpanded = "sidebar-expanded"
        case sidebarFolded = "sidebar-folded"
        case sidebarSelected = "sidebar-selected"
        case sidebarMidWidth = "sidebar-mid-width"
        case sidebarTooltip = "sidebar-tooltip"
        case sidebarNarrowOverlay = "sidebar-narrow-overlay"
        case phoneHome = "phone-home"
        case phoneInbox = "phone-inbox"
        case phoneBadgeExit = "phone-badge-exit"
        case phoneAction = "phone-action"
        case phonePane = "phone-pane-transition"
        case partsRename = "parts-rename"
        case partsDetails = "parts-details"
        case partsArchive = "parts-archive"
        case partsArchivePending = "parts-archive-pending"
        case partsPopover = "parts-popover"
        case partsNestedHover = "parts-nested-hover"
        case partsTooltip = "parts-tooltip"
        var index: Int {
            rawValue.hasPrefix("sidebar-") ? 165 : (rawValue.hasPrefix("phone-") ? 166 : 167)
        }
        var glass: Bool {
            self == .sidebarMidWidth || self == .phoneAction || self == .partsRename
                || self == .partsPopover
        }
        func supports(width: Double) -> Bool { self != .sidebarNarrowOverlay || width == 390 }
    }
    private struct NavigationPartsFailure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
    private static func navigationPartsCheck(_ condition: Bool, _ message: String) throws {
        guard condition else { throw NavigationPartsFailure(message) }
    }

    /// --navigation-parts defaults to dist/component-batch-24/visuals in the CLI.
    /// All poses use actual UILibrary.draw output, private Metal textures and
    /// model-only inputs. No window, native focus acknowledgment or OS event.
    @MainActor static func renderNavigationParts(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var evidence: [[String: Any]] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for pose in NavigationPartsPose.allCases
                where pose.supports(width: width) && (theme != .glass || pose.glass) {
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    state.navigationSelected = "c\(pose.index)"
                    var time = 0.0, height = 1100.0, scroll = 0.0
                    let columns = UILibrary.columns(width: width),
                        full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
                    let column = max(
                        0,
                        (UILibrary.contentWidth(width) - UILibrary.inset * 2 - Double(columns - 1)
                            * UILibrary.cardGap) / Double(columns) - 40)
                    func prepare() {
                        let initial = Rect(
                            0, UILibrary.contentTop - 8, width,
                            max(0, height - UILibrary.contentTop + 8))
                        state.containerPorts.measure(
                            .init(
                                fullWidth: full,
                                columnWidth: column,
                                viewport: initial,
                                at: time))
                        state.overlayPorts.measure(
                            .init(
                                fullWidth: column,
                                viewport: initial))
                        let targetHeight =
                            pose.index == 167
                            ? state.overlayPorts.parts.height
                            : (state.containerPorts.heights[pose.index] ?? 500)
                        height = max(1100, ceil(targetHeight + UILibrary.contentTop + 64))
                        scroll = UILibrary.withComponentHeights(state: state) {
                            UILibrary.navigationScrollTarget(
                                pose.index, width: width, height: height)
                        }
                        let viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                        let containers = UILibrary.withComponentHeights(state: state) {
                            UILibrary.containerPortBodies(width: width, scroll: scroll)
                        }
                        let overlays = UILibrary.withComponentHeights(state: state) {
                            UILibrary.overlayPortBodies(width: width, scroll: scroll)
                        }
                        // Prepare only the target owner; unrelated offscreen
                        // fixtures cannot acquire delayed hover or modal state.
                        if pose.index == 167 {
                            state.overlayPorts.prepare(
                                .init(
                                    bodies: [167: overlays[167]!],
                                    viewport: Rect(0, 0, width, height),
                                    at: time))
                        } else {
                            state.containerPorts.prepare(
                                .init(
                                    bodies: [pose.index: containers[pose.index]!],
                                    viewport: viewport,
                                    at: time))
                        }
                    }
                    prepare()
                    time = try applyNavigationPartsPose(pose, to: &state)
                    prepare()
                    prepare()
                    try verifyNavigationPartsPose(pose, state: state, width: width)
                    let sidebarEffects = state.containerPorts.sidebar.takeEffects()
                    let mobileEffects = state.containerPorts.mobile.takeEffects()
                    let overlayEffects = state.overlayPorts.parts.takeEffects()
                    let focusIntents =
                        sidebarEffects.compactMap { effect -> String? in
                            if case .focus(let id) = effect { return id }
                            return nil
                        }
                        + overlayEffects.compactMap { effect -> String? in
                            switch effect {
                            case .focus(let id): return id
                            case .restoreFocus(let id): return id
                            default: return nil
                            }
                        }
                    let toasts = mobileEffects.compactMap { effect -> [String: String]? in
                        if case .toast(let title, let description) = effect {
                            return ["title": title, "description": description]
                        }
                        return nil
                    }
                    if pose == .phoneAction {
                        try navigationPartsCheck(
                            toasts == [
                                ["title": "New post", "description": "Composer would open here"]
                            ], "Source action toast differs")
                    } else {
                        try navigationPartsCheck(toasts.isEmpty, "Unexpected phone action effect")
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    try UILibrary.withComponentHeights(state: state) {
                        let viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                        let card = UILibrary.card(pose.index, width: width, scroll: scroll)
                        try navigationPartsCheck(
                            viewport.contains(card, tolerance: 0.01),
                            pose.rawValue + ": card clipped")
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            presentation: presentation)
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.sortedKeys]
                        _ = try encoder.encode(list.commands)
                        try navigationPartsCheck(
                            UIDrawingLayer.inspect(list.commands) != nil,
                            pose.rawValue + ": invalid/nonfinite commands")
                        let prefix =
                            pose.index == 165
                            ? "nav.sidebar."
                            : (pose.index == 166 ? "navigation.mobile." : "overlays.parts.")
                        try navigationPartsCheck(
                            list.hits.contains { $0.value.hasPrefix(prefix) },
                            pose.rawValue + ": no actual catalog controls")
                        var panels = state.overlayPorts.parts.overlayPanels
                        if let tooltip = state.containerPorts.sidebar.model.tooltip {
                            panels.append(tooltip.bounds)
                        }
                        for panel in panels {
                            try navigationPartsCheck(
                                (pose.index == 167 ? Rect(0, 0, width, height) : viewport).contains(
                                    panel, tolerance: 0.01),
                                pose.rawValue + ": overlay panel clipped")
                        }
                        try navigationPartsCheck(
                            state.containerPorts.sidebar.model.focusedID == nil
                                && state.containerPorts.mobile.model.focusedTarget == nil,
                            "Model input invented native navigation focus")
                        let parts = state.overlayPorts.parts
                        try navigationPartsCheck(
                            parts.rename.actualFocus == nil && parts.details.actualFocus == nil
                                && parts.archive.actualFocus == nil
                                && parts.info.actualFocus == nil,
                            "Focus intent was incorrectly acknowledged")
                        let file = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        try writeNavigationPartsPNG(
                            image, to: output.appendingPathComponent(file), width: Int(width),
                            height: Int(height))
                        let sidebar = state.containerPorts.sidebar.model,
                            phone = state.containerPorts.mobile
                        let item: [String: Any] = [
                            "file": file, "pose": pose.rawValue, "theme": theme.rawValue,
                            "cardIndex": pose.index,
                            "width": width, "height": height, "time": time, "scroll": scroll,
                            "card": navigationPartsRect(card),
                            "fullyVisible": true, "finiteCommands": true,
                            "commandCount": list.commands.count, "hitCount": list.hits.count,
                            "overlayBounds": panels.map(navigationPartsRect),
                            "focusIntents": focusIntents, "nativeFocusAcknowledged": false,
                            "pendingOverlayFocusIntent": parts.nativeFocus?.id ?? "",
                            "nativeInputExecution": false, "reducedMotion": false,
                            "sidebarSelected": sidebar.value ?? "",
                            "sidebarCollapsed": sidebar.collapsed,
                            "sidebarWidth": sidebar.layout?.sidebar.width ?? 0,
                            "sidebarOverlay": sidebar.layout?.overlay ?? false,
                            "sidebarTooltip": sidebar.tooltip?.text ?? "",
                            "sidebarPanelPhase": sidebar.panelPhase.rawValue,
                            "phoneSelected": phone.selected, "phoneInboxCount": phone.inbox,
                            "phonePaneOffset": phone.paneOffset,
                            "phonePaneOpacity": phone.paneOpacity,
                            "phoneBadgeScale": phone.model.badge(for: "inbox")?.scale ?? 0,
                            "phoneActionRotation": phone.model.actionRotation,
                            "phoneActionScale": phone.model.actionScale,
                            "phoneToastEffects": toasts,
                            "overlayModal": parts.activeModal ?? "", "overlayName": parts.name,
                            "overlayDraft": parts.draft,
                            "archiveBusy": parts.archive.busy, "archived": parts.archived,
                            "infoOpen": parts.info.open,
                            "personOpen": parts.person.open, "tooltipOpen": parts.tooltip.open,
                        ]
                        evidence.append(item)
                    }
                }
            }
        }
        let expected = 78
        try navigationPartsCheck(evidence.count == expected, "Expected 78 navigation/parts PNGs")
        let files = try FileManager.default.contentsOfDirectory(
            at: output, includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "png" }
        try navigationPartsCheck(
            Set(files.map(\.lastPathComponent))
                == Set(evidence.compactMap { $0["file"] as? String }), "Unexpected PNG output set")
        let proof: [String: Any] = [
            "status": "passed", "count": expected,
            "sourceCommit": "83a885a0c3893547752ca8f33aea8c3add2ede92",
            "desktopExecution": false, "nativeFocusAcknowledged": false, "hardwareFPSClaim": false,
            "scope":
                "Actual UILibrary.draw, private Metal textures, caller-owned finite clocks and model-only input. Typed toast/focus intents verified independently from pixels. No windows, app activation, OS events or cursor APIs.",
            "outputs": evidence,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Exported \(expected) navigation/parts PNGs from actual catalog drawing; no desktop APIs used."
        )
    }

    private static func applyNavigationPartsPose(
        _ pose: NavigationPartsPose, to state: inout UILibraryState
    ) throws -> Double {
        if pose.index == 165 {
            switch pose {
            case .sidebarExpanded:
                if state.containerPorts.sidebar.model.collapsed {
                    try navigationPartsCheck(
                        state.containerPorts.sidebar.activate("nav.sidebar.toggle", at: 1),
                        "Sidebar expansion rejected")
                }
                return 2
            case .sidebarFolded:
                if !state.containerPorts.sidebar.model.collapsed {
                    try navigationPartsCheck(
                        state.containerPorts.sidebar.activate("nav.sidebar.toggle", at: 1),
                        "Sidebar folding rejected")
                }
                return 2
            case .sidebarSelected:
                try navigationPartsCheck(
                    state.containerPorts.sidebar.activate("nav.sidebar.item.inbox", at: 1),
                    "Sidebar source Inbox selection rejected")
                return 2
            case .sidebarMidWidth:
                try navigationPartsCheck(
                    state.containerPorts.sidebar.activate("nav.sidebar.toggle", at: 1),
                    "Sidebar source fold toggle rejected")
                return 1.12
            case .sidebarTooltip:
                if !state.containerPorts.sidebar.model.collapsed {
                    try navigationPartsCheck(
                        state.containerPorts.sidebar.activate("nav.sidebar.toggle", at: 1),
                        "Tooltip sidebar folding rejected")
                }
                state.containerPorts.sidebar.hover("nav.sidebar.item.inbox", at: 1)
                return 2
            case .sidebarNarrowOverlay:
                try navigationPartsCheck(
                    state.containerPorts.sidebar.activate("nav.sidebar.toggle", at: 1),
                    "Narrow source overlay expansion rejected")
                return 2
            default: break
            }
        }
        if pose.index == 166 {
            let id = UILibraryMobileTabBarState.id
            switch pose {
            case .phoneHome: return 1
            case .phoneInbox, .phoneBadgeExit:
                let target = state.containerPorts.mobile.model.tabID("inbox", id: id)
                try navigationPartsCheck(
                    state.containerPorts.mobile.activate(target, at: 1),
                    "Source phone Inbox selection rejected")
                return pose == .phoneBadgeExit ? 1.03 : 2
            case .phoneAction:
                let target = state.containerPorts.mobile.model.actionID(id: id)
                try navigationPartsCheck(
                    state.containerPorts.mobile.activate(target, at: 1),
                    "Source phone action rejected")
                return 1.175
            case .phonePane:
                let target = state.containerPorts.mobile.model.tabID("search", id: id)
                try navigationPartsCheck(
                    state.containerPorts.mobile.activate(target, at: 1),
                    "Source phone Search selection rejected")
                return 1.07
            default: break
            }
        }
        let partsID = UILibraryComposableOverlaysState.id
        switch pose {
        case .partsRename:
            try navigationPartsCheck(
                state.overlayPorts.parts.activate(partsID + ".rename.trigger", at: 1),
                "Rename dialog rejected")
            return 2
        case .partsDetails:
            try navigationPartsCheck(
                state.overlayPorts.parts.activate(partsID + ".details.trigger", at: 1),
                "Details sheet rejected")
            return 2
        case .partsArchive, .partsArchivePending:
            try navigationPartsCheck(
                state.overlayPorts.parts.activate(partsID + ".archive.trigger", at: 1),
                "Archive confirmation rejected")
            if pose == .partsArchivePending {
                try navigationPartsCheck(
                    state.overlayPorts.parts.activate(partsID + ".archive.action", at: 1.1),
                    "Archive action rejected")
                return 1.4
            }
            return 2
        case .partsPopover, .partsNestedHover:
            try navigationPartsCheck(
                state.overlayPorts.parts.activate(partsID + ".info.trigger", at: 1),
                "Info popover rejected")
            if pose == .partsNestedHover {
                let body = state.overlayPorts.parts.body,
                    viewport = state.overlayPorts.parts.viewport
                state.overlayPorts.parts.prepare(
                    in: body, viewport: viewport, at: 1.5, available: true, reducedMotion: false)
                state.overlayPorts.parts.hover(partsID + ".info.owner", inside: true, at: 1.5)
                state.overlayPorts.parts.prepare(
                    in: body, viewport: viewport, at: 1.81, available: true, reducedMotion: false)
                return 2.5
            }
            return 2
        case .partsTooltip:
            state.overlayPorts.parts.hover(partsID + ".info.trigger", inside: true, at: 1)
            let body = state.overlayPorts.parts.body, viewport = state.overlayPorts.parts.viewport
            state.overlayPorts.parts.prepare(
                in: body, viewport: viewport, at: 1.31, available: true, reducedMotion: false)
            return 2
        default: throw NavigationPartsFailure("Unhandled navigation/parts pose")
        }
    }

    private static func verifyNavigationPartsPose(
        _ pose: NavigationPartsPose, state: UILibraryState, width: Double
    ) throws {
        let sidebar = state.containerPorts.sidebar.model, phone = state.containerPorts.mobile,
            parts = state.overlayPorts.parts
        switch pose {
        case .sidebarExpanded:
            try navigationPartsCheck(
                !sidebar.collapsed && abs((sidebar.layout?.sidebar.width ?? 0) - 220) < 0.001,
                "Expanded source sidebar width differs")
        case .sidebarFolded:
            try navigationPartsCheck(
                sidebar.collapsed && abs((sidebar.layout?.sidebar.width ?? 0) - 60) < 0.001,
                "Folded source sidebar width differs")
        case .sidebarSelected:
            try navigationPartsCheck(
                sidebar.value == "inbox" && sidebar.panel?.item?.label == "Inbox"
                    && sidebar.panelPhase == .stable, "Sidebar source selection/pane did not settle"
            )
        case .sidebarMidWidth:
            let measured = sidebar.layout?.sidebar.width ?? 0
            try navigationPartsCheck(
                measured > 60 && measured < 220 && sidebar.isAnimating,
                "Sidebar width motion was not sampled midflight")
        case .sidebarTooltip:
            try navigationPartsCheck(
                sidebar.collapsed && sidebar.tooltip?.text == "Inbox",
                "Folded source Inbox tooltip missing")
        case .sidebarNarrowOverlay:
            try navigationPartsCheck(
                width == 390 && sidebar.layout?.overlay == true && !sidebar.collapsed,
                "Narrow sidebar failed to overlay main content")
        case .phoneHome:
            try navigationPartsCheck(
                phone.selected == "home" && phone.inbox == 3
                    && phone.model.items.map(\.label) == ["Home", "Search", "Inbox", "Profile"],
                "Phone source defaults differ")
        case .phoneInbox:
            try navigationPartsCheck(
                phone.selected == "inbox" && phone.inbox == 0
                    && phone.model.badge(for: "inbox") == nil, "Inbox badge did not exit")
        case .phoneBadgeExit:
            try navigationPartsCheck(
                phone.selected == "inbox" && phone.inbox == 0
                    && phone.model.badge(for: "inbox")?.count == 3
                    && phone.model.badge(for: "inbox")?.exiting == true,
                "Badge exit did not retain source count")
        case .phoneAction:
            try navigationPartsCheck(
                phone.selected == "home" && abs(phone.model.actionRotation - Double.pi / 2) < 0.001
                    && phone.model.actionScale > 0.9 && phone.model.actionScale < 1,
                "Phone center action animation missing")
        case .phonePane:
            try navigationPartsCheck(
                phone.selected == "search" && phone.paneOffset != 0 && phone.paneOpacity > 0
                    && phone.paneOpacity < 1, "Directional phone pane animation missing")
        case .partsRename:
            try navigationPartsCheck(
                parts.rename.open && parts.rename.content.composition.title == "Rename project"
                    && parts.draft == "Website redesign"
                    && parts.nativeFocus?.id == "overlays.parts.rename.name",
                "Source rename dialog/focus intent differs")
        case .partsDetails:
            try navigationPartsCheck(
                parts.details.open && parts.details.content.name == "Website redesign"
                    && parts.details.content.notify && parts.details.content.sidebar,
                "Source details sheet defaults differ")
        case .partsArchive:
            try navigationPartsCheck(
                parts.archive.open && !parts.archive.busy
                    && parts.archive.content.composition.title == "Archive “Website redesign”?"
                    && parts.nativeFocus?.id == "overlays.parts.archive.cancel",
                "Source archive alert/focus intent differs")
        case .partsArchivePending:
            try navigationPartsCheck(
                parts.archive.open && parts.archive.busy && !parts.archived
                    && parts.providerDeadline != nil, "Async archive pending pose completed early")
        case .partsPopover:
            try navigationPartsCheck(
                parts.info.open && parts.info.content.composition.title == "Website redesign"
                    && !parts.person.open, "Source project popover differs")
        case .partsNestedHover:
            try navigationPartsCheck(
                parts.info.open && parts.person.open
                    && parts.person.content.composition.title == "Bea Kim",
                "Nested source hover card missing")
        case .partsTooltip:
            try navigationPartsCheck(
                parts.tooltip.open && !parts.info.open
                    && parts.tooltip.content.composition.title == "Project info",
                "Shared source trigger tooltip missing")
        }
    }
    private static func navigationPartsRect(_ rect: Rect) -> [Double] {
        [rect.x, rect.y, rect.width, rect.height]
    }
    private static func writeNavigationPartsPNG(
        _ image: CGImage, to url: URL, width: Int, height: Int
    ) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw NavigationPartsFailure("PNG destination") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination),
            let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let saved = CGImageSourceCreateImageAtIndex(source, 0, nil), saved.width == width,
            saved.height == height
        else { throw NavigationPartsFailure("PNG dimensions") }
    }
}
