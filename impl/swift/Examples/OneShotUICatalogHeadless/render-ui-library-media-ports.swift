import Foundation
import CoreGraphics
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum MediaPose: String, CaseIterable {
        case galleryLoading = "masonry-loading"
        case gallery = "masonry-default"
        case galleryHover = "masonry-hover"
        case nature = "masonry-nature"
        case reflow = "masonry-filter-reflow"
        case savePending = "masonry-save-pending"
        case saved = "masonry-saved"
        case saveFailure = "masonry-save-failure"
        case load24 = "masonry-load24"
        case load40 = "masonry-load40"
        case opening = "lightbox-opening"
        case fullLoading = "lightbox-thumbnail-fallback"
        case lightbox = "lightbox-open"
        case next = "lightbox-next"
        case zoom = "lightbox-wheel-pinch"
        case swipe = "lightbox-touch-swipe"
        case cancel = "lightbox-touch-cancel"
        case closing = "lightbox-closing"
        case cardsLoading = "cards-loading"
        case cardsEntrance = "cards-entrance"
        case cards = "cards-loaded"
        case cardsHover = "cards-hover"
        case bookmark = "cards-bookmark-pop"
        case avatar = "avatar-default"
        case avatarPan = "avatar-pan"
        case avatarSlider = "avatar-slider"
        case avatarPinch = "avatar-two-pointer"
        case avatarError = "avatar-error"
        case avatarChoose = "avatar-choose-intent"
        case avatarCancel = "avatar-choose-cancel"
        case avatarEntrance = "avatar-choice-entrance"
        case avatarExport = "avatar-transparent-export"
        var card: Int {
            switch self {
            case .cardsLoading, .cardsEntrance, .cards, .cardsHover, .bookmark: return 146
            case .avatar, .avatarPan, .avatarSlider, .avatarPinch, .avatarError, .avatarChoose,
                .avatarCancel, .avatarEntrance, .avatarExport:
                return 147
            default: return 145
            }
        }
        var prefix: String {
            card == 145 ? "media.masonry." : card == 146 ? "media.cards." : "media.avatar."
        }
        var modal: Bool {
            [.opening, .fullLoading, .lightbox, .next, .zoom, .swipe, .cancel, .closing].contains(
                self)
        }
        var frames: Int {
            switch self {
            case .galleryLoading, .cardsLoading: return 20
            case .reflow: return 78
            case .savePending: return 75
            case .opening: return 26
            case .closing: return 75
            case .cardsEntrance: return 58
            case .bookmark: return 115
            case .avatarEntrance: return 74
            default: return 125
            }
        }
        var time: Double { Double(frames) / 60 }
        var coarse: Bool { self == .swipe || self == .cancel || self == .avatarPinch }
    }
    private struct MediaFailure: Error, CustomStringConvertible { let description: String }
    private struct MediaAction: Codable { let frame: Int, kind, value: String }
    private struct MediaExport: Codable {
        let file: String, generation: UInt64, sourceRect: Rect, pixels, bytes: Int,
            circleCornersTransparent: Bool
    }
    private struct MediaHit: Codable { let value, label: String, rect: Rect, onlyAX, hidden: Bool }
    private struct MediaEvidence: Codable {
        let file, pose, theme: String, targetCard, pixelWidth, pixelHeight, frame, rootCommands,
            nestedCommands, layers, clipDepth: Int, time, scroll: Double
        let card, body, readableViewport, windowViewport: Rect, sharedHeights: [Int: Double],
            states: [String: String], numbers: [String: Double], flags: [String: Bool]
        let itemIDs: [UIImageLightbox.ID], savedIDs: [UIImageLightbox.ID], preparedKeys: [String],
            actions: [MediaAction], effects: [String], exports: [MediaExport], hits: [MediaHit]
        let finiteNestedCommands, balancedNestedClips, actualGPUReadiness, sharedHeightSnapshot,
            targetFullyVisible: Bool
    }
    private struct MediaProof: Codable {
        let sourceCommit, sourceTree, rendering, inputScope, clock, artworkScope: String
        let catalogComponentCount, poseCount, expectedPNGCount, actualPNGCount: Int,
            themes: [String], widths: [Int], coverageCards: [Int], outputs: [MediaEvidence]
    }
    private struct MediaHistory {
        var actions: [MediaAction] = [], effects: [String] = [], exports: [MediaExport] = [],
            readyKeys = Set<String>(), recipes: [String: UIMediaArtwork.Recipe] = [:]
        var heldAssets: [UILibraryMasonryGalleryState.AssetRequest] = [],
            choice: UIAvatarCropper.ChooseRequest?,
            manualSave: (generation: UInt64, deadline: Double)?
        var saveRequests = 0, imageRequests = 0, captureIntent = false, modalIntent = false,
            restoreIntent = false, exportRequests = 0, photo: UILibraryMediaImageIO.Photo?
        var point: UIChartVertex?, second: UIChartVertex?, hovered: String?
    }
    @MainActor static func renderMediaPorts(to output: URL, device: MTLDevice) throws {
        guard UILibrary.componentCount > 147 else {
            throw MediaFailure(description: "Expected catalog cards through media index147")
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try checkMediaPreparedImages(
            device: device,
            proofURL: output.appendingPathComponent("media-prepared-image-gpu-proof.json"))
        let themes: [ColorTheme] = [.sting, .light], widths = [390.0, 1280.0]
        var evidence: [MediaEvidence] = []
        for theme in themes {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            var cache = UIMediaArtworkCache()
            for width in widths {
                for pose in MediaPose.allCases {
                    var state = UILibraryState(), history = MediaHistory(), height = 1800.0
                    state.themeLabel = theme.title
                    if pose == .saveFailure {
                        for index in 0..<16 {
                            guard
                                let recipe = UILibraryMasonryGalleryFixture.recipe(
                                    index: index, full: false)
                            else {
                                throw MediaFailure(description: "Missing failure adapter recipe")
                            }
                            _ = try mediaPrepare(
                                recipe, renderer: renderer, cache: &cache, history: &history)
                        }
                        let model = UIMasonryGallery(
                            items: UILibraryMasonryGalleryFixture.items(
                                readyKeys: history.readyKeys),
                            categories: UILibraryMasonryGalleryFixture.categories,
                            savingEnabled: true, loadMoreEnabled: true)
                        state.mediaPorts.masonry = UILibraryMasonryGalleryState(
                            model: model, usesLocalShowcase: false)
                    }
                    prepareMediaBackground(
                        &state, width: width, viewport: mediaViewport(width: width, height: height))
                    var scroll = placeMediaFrame(
                        &state, width: width, height: &height, pose: pose, frame: 0)
                    try mediaFixedAssets(
                        pose, state: &state, renderer: renderer, cache: &cache, history: &history,
                        at: 0)
                    try drainMediaEffects(
                        pose, state: &state, renderer: renderer, cache: &cache, history: &history,
                        output: output, theme: theme.rawValue, width: Int(width), frame: 0)
                    for frame in 1...pose.frames {
                        let now = Double(frame) / 60
                        if let save = history.manualSave, now >= save.deadline {
                            guard
                                state.mediaPorts.masonry.completeSave(
                                    generation: save.generation, success: false, at: now)
                            else {
                                throw MediaFailure(
                                    description: "Failure callback generation rejected")
                            }
                            history.manualSave = nil
                            history.actions.append(
                                .init(
                                    frame: frame, kind: "typed-save-failure",
                                    value: "350ms failure adapter; no provider"))
                        }
                        scroll = placeMediaFrame(
                            &state, width: width, height: &height, pose: pose, frame: frame)
                        try applyMediaActions(pose, frame: frame, state: &state, history: &history)
                        try drainMediaEffects(
                            pose, state: &state, renderer: renderer, cache: &cache,
                            history: &history, output: output, theme: theme.rawValue,
                            width: Int(width), frame: frame)
                        scroll = placeMediaFrame(
                            &state, width: width, height: &height, pose: pose, frame: frame)
                        try drainMediaEffects(
                            pose, state: &state, renderer: renderer, cache: &cache,
                            history: &history, output: output, theme: theme.rawValue,
                            width: Int(width), frame: frame)
                    }
                    let readable = mediaViewport(width: width, height: height),
                        window = Rect(0, 0, width, height)
                    var presentation = UILibraryPresentation()
                    presentation.time = pose.time
                    presentation.hintTime = pose.time
                    try withMediaHeights(state: state, at: pose.time) {
                        let card = UILibrary.card(pose.card, width: width, scroll: scroll)
                        guard
                            let body = UILibrary.mediaPortBodies(width: width, scroll: scroll)[
                                pose.card],
                            body == Rect(card.x + 20, card.y, card.width - 40, card.height),
                            readable.contains(card, tolerance: 0.001)
                        else {
                            throw MediaFailure(
                                description: "Target card not fully visible in actual root: "
                                    + pose.rawValue)
                        }
                        for index in 145...147 {
                            guard let expected = state.mediaPorts.heights[index], expected > 0,
                                abs(
                                    UILibrary.card(index, width: width, scroll: scroll).height
                                        - expected) < 1e-6
                            else {
                                throw MediaFailure(
                                    description: "Shared height snapshot disagreement at\(index)")
                            }
                        }
                        try assertMediaPose(pose, state: state, history: history, window: window)
                        let list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            nativeField: false, presentation: presentation)
                        if pose.modal {
                            guard
                                list.hits.contains(where: {
                                    $0.value == UILibraryMasonryGalleryState.id + ".lightbox"
                                        && $0.accessibilityModal == true && $0.rect == window
                                })
                            else {
                                throw MediaFailure(
                                    description: "Actual root draw lost full-window modal geometry")
                            }
                            var clips = DisplayClipStack(viewport: window), fullBackdrop = false
                            for command in list.commands {
                                if case .backdrop(let rect, _, let alpha) = command, rect == window,
                                    alpha > 0, clips.current.contains(window, tolerance: 0.001)
                                {
                                    fullBackdrop = true
                                }
                                clips.consume(command)
                            }
                            guard fullBackdrop else {
                                throw MediaFailure(
                                    description:
                                        "Full-window modal is still under readable-gallery/card clipping"
                                )
                            }
                        }
                        _ = try JSONEncoder().encode(list)
                        let inspection = try inspectMediaCommands(list.commands)
                        let hits = list.hits.filter { $0.value.hasPrefix(pose.prefix) },
                            clip = pose.modal ? window : readable
                        guard !hits.isEmpty,
                            hits.allSatisfy({
                                [$0.rect.x, $0.rect.y, $0.rect.width, $0.rect.height].allSatisfy(
                                    \.isFinite)
                            }),
                            hits.allSatisfy({
                                $0.accessibilityOnly == true || $0.accessibilityHidden == true
                                    || clip.contains($0.rect, tolerance: 0.01)
                            })
                        else {
                            throw MediaFailure(
                                description: "Missing/nonfinite/unclipped media hit metadata: "
                                    + pose.rawValue)
                        }
                        guard let tree = UIDrawingLayer.inspect(list.commands),
                            tree.preparedImageKeys.allSatisfy({ renderer.hasPreparedImage($0) })
                        else {
                            throw MediaFailure(
                                description: "Displayed image key not actually uploaded: "
                                    + pose.rawValue)
                        }
                        let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        renderer.commands = list.commands
                        let
                            image = try renderer.image(
                                size: CGSize(width: width, height: height), scale: 1),
                            url = output.appendingPathComponent(name)
                        try mediaPNG(image, to: url)
                        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                            let saved = CGImageSourceCreateImageAtIndex(source, 0, nil),
                            saved.width == Int(width), saved.height == Int(height)
                        else {
                            throw MediaFailure(
                                description: "Actual saved media PNG dimensions disagree")
                        }
                        evidence.append(
                            mediaEvidence(
                                pose, state: state, history: history, file: name,
                                theme: theme.rawValue, scroll: scroll, card: card, body: body,
                                readable: readable, window: window, list: list, hits: hits,
                                inspection: inspection, pixelWidth: saved.width,
                                pixelHeight: saved.height))
                    }
                }
            }
        }
        let expected = MediaPose.allCases.count * themes.count * widths.count,
            files = try FileManager.default.contentsOfDirectory(
                at: output, includingPropertiesForKeys: nil
            ).filter { $0.pathExtension.lowercased() == "png" }, names = Set(evidence.map(\.file))
        guard MediaPose.allCases.count == 32, expected == 128, evidence.count == expected,
            files.count == expected, names == Set(files.map(\.lastPathComponent)),
            Set(evidence.map(\.targetCard)) == Set(145...147)
        else {
            throw MediaFailure(description: "Actual media PNG set/count disagrees with32 poses")
        }
        let proof = MediaProof(
            sourceCommit: "83a885a0c3893547752ca8f33aea8c3add2ede92",
            sourceTree: "a46cb1a8340a3c3b3a0f3b52a28a43c42bad2beb",
            rendering:
                "Actual UILibrary.draw and shared component-height snapshot, production private-texture MetalRenderer.image. Adaptive window height grows to contain the actual target card, including40-item gallery and four narrow media cards.",
            inputScope:
                "Typed model gestures/actions and host effects only; no panels, native editors, actual focus, app/window, OS input or desktop verification. Generated image-choice completions are explicit fixture metadata acknowledgments.",
            clock:
                "Caller-owned60Hz monotonic source time; source350ms local save/900ms cards gate/250ms quiet crop deadlines; no tasks/timers/providers",
            artworkScope:
                "CPU UIMediaArtworkCache recipes prepared outside draw; actual GPU prepareImage/hasPreparedImage acknowledged before model readiness. Premultiplied source artwork before browser JPEG encoding; no byte-identical browser JPEG claim.",
            catalogComponentCount: UILibrary.componentCount, poseCount: MediaPose.allCases.count,
            expectedPNGCount: expected, actualPNGCount: files.count, themes: themes.map(\.rawValue),
            widths: widths.map(Int.init), coverageCards: [145, 146, 147], outputs: evidence)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(proof).write(
            to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Exported \(files.count) actual media PNGs from32 poses; crop PNGs are separately recorded under crops/. No desktop APIs used."
        )
    }
    private static func mediaViewport(width: Double, height: Double) -> Rect {
        Rect(0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
    }
    @MainActor private static func mediaPrepare(
        _ recipe: UIMediaArtwork.Recipe, renderer: MetalRenderer, cache: inout UIMediaArtworkCache,
        history: inout MediaHistory
    ) throws -> ImagePreviewPixels {
        guard let pixels = cache.prepare(recipe) else {
            throw MediaFailure(description: "CPU artwork preparation failed: " + recipe.key)
        }
        renderer.prepareImage(pixels, key: recipe.key)
        guard renderer.hasPreparedImage(recipe.key) else {
            throw MediaFailure(description: "GPU did not acknowledge prepared image: " + recipe.key)
        }
        history.readyKeys.insert(recipe.key)
        history.recipes[recipe.key] = recipe
        return pixels
    }
    @MainActor private static func mediaFixedAssets(
        _ pose: MediaPose, state: inout UILibraryState, renderer: MetalRenderer,
        cache: inout UIMediaArtworkCache, history: inout MediaHistory, at now: Double
    ) throws {
        if pose.card == 146 {
            for recipe in state.mediaPorts.cards.artworkRecipes {
                _ = try mediaPrepare(recipe, renderer: renderer, cache: &cache, history: &history)
            }
            state.mediaPorts.cards.setImagesReady(true, at: now)
        }
        if pose.card == 147 {
            let pixels = try mediaPrepare(
                UILibraryAvatarUploadState.fixtureRecipe, renderer: renderer, cache: &cache,
                history: &history)
            guard state.mediaPorts.avatar.installFixture(at: now) else {
                throw MediaFailure(description: "Initial avatar preparation acknowledgment failed")
            }
            history.photo = try UILibraryMediaImageIO.photo(pixels: pixels)
        }
    }
    @MainActor private static func drainMediaEffects(
        _ pose: MediaPose, state: inout UILibraryState, renderer: MetalRenderer,
        cache: inout UIMediaArtworkCache, history: inout MediaHistory, output: URL, theme: String,
        width: Int, frame: Int
    ) throws {
        let now = Double(frame) / 60
        for _ in 0..<16 {
            let effects = state.mediaPorts.takeEffects()
            if effects.isEmpty { return }
            for effect in effects {
                history.effects.append(String(describing: effect))
                switch effect {
                case .masonry(.prepareImage(let request)):
                    history.imageRequests += 1
                    if pose == .galleryLoading || (pose == .fullLoading && request.full) {
                        history.heldAssets.append(request)
                        continue
                    }
                    _ = try mediaPrepare(
                        request.recipe, renderer: renderer, cache: &cache, history: &history)
                    guard
                        state.mediaPorts.masonry.completeAsset(
                            generation: request.generation, key: request.key,
                            ready: renderer.hasPreparedImage(request.key), at: now)
                    else {
                        throw MediaFailure(
                            description: "Asset generation rejected after actual GPU upload")
                    }
                case .masonry(.saveRequested(let request)):
                    history.saveRequests += 1
                    if pose == .saveFailure {
                        history.manualSave = (request.generation, now + 0.35)
                    }
                case .masonry(.modal(let modal)):
                    switch modal {
                    case .focusTrap(let active), .scrollLock(let active):
                        history.modalIntent = history.modalIntent || active
                    case .restoreFocus: history.restoreIntent = true
                    case .capturePointer(_, let captured):
                        history.captureIntent = history.captureIntent || captured
                    case .focus(let control):
                        state.focusedValue = state.mediaPorts.masonry.lightboxID(for: control)
                    default: break
                    }
                case .avatar(.choose(let request)): history.choice = request
                case .avatar(.capturePointer(_, let captured)):
                    history.captureIntent = history.captureIntent || captured
                case .avatar(.focus(let control)):
                    state.focusedValue = state.mediaPorts.avatar.controlID(control)
                case .avatar(.export(let request)):
                    history.exportRequests += 1
                    guard let photo = history.photo,
                        request.descriptor.imageKey == state.mediaPorts.avatar.model.imageKey
                    else { throw MediaFailure(description: "Crop export image ownership mismatch") }
                    let descriptor = request.descriptor,
                        pixels = try UILibraryMediaImageIO.crop(
                            photo, sourceRect: descriptor.sourceRect,
                            outputPixels: descriptor.outputPixels, circular: descriptor.circularMask
                        ), png = try UILibraryMediaImageIO.png(pixels),
                        bytes = [UInt8](pixels.bytes), side = pixels.width
                    let transparent = [0, side - 1, (side - 1) * side, side * side - 1].allSatisfy {
                        bytes[$0 * 4 + 3] == 0
                    }
                    guard side == 256, pixels.height == 256, transparent,
                        state.mediaPorts.avatar.completeExport(request, at: now)
                    else {
                        throw MediaFailure(
                            description: "Transparent crop or current-generation completion failed")
                    }
                    let folder = output.appendingPathComponent("crops", isDirectory: true)
                    try FileManager.default.createDirectory(
                        at: folder, withIntermediateDirectories: true)
                    let name = "avatar-crop-\(theme)-\(width)-g\(request.generation).png"
                    try png.write(to: folder.appendingPathComponent(name), options: .atomic)
                    guard let source = CGImageSourceCreateWithData(png as CFData, nil),
                        let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
                        decoded.width == 256, decoded.height == 256
                    else {
                        throw MediaFailure(description: "Actual exported crop PNG is not256 square")
                    }
                    history.exports.append(
                        .init(
                            file: "crops/" + name, generation: request.generation,
                            sourceRect: descriptor.sourceRect, pixels: 256, bytes: png.count,
                            circleCornersTransparent: transparent))
                default: break
                }
            }
        }
        throw MediaFailure(description: "Media effect driver exceeded bounded16-batch drain")
    }
    private static func prepareMediaBackground(
        _ state: inout UILibraryState, width: Double, viewport: Rect
    ) {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(147, width: width).width - 40)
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
            width: full, viewportWidth: width, viewportHeight: viewport.height, at: 0,
            comboVisible: false, multipleVisible: false, reducedMotion: true)
        state.emojiPicker.advance(at: 0, visible: false, reducedMotion: true)
        state.emojiPicker.prepare(width: column, viewportHeight: viewport.height)
        state.datePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        state.diagramPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        state.collaborationPorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport))
        state.overlayPorts.measure(
            .init(
                fullWidth: column,
                viewport: viewport))
        state.pagePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport))
        state.mapRunPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport,
                coarse: false))
        state.layoutPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport,
                coarse: false))
    }
    @discardableResult private static func placeMediaFrame(
        _ state: inout UILibraryState, width: Double, height: inout Double, pose: MediaPose,
        frame: Int
    ) -> Double {
        let now = Double(frame) / 60,
            full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(147, width: width).width - 40)
        var scroll = 0.0
        for _ in 0..<4 {
            let before = state.mediaPorts.heights
            state.mediaPorts.measure(
                .init(
                    fullWidth: full,
                    columnWidth: column,
                    viewport: mediaViewport(width: width, height: height),
                    coarse: pose.coarse))
            let desired = ceil(
                (state.mediaPorts.heights[pose.card] ?? 0) + UILibrary.contentTop + 32)
            height = min(12_000, max(height, desired))
            let readable = mediaViewport(width: width, height: height),
                window = Rect(0, 0, width, height)
            scroll = withMediaHeights(state: state, at: now) {
                let target = UILibrary.navigationScrollTarget(
                    pose.card, width: width, height: height)
                state.mediaPorts.prepare(
                    .init(
                        bodies: UILibrary.mediaPortBodies(width: width, scroll: target),
                        viewport: readable,
                        overlayViewport: window,
                        at: now,
                        reducedMotion: false,
                        coarse: pose.coarse))
                return target
            }
            if before == state.mediaPorts.heights { break }
        }
        return scroll
    }
    private static func withMediaHeights<T>(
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
    private static func applyMediaActions(
        _ pose: MediaPose, frame: Int, state: inout UILibraryState, history: inout MediaHistory
    ) throws {
        let now = Double(frame) / 60
        func require(_ accepted: Bool, _ operation: String) throws {
            guard accepted else {
                throw MediaFailure(description: pose.rawValue + ": rejected " + operation)
            }
        }
        func record(_ kind: String, _ value: String) {
            history.actions.append(.init(frame: frame, kind: kind, value: value))
        }
        if frame == 60, pose == .galleryHover,
            let tile = state.mediaPorts.masonry.model.layout?.tiles.first
        {
            let id = state.mediaPorts.masonry.id(for: .open(tile.id))
            state.hoveredValue = id
            history.hovered = id
            state.mediaPorts.hover(
                id, x: tile.image.x + tile.image.width / 2, y: tile.image.y + tile.image.height / 2,
                at: now)
            record("typed-hover", id)
        }
        if (pose == .nature && frame == 50) || (pose == .reflow && frame == 70) {
            let category = pose == .nature ? "Nature" : "City",
                id = state.mediaPorts.masonry.id(for: .filter(category))
            try require(state.mediaPorts.activate(id, at: now), "filter " + category)
            record("filter", category)
        }
        if ([MediaPose.savePending, .saved, .saveFailure].contains(pose)),
            frame == (pose == .savePending ? 70 : 45)
        {
            let id = state.mediaPorts.masonry.id(for: .save(.number(0)))
            try require(state.mediaPorts.activate(id, at: now), "save item0")
            record("typed-save", id)
        }
        if (pose == .load24 && frame == 45) || (pose == .load40 && [20, 40, 60].contains(frame)) {
            try require(
                state.mediaPorts.activate(state.mediaPorts.masonry.id(for: .loadMore), at: now),
                "load source8")
            record("load-more", "append8, capped40")
        }
        if pose.modal, frame == 20 {
            let id = state.mediaPorts.masonry.id(for: .open(.number(0)))
            try require(state.mediaPorts.activate(id, at: now), "open viewer")
            record("open-lightbox", id)
        }
        if pose == .next, frame == 60 {
            try require(
                state.mediaPorts.key("ArrowRight", focused: state.focusedValue, at: now),
                "viewer next")
            record("key", "ArrowRight wraps source index")
        }
        if pose == .zoom, frame == 50, let g = state.mediaPorts.masonry.model.lightbox.layout {
            let result = state.mediaPorts.masonry.scrollResult(
                by: -23, horizontal: 11, x: g.stage.x + g.stage.width / 2,
                y: g.stage.y + g.stage.height / 2, at: now)
            try require(
                result.handled && result.remainderVertical == 0 && result.remainderHorizontal == 0,
                "stage wheel containment")
            record("wheel", "source1.15 zoom, both axes contained by modal")
        }
        if [.zoom, .swipe, .cancel].contains(pose), frame == 60,
            let body = state.mediaPorts.preparedBodies[145],
            let g = state.mediaPorts.masonry.model.lightbox.layout
        {
            let p = UIChartVertex(g.frame.x + g.frame.width / 2, g.frame.y + g.frame.height / 2),
                id = state.mediaPorts.masonry.lightboxID(for: .stage)
            history.point = p
            try require(
                state.mediaPorts.masonry.pointerDown(
                    id, x: p.x, y: p.y, in: body, at: now, pointerID: 1, touch: true), "touch down")
            if pose == .zoom {
                let p2 = UIChartVertex(p.x + 30, p.y)
                history.second = p2
                try require(
                    state.mediaPorts.masonry.pointerDown(
                        id, x: p2.x, y: p2.y, in: body, at: now, pointerID: 2, touch: true),
                    "second pinch pointer")
            }
            record("logical-touch-down", pose == .zoom ? "two pointers" : "one pointer")
        }
        if [.zoom, .swipe, .cancel].contains(pose), frame == 63,
            let body = state.mediaPorts.preparedBodies[145], let p = history.point
        {
            if pose == .zoom, let second = history.second {
                try require(
                    state.mediaPorts.masonry.pointerMove(
                        x: second.x + 45, y: second.y, in: body, at: now, pointerID: 2),
                    "pinch move")
            } else {
                try require(
                    state.mediaPorts.masonry.pointerMove(
                        x: p.x - 100, y: p.y + 8, in: body, at: now, pointerID: 1), "swipe move")
            }
            record("logical-touch-move", pose == .zoom ? "increase pointer distance" : "dx-100 dy8")
        }
        if [.zoom, .swipe, .cancel].contains(pose), frame == 65,
            let body = state.mediaPorts.preparedBodies[145], let p = history.point
        {
            if pose == .cancel {
                state.mediaPorts.masonry.cancelPointer(at: now)
            } else if pose == .zoom, let second = history.second {
                state.mediaPorts.masonry.pointerUp(
                    x: second.x + 45, y: second.y, in: body, at: now, pointerID: 2)
                state.mediaPorts.masonry.pointerUp(x: p.x, y: p.y, in: body, at: now, pointerID: 1)
            } else {
                state.mediaPorts.masonry.pointerUp(
                    x: p.x - 100, y: p.y + 8, in: body, at: now, pointerID: 1)
            }
            record(
                pose == .cancel ? "logical-cancel" : "logical-pointer-up",
                "source pinch/swipe lifecycle")
        }
        if pose == .closing, frame == 70 {
            try require(
                state.mediaPorts.key("Escape", focused: state.focusedValue, at: now), "viewer close"
            )
            record("key", "Escape closing midpoint")
        }
        if pose == .cardsHover, frame == 100, let body = state.mediaPorts.preparedBodies[146],
            let card = state.mediaPorts.cards.cardFrames(in: body).first
        {
            let id = state.mediaPorts.cards.cardID(0) + ".bookmark"
            state.hoveredValue = id
            history.hovered = id
            state.mediaPorts.hover(
                id, x: card.x + card.width / 2, y: card.y + card.height / 2, at: now)
            record("logical-pointer-hover", "first article lift")
        }
        if pose == .bookmark, frame == 100 {
            let id = state.mediaPorts.cards.cardID(0) + ".bookmark"
            try require(state.mediaPorts.activate(id, at: now), "bookmark")
            record("bookmark", id)
        }
        if [.avatarPan, .avatarPinch].contains(pose), frame == 60,
            let box = state.mediaPorts.avatar.model.presentedCropBox
        {
            let p = UIChartVertex(box.x + 60, box.y + 80)
            history.point = p
            try require(
                state.mediaPorts.avatar.pointerDown(
                    "media.avatar.crop", id: 1, x: p.x, y: p.y, at: now), "crop down")
            if pose == .avatarPinch {
                let second = UIChartVertex(p.x + 40, p.y)
                history.second = second
                try require(
                    state.mediaPorts.avatar.pointerDown(
                        "media.avatar.crop", id: 2, x: second.x, y: second.y, at: now),
                    "crop second pointer")
            }
            record("logical-crop-down", pose == .avatarPinch ? "two pointers" : "one pointer")
        }
        if [.avatarPan, .avatarPinch].contains(pose), frame == 63, let p = history.point {
            if pose == .avatarPinch, let second = history.second {
                try require(
                    state.mediaPorts.avatar.pointerMove(
                        id: 2, x: second.x + 40, y: second.y, at: now), "crop pinch")
            } else {
                try require(
                    state.mediaPorts.avatar.pointerMove(id: 1, x: p.x + 18, y: p.y - 14, at: now),
                    "crop pan")
            }
            record("logical-crop-move", pose == .avatarPinch ? "pinch ratio2" : "dx18 dy-14")
        }
        if [.avatarPan, .avatarPinch].contains(pose), frame == 65, let p = history.point {
            if pose == .avatarPinch, let second = history.second {
                _ = state.mediaPorts.avatar.pointerUp(id: 2, x: second.x + 40, y: second.y, at: now)
            }
            _ = state.mediaPorts.avatar.pointerUp(id: 1, x: p.x + 18, y: p.y - 14, at: now)
            record("logical-crop-up", "release real model capture IDs")
        }
        if pose == .avatarSlider, frame == 60 {
            try require(state.mediaPorts.avatar.setSliderValue(2.23, at: now), "crop slider")
            record("slider", "2.23, source.01 step")
        }
        if [.avatarError, .avatarChoose, .avatarCancel, .avatarEntrance].contains(pose), frame == 60
        {
            try require(
                state.mediaPorts.activate("media.avatar.choose", at: now),
                "real generation choose intent")
            record("choose-intent", "no native panel is opened")
        }
        if pose == .avatarError, frame == 61, let choice = history.choice {
            try require(
                state.mediaPorts.avatar.failChoice(choice, failure: .notImage, at: now),
                "source type failure")
            record("typed-choice-failure", "Choose an image file (JPEG, PNG, WebP…).")
        }
        if pose == .avatarCancel, frame == 61, let choice = history.choice {
            try require(state.mediaPorts.avatar.cancelChoice(choice, at: now), "choice cancel")
            record("typed-choice-cancel", "current chooser generation")
        }
        if pose == .avatarEntrance, frame == 70, let choice = history.choice {
            let recipe = UILibraryAvatarUploadState.fixtureRecipe
            try require(
                history.readyKeys.contains(recipe.key), "source fixture actual GPU readiness")
            try require(
                state.mediaPorts.avatar.completeChoice(
                    choice, imageKey: recipe.key, naturalWidth: 400, naturalHeight: 400, at: now),
                "generation-keyed prepared fixture selection")
            record(
                "typed-choice-completion",
                "prepared fixture metadata; explicit offscreen input fixture, no file selection")
        }
        if pose == .avatarExport {
            if frame == 40 {
                _ = state.mediaPorts.avatar.setSliderValue(2, at: now)
                record("slider", "2.0")
            }
            if frame == 50 {
                try require(
                    state.mediaPorts.avatar.key(
                        .right, focused: "media.avatar.crop", shift: true, at: now),
                    "physical crop key")
                record("key", "Shift+Right20")
            }
            if frame == 80 {
                state.mediaPorts.avatar.setExportEnabled(true, at: now)
                record("export-consumer", "enable250ms quiet crop")
            }
        }
    }
    private static func assertMediaPose(
        _ pose: MediaPose, state: UILibraryState, history: MediaHistory, window: Rect
    ) throws {
        let p = state.mediaPorts, g = p.masonry.model, l = g.lightbox, a = p.avatar.model
        func require(_ condition: Bool, _ description: String) throws {
            guard condition else {
                throw MediaFailure(description: pose.rawValue + ": " + description)
            }
        }
        if pose.card == 145 {
            try require(g.items.count >= 16 && g.hasEntered, "actual source gallery not prepared")
        }
        if pose.modal {
            try require(
                l.isPresented && history.modalIntent && l.layout?.viewport == window,
                "modal did not own the full window independently of readable gallery clip")
        }
        switch pose {
        case .galleryLoading:
            try require(
                !history.heldAssets.isEmpty && g.items.allSatisfy { $0.thumbnailKey.isEmpty },
                "loading source image acknowledgment was invented")
        case .gallery, .galleryHover:
            try require(
                g.items.count == 16 && g.items.allSatisfy { !$0.thumbnailKey.isEmpty },
                "initial16 prepared pictures missing")
        case .nature:
            try require(
                g.filter == "Nature" && g.visibleItems.allSatisfy { $0.category == "Nature" },
                "category filter missing")
        case .reflow:
            try require(g.filter == "City" && g.isAnimating, "filter/reflow midpoint missing")
        case .savePending:
            try require(
                g.saving[.number(0)] != nil && !g.saved.contains(.number(0))
                    && history.saveRequests == 1, "pending350ms save missing")
        case .saved:
            try require(
                g.saved.contains(.number(0)) && g.saving.isEmpty && history.saveRequests == 1,
                "source local save completion missing")
        case .saveFailure:
            try require(
                !g.saved.contains(.number(0)) && g.saving.isEmpty && p.toastCount > 0
                    && history.manualSave == nil, "save failure/feedback missing")
        case .load24: try require(g.items.count == 24 && g.hasMore, "source append8 missing")
        case .load40:
            try require(
                g.items.count == 40 && !g.hasMore
                    && g.items.allSatisfy { !$0.thumbnailKey.isEmpty },
                "load40 source limit/readiness missing")
        case .opening:
            try require(l.isAnimating && history.modalIntent, "viewer opening transition missing")
        case .fullLoading:
            try require(
                !l.fullReady && !history.heldAssets.isEmpty
                    && l.currentItem?.thumbnailKey.isEmpty == false,
                "full-image thumbnail fallback missing")
        case .lightbox:
            try require(l.index == 0 && l.fullReady, "viewer actual full readiness missing")
        case .next, .swipe:
            try require(l.index == 1 && l.fullReady, "next/swipe source image missing")
        case .zoom:
            try require(
                l.zoom > 2 && !l.isPinching && history.captureIntent,
                "wheel/two-pointer zoom missing")
        case .cancel:
            try require(
                l.index == 0 && !l.isDragging && !l.isPinching && history.captureIntent,
                "cancel altered source index or kept capture")
        case .closing:
            try require(l.phase == .closing && l.isAnimating, "viewer closing midpoint missing")
        case .cardsLoading:
            try require(
                !p.cards.loaded && p.cards.seen && p.cards.imagesReady,
                "900ms once-visible source loading gate missing")
        case .cardsEntrance:
            try require(
                p.cards.loaded && p.cards.models.contains { $0.presentationOpacity < 1 },
                "loaded card entrance midpoint missing")
        case .cards, .cardsHover, .bookmark:
            try require(
                p.cards.loaded && p.cards.models.allSatisfy { !$0.loading },
                "loaded four-card fixture missing")
            if pose == .cardsHover {
                try require(p.cards.models[0].presentationY < 0, "source hover lift missing")
            }
            if pose == .bookmark {
                try require(p.cards.models[0].bookmarked, "bookmark callback missing")
            }
        case .avatar:
            try require(
                p.avatar.imageReady && a.imageKey == UILibraryAvatarUploadState.fixtureRecipe.key
                    && a.zoom == 1.2, "source city fixture missing")
        case .avatarPan:
            // Source deltas subtract root screen coordinates. Adding18 can cross
            // a Double binade and round before subtracting the same pan origin;
            // compare physical offsets analytically, not by bit equality.
            let tolerance = 1e-9, errorX = abs(a.offset.x - 18), errorY = abs(a.offset.y + 14)
            try require(
                errorX <= tolerance && errorY <= tolerance && history.captureIntent
                    && !p.avatar.isCapturing,
                "crop pan/release missing: actual=(\(a.offset.x),\(a.offset.y)) expected=(18,-14) errors=(\(errorX),\(errorY)) tolerance=\(tolerance) origin=\(String(describing:history.point)) captureIntent=\(history.captureIntent) isCapturing=\(p.avatar.isCapturing) activePointerIDs=\(a.activePointerIDs)"
            )
        case .avatarSlider: try require(abs(a.zoom - 2.23) < 1e-9, "source.01 slider missing")
        case .avatarPinch:
            try require(
                abs(a.zoom - 2.4) < 1e-9 && !a.isPinching && !p.avatar.isCapturing,
                "two-pointer crop zoom missing")
        case .avatarError:
            try require(
                a.errorMessage == "Choose an image file (JPEG, PNG, WebP…)."
                    && a.pendingChoice == nil, "source chooser failure missing")
        case .avatarChoose:
            try require(
                a.pendingChoice != nil && history.choice != nil,
                "real generation-keyed choose intent missing")
        case .avatarCancel:
            try require(
                a.pendingChoice == nil && a.errorMessage == nil && history.choice != nil,
                "choice cancellation changed image/error")
        case .avatarEntrance:
            try require(
                a.imageGeneration == 2 && a.isAnimating && a.pendingChoice == nil,
                "new image finite scale entrance missing")
        case .avatarExport:
            try require(
                history.exportRequests == 1 && history.exports.count == 1
                    && history.exports[0].circleCornersTransparent && a.pendingExport == nil,
                "quiet transparent256 crop export/completion missing")
        }
    }
    private static func inspectMediaCommands(_ commands: [DrawCommand]) throws -> (
        commands: Int, layers: Int, depth: Int
    ) {
        _ = try JSONEncoder().encode(commands)
        guard let inspection = UIDrawingLayer.inspect(commands) else {
            throw MediaFailure(description: "Media command/depth budget exceeded")
        }
        var stack = [commands], maximum = 0
        while let items = stack.popLast() {
            var depth = 0
            for command in items {
                switch command {
                case .clip, .clipRounded:
                    depth += 1
                    maximum = max(maximum, depth)
                case .unclip:
                    depth -= 1
                    guard depth >= 0 else {
                        throw MediaFailure(description: "Negative nested media clip depth")
                    }
                case .layer(let layer):
                    guard layer.rasterPlan(scaleX: 1, scaleY: 1) != nil else {
                        throw MediaFailure(description: "Invalid finite layer raster geometry")
                    }
                    stack.append(layer.commands)
                default: break
                }
            }
            guard depth == 0 else {
                throw MediaFailure(description: "Unbalanced nested media clips")
            }
        }
        return (inspection.commandCount, inspection.layerCount, maximum)
    }
    private static func mediaPNG(_ image: CGImage, to url: URL) throws {
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw MediaFailure(description: "Media PNG destination") }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw MediaFailure(description: "Media PNG write")
        }
    }
    private static func mediaEvidence(
        _ pose: MediaPose, state: UILibraryState, history: MediaHistory, file: String,
        theme: String, scroll: Double, card: Rect, body: Rect, readable: Rect, window: Rect,
        list: DisplayList, hits: [HitRegion], inspection: (commands: Int, layers: Int, depth: Int),
        pixelWidth: Int, pixelHeight: Int
    ) -> MediaEvidence {
        let p = state.mediaPorts, g = p.masonry.model, l = g.lightbox, a = p.avatar.model
        let states = [
            "filter": g.filter, "lightboxPhase": l.phase.rawValue,
            "focusIntent": state.focusedValue ?? "", "avatarImage": a.imageKey ?? "",
            "avatarError": a.errorMessage ?? "",
        ]
        let numbers = [
            "galleryCount": Double(g.items.count),
            "visibleGalleryCount": Double(g.visibleItems.count),
            "galleryColumns": Double(g.layout?.columns ?? 0), "savedCount": Double(g.saved.count),
            "pendingSaves": Double(g.saving.count), "lightboxIndex": Double(l.index),
            "lightboxZoom": l.zoom, "lightboxScale": l.presentationScale,
            "lightboxOpacity": l.presentationOpacity, "avatarZoom": a.zoom,
            "avatarOffsetX": a.offset.x, "avatarOffsetY": a.offset.y,
            "avatarVisibleOffsetX": a.visibleOffset.x, "avatarVisibleOffsetY": a.visibleOffset.y,
            "avatarScale": a.presentationScale, "saveRequests": Double(history.saveRequests),
            "imageRequests": Double(history.imageRequests),
            "exports": Double(history.exportRequests),
            "cardsOpacityMinimum": p.cards.models.map(\.presentationOpacity).min() ?? 1,
            "toastCount": Double(p.toastCount),
        ]
        let flags = [
            "modal": p.isModal, "modalEffects": history.modalIntent,
            "captureEffects": history.captureIntent, "restoreEffects": history.restoreIntent,
            "cardsLoaded": p.cards.loaded, "cardsSeen": p.cards.seen,
            "cardsImagesReady": p.cards.imagesReady,
            "firstBookmarked": p.cards.models.first?.bookmarked ?? false,
            "lightboxFullGPUReady": l.fullReady, "avatarReady": p.avatar.imageReady,
            "avatarChoosePending": a.pendingChoice != nil, "avatarIsAnimating": a.isAnimating,
            "coarse": pose.coarse, "manualFailureAdapter": pose == .saveFailure,
        ]
        return .init(
            file: file, pose: pose.rawValue, theme: theme, targetCard: pose.card,
            pixelWidth: pixelWidth, pixelHeight: pixelHeight, frame: pose.frames,
            rootCommands: list.commands.count, nestedCommands: inspection.commands,
            layers: inspection.layers, clipDepth: inspection.depth, time: pose.time, scroll: scroll,
            card: card, body: body, readableViewport: readable, windowViewport: window,
            sharedHeights: UILibrary.componentCardHeights(state: state), states: states,
            numbers: numbers, flags: flags, itemIDs: g.items.map(\.id), savedIDs: g.saved,
            preparedKeys: history.readyKeys.sorted(), actions: history.actions,
            effects: history.effects, exports: history.exports,
            hits: hits.map {
                .init(
                    value: $0.value, label: $0.accessibilityLabel ?? "", rect: $0.rect,
                    onlyAX: $0.accessibilityOnly == true, hidden: $0.accessibilityHidden == true)
            }, finiteNestedCommands: true, balancedNestedClips: true, actualGPUReadiness: true,
            sharedHeightSnapshot: true, targetFullyVisible: true)
    }
}
