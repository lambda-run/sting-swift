import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum FormPose: String, CaseIterable {
        case cityLoading = "city-loading"
        case cityResults = "city-results"
        case cityError = "city-error"
        case cityRetry = "city-retry-loading"
        case cityCreate = "city-create"
        case products = "products-10000-last"
        case reviewers = "reviewers-selected"
        case reviewerExit = "reviewers-chip-exit-mid"
        case emojiPopup = "emoji-popup"
        case emojiSearch = "emoji-search"
        case emojiRecent = "emoji-recent-reactions"
        case emojiMid = "emoji-enter-mid"
        case emojiReduced = "emoji-reduced-enter-mid"
        var index: Int {
            switch self {
            case .reviewers, .reviewerExit: 119
            case .emojiPopup, .emojiSearch, .emojiRecent, .emojiMid, .emojiReduced: 120
            default: 118
            }
        }
        var reduced: Bool { self == .emojiReduced }
        var paletteCheck: Bool {
            switch self {
            case .cityResults, .cityError, .products, .reviewerExit, .emojiSearch, .emojiRecent:
                true
            default: false
            }
        }
    }
    private struct FormEvidence: Codable {
        let file, pose, theme: String
        let width, height, time, scroll: Double
        let card, popup: [Double]?
        let reducedMotion: Bool
        let cityStatus, cityQuery: String
        let sent, aborted, productRows, productActive: Int
        let productScroll: Double
        let reviewers, recent: [String]
        let emojiText: String
        let emojiOpen: Bool
        let popupOpacity, popupScale: Double
    }
    private enum FormFixtureError: Error { case invalidState(String) }

    /// Full gallery frames retain the global overlay pass, including material
    /// behind menus and popup pixels beyond their specimen card. Every clock
    /// and fake-provider deadline is caller owned; no network or desktop APIs.
    @MainActor static func renderForms(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var evidence: [FormEvidence] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for pose in FormPose.allCases
                where theme == .sting || (width == 1280 && pose.paletteCheck) {
                    let height = 1000.0,
                        viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    var state = UILibraryState()
                    state.themeLabel = theme.title
                    prepareFormsBackground(&state, width: width)
                    prepareForms(&state, width: width, viewport: viewport, pose: pose, at: 0)
                    let time = try applyFormPose(pose, to: &state, width: width, viewport: viewport)
                    prepareForms(&state, width: width, viewport: viewport, pose: pose, at: time)
                    var presentation = UILibraryPresentation()
                    presentation.time = time
                    presentation.hintTime = time
                    presentation.reduceMotion = pose.reduced
                    try withFormFixtureHeights(state: state, at: time) {
                        var scroll = UILibrary.navigationScrollTarget(
                            pose.index, width: width, height: height)
                        // Source popups remain below their field. Reveal through
                        // outer page scrolling rather than moving/expanding cards.
                        let combo = UILibrary.asyncComboBody(width: width, scroll: scroll)
                        let multiple = UILibrary.asyncMultipleBody(width: width, scroll: scroll)
                        if pose.index != 120,
                            let popup = state.asyncOptions.popupGeometry(
                                combo: combo, multiple: multiple, viewport: viewport)
                        {
                            scroll = min(
                                max(0, UILibrary.contentHeight(width: width) - height),
                                scroll + popup.requiredPageReveal)
                        }
                        var emojiBody = UILibrary.emojiPickerBody(width: width, scroll: scroll)
                        var emojiPopup = UILibrary.prepareEmojiPicker(
                            &state.emojiPicker, in: emojiBody, viewport: viewport, at: time,
                            visible: pose.index == 120, reducedMotion: pose.reduced)
                        if pose.index == 120, let popup = emojiPopup, popup.needsPageReveal {
                            let reveal = max(
                                0,
                                popup.bounds.y + popup.bounds.height
                                    - (viewport.y + viewport.height - 8))
                            scroll = min(
                                max(0, UILibrary.contentHeight(width: width) - height),
                                scroll + reveal)
                            state.emojiPicker.acknowledgePageReveal()
                            emojiBody = UILibrary.emojiPickerBody(width: width, scroll: scroll)
                            emojiPopup = UILibrary.prepareEmojiPicker(
                                &state.emojiPicker, in: emojiBody, viewport: viewport, at: time,
                                visible: true, reducedMotion: pose.reduced)
                        }
                        let card = UILibrary.card(pose.index, width: width, scroll: scroll)
                        let asyncPopup = state.asyncOptions.popupGeometry(
                            combo: UILibrary.asyncComboBody(width: width, scroll: scroll),
                            multiple: UILibrary.asyncMultipleBody(width: width, scroll: scroll),
                            viewport: viewport)
                        let popup = pose.index == 120 ? emojiPopup?.bounds : asyncPopup?.panel
                        guard let popup, popup.width > 0, popup.height > 0,
                            popup.y >= viewport.y - 0.5,
                            popup.y + popup.height <= viewport.y + viewport.height + 0.5
                        else {
                            throw FormFixtureError.invalidState(
                                "\(pose.rawValue): popup outside readable viewport")
                        }
                        let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            nativeField: false, presentation: presentation)
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        try writeFormsPNG(image, to: output.appendingPathComponent(name))
                        evidence.append(
                            FormEvidence(
                                file: name, pose: pose.rawValue, theme: theme.rawValue,
                                width: width, height: height, time: time, scroll: scroll,
                                card: formRect(card), popup: formRect(popup),
                                reducedMotion: pose.reduced,
                                cityStatus: String(describing: state.asyncOptions.city.status),
                                cityQuery: state.asyncOptions.city.query,
                                sent: state.asyncOptions.sent, aborted: state.asyncOptions.aborted,
                                productRows: state.asyncOptions.product.list.count,
                                productActive: state.asyncOptions.product.active,
                                productScroll: state.asyncOptions.product.scrollOffset,
                                reviewers: state.asyncOptions.reviewers.selection,
                                recent: state.emojiPicker.recent, emojiText: state.emojiPicker.text,
                                emojiOpen: state.emojiPicker.isOpen,
                                popupOpacity: pose.index == 120
                                    ? state.emojiPicker.popupOpacity
                                    : state.asyncOptions.model(
                                        state.asyncOptions.popupOwner ?? .city
                                    ).panelOpacity,
                                popupScale: pose.index == 120
                                    ? state.emojiPicker.popupScale
                                    : state.asyncOptions.model(
                                        state.asyncOptions.popupOwner ?? .city
                                    ).panelScale))
                    }
                }
            }
        }
        guard evidence.count == 38 else {
            throw FormFixtureError.invalidState("Expected 38 frames, got \(evidence.count)")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(evidence).write(
            to: output.appendingPathComponent("forms-fixtures.json"), options: .atomic)
        print(
            "Exported \(evidence.count) offscreen forms PNGs and deterministic state manifest; no desktop APIs used."
        )
    }

    private static func prepareFormsBackground(_ state: inout UILibraryState, width: Double) {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40)
        state.tagsOverTime.prepare(width: full, at: 0, visible: false, reducedMotion: true)
        state.upgradePrompt.prepare(width: max(0, UILibrary.card(112, width: width).width - 40))
        state.upgradePrompt.advance(at: 0, visible: false, reducedMotion: true)
        state.advancedTabs.prepare(
            width: max(0, UILibrary.card(115, width: width).width - 40), viewportWidth: width,
            at: 0, visible: false, reducedMotion: true)
        state.toolbar.prepare(width: max(0, UILibrary.card(116, width: width).width - 40))
        state.toolbar.advance(at: 0, visible: false, reducedMotion: true)
        state.linksAsButtons.prepare(width: max(0, UILibrary.card(117, width: width).width - 40))
        state.linksAsButtons.advance(at: 0, visible: false, reducedMotion: true)
    }
    private static func prepareForms(
        _ state: inout UILibraryState, width: Double, viewport: Rect, pose: FormPose,
        at time: Double
    ) {
        state.asyncOptions.prepare(
            width: max(0, UILibrary.card(118, width: width).width - 40), viewportWidth: width,
            viewportHeight: viewport.height, at: time, comboVisible: pose.index == 118,
            multipleVisible: pose.index == 119, reducedMotion: pose.reduced)
        state.emojiPicker.advance(at: time, visible: pose.index == 120, reducedMotion: pose.reduced)
        state.emojiPicker.prepare(
            width: max(0, UILibrary.card(120, width: width).width - 40),
            viewportHeight: viewport.height)
    }
    private static func finishFormProvider(_ state: inout UILibraryState, pose: FormPose) -> Double
    {
        // Two events normally suffice: debounce then seeded fake API response.
        // Bounded iteration turns an accidental lifecycle loop into a failure.
        for _ in 0..<4 {
            guard let deadline = state.asyncOptions.nextDeadline else { break }
            state.asyncOptions.advance(
                at: deadline, comboVisible: pose.index == 118, multipleVisible: pose.index == 119,
                reducedMotion: pose.reduced)
        }
        return state.asyncOptions.lastTime + 0.4
    }
    private static func applyFormPose(
        _ pose: FormPose, to state: inout UILibraryState, width: Double, viewport: Rect
    ) throws -> Double {
        switch pose {
        case .cityLoading, .cityResults, .cityError, .cityRetry, .cityCreate:
            if pose == .cityError || pose == .cityRetry {
                state.asyncOptions.toggleFail(.city, at: 0)
            }
            state.asyncOptions.input(pose == .cityCreate ? "Moonbase" : "Lo", owner: .city, at: 0)
            state.focusedValue = "forms.async.city.input"
            if pose == .cityLoading {
                state.asyncOptions.advance(
                    at: 0.2, comboVisible: true, multipleVisible: false, reducedMotion: false)
                guard state.asyncOptions.city.status == .loading, state.asyncOptions.sent == 1
                else { throw FormFixtureError.invalidState("City loading") }
                return 0.4
            }
            let settled = finishFormProvider(&state, pose: pose)
            prepareForms(&state, width: width, viewport: viewport, pose: pose, at: settled)
            if pose == .cityRetry {
                guard state.asyncOptions.city.status == .error else {
                    throw FormFixtureError.invalidState("City retry requires error")
                }
                state.asyncOptions.toggleFail(.city, at: settled)
                state.asyncOptions.retry(.city, at: settled)
                guard let deadline = state.asyncOptions.nextDeadline else {
                    throw FormFixtureError.invalidState("Retry deadline")
                }
                state.asyncOptions.advance(
                    at: deadline, comboVisible: true, multipleVisible: false, reducedMotion: false)
                guard state.asyncOptions.city.status == .loading, state.asyncOptions.sent == 2
                else { throw FormFixtureError.invalidState("City retry loading") }
                return deadline + 0.1
            }
            if pose == .cityError {
                guard state.asyncOptions.city.status == .error else {
                    throw FormFixtureError.invalidState("City error")
                }
                state.focusedValue = "forms.async.city.retry"
            } else {
                guard state.asyncOptions.city.status == .done else {
                    throw FormFixtureError.invalidState("City results")
                }
                let value = pose == .cityCreate ? UIAsyncOptions.createValue : "london"
                guard
                    let index = state.asyncOptions.city.list.firstIndex(where: { $0.value == value }
                    )
                else { throw FormFixtureError.invalidState("Missing City result/create row") }
                state.asyncOptions.hover(index, owner: .city)
            }
            return settled
        case .products:
            state.asyncOptions.focus(.product, at: 0)
            prepareForms(&state, width: width, viewport: viewport, pose: pose, at: 0.4)
            state.asyncOptions.hover(9999, owner: .product)
            state.asyncOptions.product.reveal(center: false)
            guard state.asyncOptions.product.list.count == 10_000,
                state.asyncOptions.product.active == 9999,
                state.asyncOptions.product.scrollOffset > 0
            else { throw FormFixtureError.invalidState("Virtual products") }
            state.focusedValue = "forms.async.product.input"
            return 0.4
        case .reviewers, .reviewerExit:
            state.asyncOptions.focus(.reviewers, at: 0)
            for value in ["ada-lovelace", "alan-turing", "linus-torvalds", "margaret-hamilton"] {
                guard
                    let index = state.asyncOptions.reviewers.list.firstIndex(where: {
                        $0.value == value
                    }), state.asyncOptions.pick(index, owner: .reviewers, at: 0)
                else { throw FormFixtureError.invalidState("Reviewer pick \(value)") }
            }
            let settled = finishFormProvider(&state, pose: pose)
            prepareForms(&state, width: width, viewport: viewport, pose: pose, at: settled)
            guard state.asyncOptions.reviewers.selection.count == 6 else {
                throw FormFixtureError.invalidState("Six selected reviewers")
            }
            state.focusedValue = "forms.async.reviewers.input"
            if pose == .reviewerExit {
                state.asyncOptions.remove("alan-turing", at: settled)
                return settled + 0.06
            }
            return settled
        case .emojiPopup, .emojiSearch, .emojiRecent, .emojiMid, .emojiReduced:
            state.emojiPicker.update(
                text: "Launch ", selection: NSRange(location: 7, length: 0), at: 0)
            if pose == .emojiRecent {
                for emoji in ["👍", "🚀", "🎉", "👍"] {
                    guard state.emojiPicker.pick(emoji, at: 0) != nil else {
                        throw FormFixtureError.invalidState("Emoji pick")
                    }
                }
                state.emojiPicker.advance(at: 1, visible: true, reducedMotion: pose.reduced)
                state.emojiPicker.prepare(
                    width: max(0, UILibrary.card(120, width: width).width - 40),
                    viewportHeight: viewport.height)
            }
            let opened = pose == .emojiRecent ? 1.0 : 0.0
            _ = state.emojiPicker.setOpen(true, at: opened)
            if pose == .emojiSearch { state.emojiPicker.updateSearch("rocket", at: opened) }
            state.focusedValue = "forms.emoji.picker.search"
            return opened + ((pose == .emojiMid || pose == .emojiReduced) ? 0.075 : 0.5)
        }
    }
    private static func withFormFixtureHeights<T>(
        state: UILibraryState, at time: Double, perform: () throws -> T
    ) rethrows -> T {
        try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: time)) {
            try UILibrary.withUpgradeHeight(96 + state.upgradePrompt.contentHeight) {
                try UILibrary.withNavigationHeights(state: state) {
                    try UILibrary.withComponentHeights(state: state, perform: perform)
                }
            }
        }
    }
    private static func formRect(_ rect: Rect) -> [Double] {
        [rect.x, rect.y, rect.width, rect.height]
    }
    private static func writeFormsPNG(_ image: CGImage, to url: URL) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw RenderError.write }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.write }
        print(url.path)
    }
}
