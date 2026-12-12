import StingAppKit
import AppKit
import UniformTypeIdentifiers
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Genuine native callback boundary. No event monitors, synthetic input, timer,
/// window creation or model I/O. Async tasks perform only asset/file/export jobs.
@MainActor final class UILibraryMediaHost {
    struct Hooks {
        var clock: () -> Double
        var read: () -> UILibraryMediaPortsState
        var write: (UILibraryMediaPortsState) -> Void
        var focusedID: () -> String?
        var setFocused: (String?) -> Void
        /// Must acknowledge the actual canvas responder AND assign focusedID.
        var focusCanvas: (String) -> Bool
        var reveal: (OneShotUI.Rect) -> Void
        var invalidate: () -> Void
        var announce: (String) -> Void
        var navigate: (Bool) -> Void
        var ownerWindow: () -> NSWindow?
        /// Nil for the exact gallery fixture: no invisible PNG encoding work.
        var exportPNG: ((Data, UIAvatarCropper.ExportRequest) -> Void)? = nil
    }
    private enum Owner { case viewer, avatar }
    private struct Pixel {
        let pixels: ImagePreviewPixels
        var used: UInt64
    }
    private struct PendingPhoto {
        let request: UIAvatarCropper.ChooseRequest, key: String, photo: UILibraryMediaImageIO.Photo
    }
    private weak var canvas: SurfaceCanvas?
    private let hooks: Hooks, assets: UILibraryMediaAssetOwner
    private var bodies: [Int: OneShotUI.Rect] = [:], viewport = OneShotUI.Rect(0, 0, 0, 0),
        overlayViewport = OneShotUI.Rect(0, 0, 0, 0)
    private var available = false, removed = false, synchronizing = false, consuming = false,
        focusing = false
    private var frameTime = 0.0, lastTime = 0.0, epoch: UInt64 = 0
    private var owner: Owner?, magnifyOwner: Owner?, captured = Set<String>(),
        suppressClick = Set<String>()
    private var modalTrap = false, scrollLocked = false, preModalFocus: String?,
        lastFocused: String?
    private var pendingFocus: String? {
        didSet { if oldValue != pendingFocus { pendingFocusOrigin = hooks.focusedID() } }
    }
    private var pendingFocusOrigin: String?, requestedFocus: String?
    private var effects: [UILibraryMediaPortsState.Effect] = []
    private var recipes: [String: UIMediaArtwork.Recipe] = [:],
        bindings: [String: [UInt64: UILibraryMasonryGalleryState.AssetRequest]] = [:]
    private var needed = Set<String>(), scheduled = Set<String>(), failed = Set<String>(),
        queue: [String] = [], assetTask: Task<Void, Never>?
    private var pixels: [String: Pixel] = [:], pixelUse: UInt64 = 0, uploaded = Set<String>()
    private var panel: NSOpenPanel?, panelRequest: UIAvatarCropper.ChooseRequest?,
        queuedChoice: UIAvatarCropper.ChooseRequest?, choiceTask: Task<Void, Never>?,
        choiceRequest: UIAvatarCropper.ChooseRequest?, pendingPhoto: PendingPhoto?
    private var acceptedPhoto: (key: String, photo: UILibraryMediaImageIO.Photo)?,
        exportTask: Task<Void, Never>?, exportRequest: UIAvatarCropper.ExportRequest?
    private let hostID = UUID().uuidString
    init(
        in canvas: SurfaceCanvas, assets: UILibraryMediaAssetOwner = UILibraryMediaAssetOwner(),
        hooks: Hooks
    ) {
        self.canvas = canvas
        self.assets = assets
        self.hooks = hooks
    }

    var nativeViews: [NSView] { [] }
    var isModal: Bool { !removed && hooks.read().isModal }
    var blocksScroll: Bool { !removed && (scrollLocked || hooks.read().isModal) }
    var isCapturing: Bool { available && !removed && (owner != nil || !captured.isEmpty) }
    var overlayPanels: [OneShotUI.Rect] { available && !removed ? hooks.read().overlayPanels : [] }
    var navigationAnchor: String? {
        reconcileFocus()
        return pendingFocus
    }
    private func time() -> Double {
        let floor = hooks.read().lastTime, sample = synchronizing ? frameTime : hooks.clock()
        return sample.isFinite ? max(floor, sample) : floor
    }
    private static func valid(_ r: OneShotUI.Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy(\.isFinite)
            && r.width >= 0 && r.height >= 0
    }
    private static func finite(_ p: CGPoint) -> Bool { p.x.isFinite && p.y.isFinite }
    private func near(_ index: Int) -> Bool {
        guard available, let body = bodies[index] else { return false }
        let
            expanded = OneShotUI.Rect(
                viewport.x, viewport.y - 160, viewport.width, viewport.height + 320),
            r = body.clipped(to: expanded)
        return r.width > 0 && r.height > 0
    }
    private func readable(_ index: Int) -> Bool {
        guard available, let body = bodies[index] else { return false }
        let r = body.clipped(to: viewport)
        return r.width > 0 && r.height > 0
    }
    private func masonryVisible(in state: UILibraryMediaPortsState) -> Bool {
        state.isModal || (readable(145) && state.masonry.model.hasEntered)
    }
    private func publish(_ proposed: UILibraryMediaPortsState, invalidate: Bool = true) {
        var state = proposed
        let pending = state.takeEffects()
        hooks.write(state)
        consume(pending)
        if invalidate { hooks.invalidate() }
    }
    private func consume(_ incoming: [UILibraryMediaPortsState.Effect]) {
        effects.append(contentsOf: incoming)
        guard !consuming else { return }
        consuming = true
        defer { consuming = false }
        while !effects.isEmpty {
            let batch = effects
            effects.removeAll(keepingCapacity: true)
            for effect in batch {
                switch effect {
                case .masonry(.prepareImage(let request)):
                    recipes[request.key] = request.recipe
                    bindings[request.key, default: [:]][request.generation] = request
                    if request.full ? isModal : near(145) { schedule(request.recipe) }
                case .masonry(.cancelImage(let generation)):
                    for key in Array(bindings.keys) {
                        bindings[key]?.removeValue(forKey: generation)
                        if bindings[key]?.isEmpty == true {
                            bindings.removeValue(forKey: key)
                            if !visibleImageKeys(in: hooks.read()).contains(key) {
                                needed.remove(key)
                            }
                        }
                    }
                case .masonry(.modal(let modal)): consumeModal(modal)
                case .avatar(.choose(let request)):
                    queuedChoice = request
                    beginChoice(request)
                case .avatar(.cancelChoose(let request)): cancelChoiceJob(request)
                case .avatar(.export(let request)): beginExport(request)
                case .avatar(.cancelExport(let request)):
                    if exportRequest == request {
                        exportTask?.cancel()
                        exportTask = nil
                        exportRequest = nil
                    }
                case .avatar(.error(let message)): hooks.announce(message)
                case .avatar(.capturePointer(let id, let on)): capture("avatar.\(id)", on)
                case .avatar(.focus(let control)):
                    requestFocus(hooks.read().avatar.controlID(control))
                // Source demo save deadlines/loadMore/bookmark proposals/toasts are
                // already owned by the pure aggregate, never a second host queue.
                default: break
                }
            }
        }
    }
    private func capture(_ key: String, _ on: Bool) {
        if on && available { captured.insert(key) } else { captured.remove(key) }
        if !on {
            switch owner {
            case .viewer: if !captured.contains(where: { $0.hasPrefix("viewer.") }) { owner = nil }
            case .avatar: if !captured.contains(where: { $0.hasPrefix("avatar.") }) { owner = nil }
            case nil: break
            }
        }
    }
    private func consumeModal(_ effect: UIImageLightbox.Effect) {
        switch effect {
        case .focus(let control): requestFocus(hooks.read().masonry.lightboxID(for: control))
        case .focusTrap(let on):
            if on, !modalTrap { preModalFocus = hooks.focusedID() }
            modalTrap = on
            if !on {
                if pendingFocus?.hasPrefix(UILibraryMasonryGalleryState.id + ".lightbox.") == true {
                    pendingFocus = nil
                }
                if case .viewer = magnifyOwner { magnifyOwner = nil }
            }
        case .scrollLock(let on): scrollLocked = on
        case .restoreFocus(let requested):
            if let id = requested ?? preModalFocus { requestFocus(id) }
            preModalFocus = nil
        case .capturePointer(let id, let on): capture("viewer.\(id)", on)
        default: break
        }
    }
    /// Parent prepares the sole aggregate first, including lightboxViewport.
    /// This method drains effects, services prepared-image residency and focus.
    func synchronize(
        bodies: [Int: OneShotUI.Rect], viewport: OneShotUI.Rect, overlayViewport: OneShotUI.Rect,
        available: Bool, at now: Double, reducedMotion: Bool = false
    ) {
        guard !removed, now.isFinite, now >= max(lastTime, hooks.read().lastTime),
            Self.valid(viewport), Self.valid(overlayViewport), bodies.values.allSatisfy(Self.valid)
        else { return }
        if synchronizing {
            hooks.invalidate()
            return
        }
        synchronizing = true
        defer { synchronizing = false }
        self.bodies = bodies
        self.viewport = viewport
        self.overlayViewport = overlayViewport
        self.available = available
        lastTime = now
        frameTime = now
        if !available {
            pendingFocus = nil
            cancel(at: now)
        }
        var state = hooks.read()
        if state.avatar.model.exportEnabled != (hooks.exportPNG != nil) {
            state.avatar.setExportEnabled(hooks.exportPNG != nil, at: now)
        }
        let pending = state.takeEffects()
        hooks.write(state)
        consume(pending)
        if let original = acceptedPhoto, original.key != hooks.read().avatar.model.imageKey {
            acceptedPhoto = nil
        }
        if hooks.read().avatar.model.disposed {
            cancelChoiceJob(nil)
            exportTask?.cancel()
            exportTask = nil
            exportRequest = nil
            acceptedPhoto = nil
        }
        reconcileFocus()
        if available {
            if near(145) {
                for requests in bindings.values {
                    for request in requests.values where !request.full { schedule(request.recipe) }
                }
            }
            if near(146) {
                for recipe in hooks.read().cards.artworkRecipes {
                    recipes[recipe.key] = recipe
                    schedule(recipe)
                }
            }
            if near(147), !hooks.read().avatar.imageReady {
                let recipe = UILibraryAvatarUploadState.fixtureRecipe
                recipes[recipe.key] = recipe
                schedule(recipe)
            }
            for key in visibleImageKeys(in: hooks.read()) {
                if let recipe = recipes[key] { schedule(recipe) }
            }
            flushPixels()
            adoptPendingPhoto()
            if let request = queuedChoice { beginChoice(request) }
            if isModal, modalTrap, pendingFocus == nil, hooks.ownerWindow()?.isKeyWindow == true,
                hooks.focusedID()?.hasPrefix(UILibraryMasonryGalleryState.id + ".lightbox.") != true
            {
                requestFocus(hooks.read().masonry.lightboxID(for: .close))
            }
            if let pending = pendingFocus {
                _ = focus(pending)
            } else if hooks.focusedID() != lastFocused {
                _ = focus(hooks.focusedID())
            }
        }
    }
    private func visibleImageKeys(in state: UILibraryMediaPortsState) -> Set<String> {
        var keys = Set<String>()
        if masonryVisible(in: state) { keys.formUnion(state.masonry.preparedImageKeys) }
        if readable(146), !state.isModal {
            keys.formUnion(state.cards.models.compactMap { $0.content.imageKey })
        }
        if readable(147), !state.isModal, let key = state.avatar.model.imageKey { keys.insert(key) }
        return keys
    }
    private func imageKeysToUpload() -> Set<String> {
        let state = hooks.read()
        var keys = visibleImageKeys(in: state)
        if readable(146) { keys.formUnion(state.cards.artworkRecipes.map(\.key)) }
        if readable(147), !state.avatar.imageReady {
            keys.insert(UILibraryAvatarUploadState.fixtureRecipe.key)
        }
        let modal = state.isModal
        let masonryIsVisible = masonryVisible(in: state)
        for (key, requests) in bindings
        where requests.values.contains(where: { $0.full ? modal : masonryIsVisible }) {
            keys.insert(key)
        }
        return keys
    }
    private func schedule(_ recipe: UIMediaArtwork.Recipe) {
        guard !removed, recipe.isValid, !failed.contains(recipe.key) else { return }
        recipes[recipe.key] = recipe
        needed.insert(recipe.key)
        guard pixels[recipe.key] == nil, scheduled.insert(recipe.key).inserted else { return }
        queue.append(recipe.key)
        drainAssets()
    }
    private func nextAsset() -> (String, UIMediaArtwork.Recipe)? {
        while !queue.isEmpty {
            let key = queue.removeFirst()
            if needed.contains(key), let recipe = recipes[key] { return (key, recipe) }
            scheduled.remove(key)
        }
        return nil
    }
    private func drainAssets() {
        guard !removed, assetTask == nil, !queue.isEmpty else { return }
        let generation = epoch, worker = assets
        assetTask = Task { [weak self, worker] in
            while !Task.isCancelled {
                guard let self, !self.removed, self.epoch == generation,
                    let (key, recipe) = self.nextAsset()
                else { break }
                let result = await worker.prepare(recipe)
                guard !Task.isCancelled, !self.removed, self.epoch == generation else { break }
                self.scheduled.remove(key)
                self.assetFinished(key, result)
            }
            guard let self, self.epoch == generation else { return }
            self.assetTask = nil
            if !self.queue.isEmpty { self.drainAssets() }
        }
    }
    private func store(_ value: ImagePreviewPixels, key: String) {
        let bytes = value.bytes.count
        guard bytes <= 64 * 1024 * 1024 else { return }
        pixelUse &+= 1
        pixels.removeValue(forKey: key)
        while pixels.count >= 64
            || pixels.values.reduce(0, { $0 + $1.pixels.bytes.count }) > 64 * 1024 * 1024 - bytes
        {
            guard let key = pixels.min(by: { $0.value.used < $1.value.used })?.key else { break }
            pixels.removeValue(forKey: key)
        }
        pixels[key] = Pixel(pixels: value, used: pixelUse)
    }
    private func assetFinished(_ key: String, _ result: ImagePreviewPixels?) {
        guard !removed else { return }
        if let result {
            store(result, key: key)
            // Coalesce arrivals into the next visible frame. Offscreen
            // prefetch only warms the pixel cache until that card enters.
            if available, imageKeysToUpload().contains(key) { canvas?.needsDisplay = true }
            return
        }
        failed.insert(key)
        guard let requests = bindings.removeValue(forKey: key) else { return }
        var changed = false
        for request in requests.values.sorted(by: { $0.generation < $1.generation }) {
            var fresh = hooks.read()
            guard fresh.masonry.assetRequests[request.generation] == request,
                fresh.masonry.completeAsset(
                    generation: request.generation, key: key, ready: false, at: time())
            else { continue }
            publish(fresh, invalidate: false)
            changed = true
        }
        if changed { canvas?.needsDisplay = true }
    }
    /// Uploading the same immutable key is a cheap renderer residency check.
    /// CPU pixels survive retainPreparedImages eviction; no art regeneration is
    /// needed for currently retained frame keys on their next appearance.
    private func flushPixels() {
        guard available, !removed, let canvas else { return }
        let keys = imageKeysToUpload()
        // Chosen UUID keys have no procedural Recipe. Their separately retained
        // original still owns the bounded preview after the general LRU and GPU
        // residency have evicted it while the user browsed other full images.
        if let original = acceptedPhoto, keys.contains(original.key), pixels[original.key] == nil {
            store(original.photo.preview, key: original.key)
        }
        for key in keys.sorted() {
            guard var entry = pixels[key] else { continue }
            pixelUse &+= 1
            entry.used = pixelUse
            pixels[key] = entry
            guard canvas.prepareImage(entry.pixels, key: key) else { continue }
            uploaded.insert(key)
            if let requests = bindings[key] {
                for request in requests.values.sorted(by: { $0.generation < $1.generation }) {
                    var fresh = hooks.read()
                    if fresh.masonry.assetRequests[request.generation] == request {
                        _ = fresh.masonry.completeAsset(
                            generation: request.generation, key: key, ready: true, at: time())
                        publish(fresh, invalidate: false)
                    }
                    bindings[key]?.removeValue(forKey: request.generation)
                }
                if bindings[key]?.isEmpty == true { bindings.removeValue(forKey: key) }
            }
        }
        if readable(146), !hooks.read().cards.imagesReady,
            hooks.read().cards.artworkRecipes.allSatisfy({ uploaded.contains($0.key) })
        {
            var fresh = hooks.read()
            fresh.cards.setImagesReady(true, at: time())
            publish(fresh, invalidate: false)
        }
        if readable(147), uploaded.contains(UILibraryAvatarUploadState.fixtureRecipe.key),
            !hooks.read().avatar.imageReady, hooks.read().avatar.model.imageKey == nil
        {
            var fresh = hooks.read()
            let accepted = fresh.avatar.installFixture(at: time())
            if accepted { publish(fresh, invalidate: false) }
        }
    }
    private func beginChoice(_ request: UIAvatarCropper.ChooseRequest) {
        guard !removed, hooks.read().avatar.model.pendingChoice == request else {
            queuedChoice = nil
            return
        }
        guard available, !isModal, let window = hooks.ownerWindow() else {
            queuedChoice = request
            return
        }
        if panelRequest == request || choiceTask != nil || pendingPhoto?.request == request {
            return
        }
        if panel != nil { cancelPanel() }
        let picker = NSOpenPanel()
        panel = picker
        panelRequest = request
        queuedChoice = nil
        picker.allowedContentTypes = [.image]
        picker.canChooseDirectories = false
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = false
        picker.prompt = "Choose photo"
        let generation = epoch
        picker.beginSheetModal(for: window) { [weak self, weak picker] response in
            guard let self, !self.removed, self.epoch == generation, let picker,
                self.panel === picker, self.panelRequest == request
            else { return }
            self.panel = nil
            self.panelRequest = nil
            guard response == .OK, let url = picker.url else {
                var state = self.hooks.read()
                let accepted = state.avatar.cancelChoice(request, at: self.time())
                if accepted { self.publish(state) }
                return
            }
            let worker = self.assets
            self.choiceRequest = request
            self.choiceTask = Task { [weak self, worker] in
                let result = await worker.choose(url, limits: request.limits)
                guard !Task.isCancelled, let self, !self.removed, self.epoch == generation,
                    self.choiceRequest == request
                else { return }
                self.choiceTask = nil
                self.choiceRequest = nil
                guard self.hooks.read().avatar.model.pendingChoice == request else { return }
                switch result {
                case .ready(let photo):
                    self.pendingPhoto = PendingPhoto(
                        request: request,
                        key: "media.chosen." + self.hostID + "." + UUID().uuidString, photo: photo)
                    self.adoptPendingPhoto()
                case .failure(let failure):
                    var state = self.hooks.read()
                    let accepted = state.avatar.failChoice(
                        request, failure: failure, at: self.time())
                    if accepted { self.publish(state) }
                }
            }
        }
    }
    private func cancelPanel() {
        let old = panel
        panel = nil
        panelRequest = nil
        old?.cancel(nil)
    }
    private func cancelChoiceJob(_ request: UIAvatarCropper.ChooseRequest?) {
        if request == nil || panelRequest == request { cancelPanel() }
        if request == nil || choiceRequest == request {
            choiceTask?.cancel()
            choiceTask = nil
            choiceRequest = nil
        }
        if request == nil || pendingPhoto?.request == request { pendingPhoto = nil }
        if request == nil || queuedChoice == request { queuedChoice = nil }
    }
    private func adoptPendingPhoto() {
        guard available, !removed, let pending = pendingPhoto else { return }
        guard hooks.read().avatar.model.pendingChoice == pending.request else {
            pendingPhoto = nil
            return
        }
        guard let canvas, canvas.prepareImage(pending.photo.preview, key: pending.key) else {
            return
        }
        var fresh = hooks.read()
        let accepted = fresh.avatar.completeChoice(
            pending.request, imageKey: pending.key, naturalWidth: pending.photo.width,
            naturalHeight: pending.photo.height, at: time())
        if accepted {
            acceptedPhoto = (pending.key, pending.photo)
            store(pending.photo.preview, key: pending.key)
            uploaded.insert(pending.key)
            pendingPhoto = nil
            publish(fresh)
        } else {
            pendingPhoto = nil
        }
    }
    private func beginExport(_ request: UIAvatarCropper.ExportRequest) {
        guard !removed, hooks.exportPNG != nil, hooks.read().avatar.model.pendingExport == request
        else { return }
        exportTask?.cancel()
        exportRequest = request
        let generation = epoch, worker = assets
        let photo = acceptedPhoto.flatMap { $0.key == request.descriptor.imageKey ? $0.photo : nil }
        exportTask = Task { [weak self, worker] in
            // The art worker may have evicted an old fixture while the viewer
            // used other full images. Restore its immutable source before PNG.
            if photo == nil,
                request.descriptor.imageKey == UILibraryAvatarUploadState.fixtureRecipe.key
            {
                _ = await worker.prepare(UILibraryAvatarUploadState.fixtureRecipe)
            }
            let result: Result<Data, Error>
            do {
                result = .success(try await worker.export(request.descriptor, photo: photo))
            } catch { result = .failure(error) }
            guard !Task.isCancelled, let self, !self.removed, self.epoch == generation,
                self.exportRequest == request
            else { return }
            self.exportTask = nil
            self.exportRequest = nil
            var state = self.hooks.read()
            let accepted = state.avatar.completeExport(request, at: self.time())
            guard accepted else { return }
            self.publish(state)
            switch result {
            case .success(let data): self.hooks.exportPNG?(data, request)
            case .failure(let error):
                self.hooks.announce("Could not export avatar: " + error.localizedDescription)
            }
        }
    }
    private func hits(_ state: UILibraryMediaPortsState) -> [HitRegion] {
        var list = DisplayList(
            width: max(0, overlayViewport.width), height: max(0, overlayViewport.height))
        for index in 145...147 {
            if let body = bodies[index] {
                state.draw(index, in: body, focused: hooks.focusedID(), into: &list)
            }
        }
        state.drawOverlays(viewport: overlayViewport, focused: hooks.focusedID(), into: &list)
        return list.hits
    }
    private func known(_ value: String, in state: UILibraryMediaPortsState) -> HitRegion? {
        hits(state).last { $0.value == value && $0.accessibility.enabled != false }
    }
    func navigationCandidates(hits: [HitRegion]) -> [HitRegion] {
        hooks.read().masonry.navigationCandidates(hits: hits)
    }
    func keyboardID(for value: String) -> String? {
        let state = hooks.read()
        if state.isModal {
            guard
                let control = state.masonry.model.lightbox.control(
                    for: value, id: UILibraryMasonryGalleryState.id + ".lightbox"),
                control != .stage, control != .backdrop,
                state.masonry.model.lightbox.layout?.controls[control] != nil
            else { return nil }
            return value
        }
        if let control = state.avatar.control(for: value), state.avatar.imageReady,
            !state.avatar.model.disposed
        {
            switch control {
            case .crop, .zoom, .choose: return value
            }
        }
        if value.hasPrefix(UILibraryMasonryGalleryState.id + "."),
            let control = state.masonry.model.control(
                for: value, id: UILibraryMasonryGalleryState.id)
        {
            switch control {
            case .loadMore:
                guard state.masonry.model.loadMoreEnabled, state.masonry.model.hasMore else {
                    return nil
                }
            case .filter: break
            case .open(let id):
                guard state.masonry.model.hasEntered,
                    state.masonry.model.visibleItems.contains(where: { $0.id == id })
                else { return nil }
            case .save(let id):
                guard state.masonry.model.hasEntered, state.masonry.model.savingEnabled,
                    state.masonry.model.saving[id] == nil,
                    state.masonry.model.visibleItems.contains(where: { $0.id == id })
                else { return nil }
            }
            return value
        }
        guard let hit = known(value, in: state), hit.acceptsInput else { return nil }
        return hit.keyboardID ?? hit.value
    }
    private func revealRect(_ value: String, in state: UILibraryMediaPortsState) -> OneShotUI.Rect?
    {
        if state.isModal { return known(value, in: state)?.rect }
        if let control = state.avatar.control(for: value), let layout = state.avatar.model.layout {
            switch control {
            case .crop: return state.avatar.model.presentedCropBox
            case .zoom: return layout.slider.hitRect
            case .choose: return layout.choose
            }
        }
        if let control = state.masonry.model.control(
            for: value, id: UILibraryMasonryGalleryState.id),
            let layout = state.masonry.model.layout
        {
            switch control {
            case .filter(let category): return layout.categories[category]
            case .loadMore: return layout.loadMore
            case .open(let id): return state.masonry.model.imageRect(for: id)
            case .save(let id):
                guard let tile = layout.tiles.first(where: { $0.id == id }),
                    let image = state.masonry.model.imageRect(for: id), tile.image.width > 0
                else { return nil }
                let scale = image.width / tile.image.width
                return OneShotUI.Rect(
                    image.x + (tile.save.x - tile.image.x) * scale,
                    image.y + (tile.save.y - tile.image.y) * scale, tile.save.width * scale,
                    tile.save.height * scale)
            }
        }
        return known(value, in: state)?.rect
    }
    private func reconcileFocus() {
        guard let id = pendingFocus else { return }
        let actual = hooks.focusedID()
        if actual != pendingFocusOrigin && actual != id {
            pendingFocus = nil
            return
        }
        if keyboardID(for: id) == nil { pendingFocus = nil }
    }
    private func requestFocus(_ value: String) {
        guard !removed else { return }
        pendingFocus = value
        if available { _ = focus(value) }
        hooks.invalidate()
    }
    @discardableResult func focus(_ value: String?) -> Bool {
        if value.map(UILibraryMediaPortsState.owns) != true {
            pendingFocus = nil
        } else if let pending = pendingFocus, pending != value {
            pendingFocus = nil
        }
        guard available, !removed else { return false }
        guard let value, UILibraryMediaPortsState.owns(value) else {
            lastFocused = value
            var state = hooks.read()
            state.focus(nil, at: time())
            publish(state, invalidate: false)
            if state.isModal, hooks.ownerWindow()?.isKeyWindow == true {
                requestFocus(state.masonry.lightboxID(for: .close))
            }
            return false
        }
        if focusing { return requestedFocus == value && hooks.focusedID() == value }
        guard let id = keyboardID(for: value) else { return false }
        if let rect = revealRect(value, in: hooks.read()), rect.width > 0, rect.height > 0, !isModal
        {
            hooks.reveal(rect)
        }
        guard let region = known(value, in: hooks.read()), region.rect.width > 0,
            region.rect.height > 0, region.accessibility.hidden != true
        else {
            pendingFocus = value
            hooks.invalidate()
            return false
        }
        guard hooks.ownerWindow()?.isKeyWindow == true else {
            pendingFocus = value
            return false
        }
        focusing = true
        requestedFocus = id
        let accepted = hooks.focusCanvas(id)
        focusing = false
        requestedFocus = nil
        guard accepted, hooks.focusedID() == id, keyboardID(for: value) == id else {
            pendingFocus = value
            return false
        }
        lastFocused = id
        pendingFocus = nil
        var state = hooks.read()
        state.focus(value, at: time())
        publish(state, invalidate: false)
        hooks.invalidate()
        return true
    }
    @discardableResult func tab(backward: Bool) -> Bool {
        guard available, !removed, isModal else { return false }
        let candidates = navigationCandidates(hits: hits(hooks.read())).filter {
            $0.acceptsInput && $0.accessibility.hidden != true
        }
        guard !candidates.isEmpty else { return true }
        let current = navigationAnchor ?? hooks.focusedID(),
            i = candidates.firstIndex { ($0.keyboardID ?? $0.value) == current },
            count = candidates.count
        let next = i.map { ($0 + (backward ? count - 1 : 1)) % count } ?? (backward ? count - 1 : 0)
        _ = focus(candidates[next].keyboardID ?? candidates[next].value)
        return true
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        guard available, !removed, UILibraryMediaPortsState.owns(hit.value) else { return false }
        if suppressClick.remove(hit.value) != nil { return true }
        var state = hooks.read()
        if state.isModal, !hit.value.hasPrefix(UILibraryMasonryGalleryState.id + ".lightbox.") {
            return true
        }
        guard known(hit.value, in: state) != nil else { return false }
        let handled = state.activate(hit.value, at: time())
        if handled { publish(state) }
        return handled
    }
    func key(_ event: NSEvent) -> Bool {
        guard available, !removed, event.type == .keyDown else { return false }
        if event.keyCode == 48, isModal {
            return tab(backward: event.modifierFlags.contains(.shift))
        }
        if event.keyCode == 53, isCapturing, !isModal {
            cancel(at: time())
            return true
        }
        let responder = hooks.ownerWindow()?.firstResponder as? NSTextView,
            editing = responder?.isEditable == true, composing = responder?.hasMarkedText() == true
        if (editing || composing), !isModal { return false }
        let keys: [UInt16: String] = [
            123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp", 115: "Home",
            119: "End", 36: "Enter", 76: "Enter", 49: " ", 53: "Escape",
        ]
        let key = keys[event.keyCode] ?? event.charactersIgnoringModifiers ?? ""
        guard !key.isEmpty, isModal || hooks.focusedID().map(UILibraryMediaPortsState.owns) == true
        else { return false }
        var state = hooks.read()
        let handled = state.key(
            key, focused: hooks.focusedID(), at: time(), modifiers: UICompositeModifiers(event.modifierFlags),
            shift: event.modifierFlags.contains(.shift))
        if handled {
            publish(state)
            return true
        }
        if (key == "Enter" || key == " "),
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            let id = hooks.focusedID(), let hit = known(id, in: state)
        {
            return activate(hit)
        }
        return false
    }
    @discardableResult func mouseDown(_ event: NSEvent, hit: HitRegion?, at point: CGPoint) -> Bool
    {
        guard available, !removed, event.type == .leftMouseDown, Self.finite(point) else {
            return false
        }
        pendingFocus = nil
        suppressClick.removeAll()
        var state = hooks.read()
        guard (state.isModal ? overlayViewport : viewport).contains(point.x, point.y) else {
            return false
        }
        let now = time()
        if state.isModal {
            let prefix = UILibraryMasonryGalleryState.id + ".lightbox."
            guard hit?.value.hasPrefix(prefix) == true else { return true }
            let value = hit!.value
            if value == state.masonry.lightboxID(for: .stage)
                || value == state.masonry.lightboxID(for: .backdrop), let body = bodies[145]
            {
                let handled = state.masonry.pointerDown(
                    value, x: point.x, y: point.y, in: body, at: now)
                if handled {
                    owner = .viewer
                    publish(state)
                    return true
                }
            }
            return false  // genuine chrome activation follows the ordinary path
        }
        guard let hit, known(hit.value, in: state) != nil else { return false }
        if hit.value.hasPrefix(UILibraryAvatarUploadState.id + ".") {
            let handled = state.avatar.pointerDown(hit.value, x: point.x, y: point.y, at: now)
            if handled {
                owner = .avatar
                publish(state)
                return true
            }
        }
        if let body = bodies[145], hit.value.hasPrefix(UILibraryMasonryGalleryState.id + ".") {
            _ = state.masonry.pointerDown(hit.value, x: point.x, y: point.y, in: body, at: now)
            publish(state, invalidate: false)
        }
        return false
    }
    @discardableResult func drag(_ event: NSEvent, at point: CGPoint) -> Bool {
        guard available, !removed, event.type == .leftMouseDragged, Self.finite(point), let owner
        else { return false }
        var state = hooks.read()
        switch owner {
        case .viewer:
            if let body = bodies[145] {
                _ = state.masonry.pointerMove(x: point.x, y: point.y, in: body, at: time())
            }
        case .avatar: _ = state.avatar.pointerMove(x: point.x, y: point.y, at: time())
        }
        publish(state)
        return true
    }
    func end(_ event: NSEvent, at point: CGPoint, cancelled: Bool = false) {
        guard !removed else { return }
        let active = owner
        owner = nil
        guard Self.finite(point) else {
            cancel(at: time())
            return
        }
        var state = hooks.read()
        let now = time()
        switch active {
        case .viewer:
            if let body = bodies[145] {
                state.masonry.pointerUp(
                    x: point.x, y: point.y, in: body, at: now, clickCount: event.clickCount,
                    cancelled: cancelled)
            } else {
                state.masonry.cancelPointer(at: now)
            }
            suppressClick.formUnion([
                state.masonry.lightboxID(for: .stage), state.masonry.lightboxID(for: .backdrop),
            ])
        case .avatar:
            _ = state.avatar.pointerUp(x: point.x, y: point.y, at: now, cancelled: cancelled)
            suppressClick.formUnion([state.avatar.controlID(.crop), state.avatar.controlID(.zoom)])
        case nil: state.masonry.cancelPointer(at: now)  // releases ordinary Save press
        }
        captured.removeAll()
        publish(state)
    }
    func hover(_ hit: HitRegion?, at point: CGPoint?) {
        guard available, !removed else { return }
        if let point, !Self.finite(point) { return }
        let inside =
            point.map { (isModal ? overlayViewport : viewport).contains($0.x, $0.y) } ?? false
        var state = hooks.read()
        state.hover(
            inside ? hit?.value : nil, x: inside ? point.map { Double($0.x) } : nil,
            y: inside ? point.map { Double($0.y) } : nil, at: time())
        publish(state)
    }
    /// Modal scroll is contained. Crop wheel owns only its authored crop box;
    /// ordinary page input falls through without forwarding any delta twice.
    @discardableResult func scroll(
        _ event: NSEvent, at point: CGPoint,
        chainRemainder: (_ vertical: Double, _ horizontal: Double) -> Void
    ) -> Bool {
        guard available, !removed, event.type == .scrollWheel, Self.finite(point) else {
            return false
        }
        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
        var dy = -Double(event.scrollingDeltaY) * factor,
            dx = -Double(event.scrollingDeltaX) * factor
        if event.modifierFlags.contains(.shift), dx == 0 {
            dx = dy
            dy = 0
        }
        guard dy.isFinite, dx.isFinite else { return false }
        var state = hooks.read()
        if state.isModal {
            guard overlayViewport.contains(point.x, point.y) else { return true }
            _ = state.masonry.scrollResult(
                by: dy, horizontal: dx, x: point.x, y: point.y, at: time())
            publish(state)
            return true
        }
        guard viewport.contains(point.x, point.y) else { return false }
        // AppKit sends phase-only zero-motion wheel events. They are not a
        // source wheel notch: passing deltaY0 would spuriously zoom out1.06x.
        if dx == 0, dy == 0 { return false }
        let handled = state.avatar.wheel(deltaY: dy, x: point.x, y: point.y, at: time())
        if handled { publish(state) }
        return handled
    }
    /// `amount` comes from the real NSMagnificationGesture event. Parent passes
    /// ended/cancelled phase so source Lightbox's 1.08 pinch snap can settle.
    @discardableResult func magnify(_ amount: Double, at point: CGPoint, ended: Bool = false)
        -> Bool
    {
        guard available, !removed, amount.isFinite, Self.finite(point) else { return false }
        var state = hooks.read()
        if magnifyOwner == nil {
            if state.isModal,
                state.masonry.model.lightbox.layout?.stage.contains(point.x, point.y) == true
            {
                magnifyOwner = .viewer
            } else if !state.isModal, viewport.contains(point.x, point.y),
                state.avatar.model.presentedCropBox?.contains(point.x, point.y) == true
            {
                magnifyOwner = .avatar
            } else {
                return state.isModal
            }
            state.cancelPointer(at: time())
            owner = nil
            captured.removeAll()
        }
        let factor = max(0.01, 1 + amount), now = time()
        switch magnifyOwner {
        case .viewer:
            let zoom = state.masonry.model.lightbox.zoom * factor
            guard zoom.isFinite else { return true }
            state.masonry.magnify(to: zoom, ended: ended, at: now)
        case .avatar:
            let zoom = state.avatar.model.zoom * factor
            guard zoom.isFinite else { return true }
            _ = state.avatar.pinchZoom(zoom, at: now)
        case nil: return false
        }
        if ended { magnifyOwner = nil }
        publish(state)
        return true
    }
    func cancel(at now: Double) {
        guard !removed, now.isFinite else { return }
        pendingFocus = nil
        owner = nil
        magnifyOwner = nil
        captured.removeAll()
        suppressClick.removeAll()
        var state = hooks.read()
        let t = max(now, state.lastTime)
        state.cancelPointer(at: t)
        state.hover(nil, x: nil, y: nil, at: t)
        publish(state, invalidate: false)
        // Key loss includes a real chooser sheet. Its current native request,
        // decoded pending photo and export generation are deliberately retained.
    }
    func remove(at now: Double) {
        guard !removed, now.isFinite else { return }
        cancel(at: now)
        epoch &+= 1
        pendingFocus = nil
        assetTask?.cancel()
        choiceTask?.cancel()
        exportTask?.cancel()
        assetTask = nil
        choiceTask = nil
        choiceRequest = nil
        exportTask = nil
        exportRequest = nil
        cancelPanel()
        queuedChoice = nil
        pendingPhoto = nil
        acceptedPhoto = nil
        bindings = [:]
        queue = []
        scheduled = []
        needed = []
        pixels = [:]
        recipes = [:]
        uploaded = []
        failed = []
        var state = hooks.read()
        state.unmount(at: max(now, state.lastTime))
        let pending = state.takeEffects()
        hooks.write(state)
        available = false
        removed = true
        modalTrap = false
        scrollLocked = false
        effects = []
        // Models have relinquished modal/capture ownership. Do not restore or
        // launch another native job while the actual window is being torn down.
        _ = pending
    }
}
