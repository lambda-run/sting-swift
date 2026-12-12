import StingAppKit
import AppKit
import UniformTypeIdentifiers
@testable import OneShotUI
import OneShotUIAppKit
import StingRender
import OneShotUICatalogSupport

/// The catalog owns one real input/provider adapter. Offline renderers exercise
/// the same value owners without constructing this host or reading pasteboards.
@MainActor final class UILibraryAIHost {
    typealias Hooks = UILibraryContainerHost.Hooks
    private struct Client {
        let input: UIAITextInput, generation: UInt64, multiline: Bool
        var field: UILibraryAIField
    }
    private let hooks: Hooks, execution = UIAIChatExecution(),
        composerExecution = UIAIChatExecution(), images = UILibraryMediaAssetOwner()
    private var previewTasks: [String: Task<Void, Never>] = [:],
        previewPixels: [String: ImagePreviewPixels] = [:], failedPreviews = Set<String>(),
        previewFiles: [String: UIAIFilePart] = [:]
    private weak var canvas: SurfaceCanvas?
    private var clients: [String: Client] = [:], deferred = Set<String>(),
        temporaryFiles = Set<URL>()
    private var available = false, removed = false, placing = false, consuming = false,
        pendingFocus: String?, pendingSelectAll = false
    private var viewport = Rect(0, 0, 0, 0)
    init(in canvas: SurfaceCanvas, hooks: Hooks) {
        self.canvas = canvas
        self.hooks = hooks
        canvas.registerForDraggedTypes([.fileURL, .png, .tiff])
        canvas.fileDragAction = { [weak self] pasteboard, point, on in
            self?.dragFiles(pasteboard, at: point, active: on) ?? []
        }
        canvas.fileDropAction = { [weak self] pasteboard, point in
            self?.dropFiles(pasteboard, at: point) ?? false
        }
    }
    static func owns(_ id: String) -> Bool {
        let id = UILibraryContainerPortsState.controlID(id)
        return id.hasPrefix("ai.live-chat.") || id.hasPrefix("ai.chat.")
            || id.hasPrefix("ai.composer.") || id.hasPrefix("ai.voice.")
    }
    var nativeViews: [NSView] { clients.values.map { $0.input.view } }
    var popupNativeViews: [NSView] {
        clients.values.filter { $0.field.overlay && !$0.input.view.isHidden }.map { $0.input.view }
    }
    var nativeInputIDs: Set<String> {
        Set(clients.filter { !$0.value.input.view.isHidden }.map(\.key))
    }
    var overlayPanels: [Rect] { available && !removed ? hooks.read().aiOverlayPanels : [] }
    private func time() -> Double { max(hooks.read().lastTime, hooks.clock()) }
    private func publish(_ state: UILibraryContainerPortsState) {
        hooks.write(state)
        consume()
        hooks.invalidate()
    }
    func synchronize(viewport: Rect, at now: Double, available: Bool, resolveInk: (Ink) -> Ink) {
        guard !removed, let canvas else { return }
        self.viewport = viewport
        self.available = available
        consume()
        preparePreviews()
        placing = true
        let fields = hooks.read().aiFields, ids = Set(fields.map(\.id))
        if !available || pendingFocus.map({ !ids.contains($0) }) == true { pendingFocus = nil }
        for id in Array(clients.keys) where !ids.contains(id) {
            capture(id, blur: true)
            if clients[id]?.input.remove() == true {
                capture(id, blur: true)
                clients[id] = nil
            }
        }
        for field in fields {
            if let old = clients[field.id],
                old.generation != field.generation || old.multiline != field.multiline
            {
                let focused = old.input.focused
                capture(field.id, blur: true)
                guard old.input.remove() else { continue }
                capture(field.id, blur: true)
                clients[field.id] = nil
                if focused, available { pendingFocus = field.id }
            }
            if clients[field.id] == nil {
                let input = UIAITextInput(
                    id: field.id, label: field.label, multiline: field.multiline, text: field.text)
                canvas.addSubview(input.view)
                clients[field.id] = .init(
                    input: input, generation: field.generation, multiline: field.multiline,
                    field: field)
                input.changed = { [weak self] in self?.changed(field.id) }
                input.selectionChanged = input.changed
                input.focusChanged = { [weak self] on in self?.focusChanged(field.id, on: on) }
                input.command = { [weak self] selector in
                    self?.command(selector, id: field.id) ?? false
                }
                if ["ai.live-chat.message", "ai.composer.input"].contains(field.id) {
                    input.files = { [weak self] files in
                        self?.addFiles(files, toward: field.id, generation: nil)
                    }
                }
                input.wheelRemainder = { [weak self] y, x in
                    self?.scrollRemainder(id: field.id, vertical: y, horizontal: x)
                }
            }
            guard var client = clients[field.id] else { continue }
            client.field = field
            clients[field.id] = client
            client.input.synchronize(
                field.text, selection: field.selection, placeholder: field.placeholder)
            client.input.place(
                in: field.rect, viewport: field.clip.map { $0.clipped(to: viewport) } ?? viewport,
                font: field.fontSize, ink: resolveInk(.text), placeholderInk: resolveInk(.muted),
                opacity: field.opacity, hidden: !available || field.opacity <= 0.001,
                enabled: field.enabled, editable: field.editable)
        }
        placing = false
        let pending = deferred
        deferred = []
        for id in pending {
            capture(id, blur: clients[id]?.input.focused != true)
            if clients[id]?.input.focused == true {
                acknowledge(id)
            } else if hooks.focusedID() == id {
                hooks.setFocused(nil)
            }
        }
        finishFocus()
    }
    private func changed(_ id: String) {
        if placing {
            deferred.insert(id)
            return
        }
        capture(id, blur: false)
    }
    private func capture(_ id: String, blur: Bool) {
        guard !removed, let client = clients[id] else { return }
        let now = time()
        var state = hooks.read()
        if id.hasPrefix("ai.live-chat.") {
            _ = state.liveChat.updateField(
                id: id, text: client.input.text, selection: client.input.selection,
                isComposing: client.input.isComposing, generation: client.generation, at: now)
            if blur, !client.input.isComposing { state.liveChat.blurField(id, at: now) }
        } else if id.hasPrefix("ai.chat.") {
            _ = state.chat.updateField(
                id: id, text: client.input.text, selection: client.input.selection,
                isComposing: client.input.isComposing, generation: client.generation, at: now)
            if blur, !client.input.isComposing { state.chat.blurField(id, at: now) }
        } else if id.hasPrefix("ai.composer.") {
            state.composer.updateField(
                id, text: client.input.text, selection: client.input.selection,
                isComposing: client.input.isComposing, generation: client.generation, at: now)
            if blur, !client.input.isComposing { state.composer.blurField(id, at: now) }
        }
        publish(state)
    }
    private func acknowledge(_ id: String) {
        guard clients[id]?.input.focused == true else { return }
        hooks.setFocused(id)
        var state = hooks.read()
        state.focus(id, at: time())
        hooks.write(state)
    }
    private func focusChanged(_ id: String, on: Bool) {
        if placing {
            deferred.insert(id)
            return
        }
        if on {
            if pendingFocus != id { pendingFocus = nil }
            acknowledge(id)
        } else {
            capture(id, blur: true)
            if hooks.focusedID() == id {
                hooks.setFocused(nil)
                var state = hooks.read()
                state.focus(nil, at: time())
                hooks.write(state)
            }
        }
    }
    func cancelPendingFocus(toward id: String?) { if pendingFocus != id { pendingFocus = nil } }
    @discardableResult func focus(_ id: String, selectAll: Bool = false) -> Bool {
        cancelPendingFocus(toward: id)
        guard !removed, available else { return false }
        guard let field = hooks.read().aiFields.first(where: { $0.id == id }) else {
            guard Self.owns(id), hooks.focusCanvas(id) else { return false }
            var state = hooks.read()
            state.focus(id, at: time())
            hooks.write(state)
            return true
        }
        pendingFocus = id
        pendingSelectAll = selectAll
        hooks.reveal(field.rect)
        finishFocus()
        hooks.invalidate()
        return true
    }
    private func finishFocus() {
        guard available, let id = pendingFocus, let client = clients[id],
            !client.input.view.isHidden
        else { return }
        if client.input.focus() {
            if pendingSelectAll {
                client.input.synchronize(
                    client.input.text,
                    selection: NSRange(location: 0, length: client.input.text.utf16.count),
                    placeholder: client.field.placeholder)
                capture(id, blur: false)
            }
            pendingFocus = nil
            pendingSelectAll = false
            acknowledge(id)
        }
    }
    func prepareForAction(toward id: String?) -> Bool {
        cancelPendingFocus(toward: id)
        let owner = id.map(UILibraryContainerPortsState.controlID)
        for (key, client) in clients where client.input.focused && key != id {
            guard !client.input.isComposing else { return false }
            let choosingCommand =
                key == "ai.chat.message" && owner?.hasPrefix("ai.chat.command.") == true
            capture(key, blur: !choosingCommand)
        }
        let now = time()
        var state = hooks.read()
        if owner?.hasPrefix("ai.live-chat.") != true { state.liveChat.dismissPopup(at: now) }
        if owner?.hasPrefix("ai.chat.") != true { state.chat.dismissPopup(at: now) }
        if owner?.hasPrefix("ai.composer.") != true, !state.composer.overlayPanels.isEmpty {
            _ = state.composer.activate("ai.composer.outside", at: now)
        }
        hooks.write(state)
        return true
    }
    @discardableResult func activate(_ hit: HitRegion) -> Bool {
        let id = hit.keyboardID ?? hit.value,
            control = UILibraryContainerPortsState.controlID(hit.keyboardID ?? hit.value)
        guard Self.owns(id), available, !removed, prepareForAction(toward: id) else { return false }
        if hooks.read().aiFields.contains(where: { $0.id == id }) { return focus(id) }
        let now = time()
        var state = hooks.read()
        let handled: Bool
        if control.hasPrefix("ai.composer."), hit.slider != nil, let value = Double(hit.value),
            value.isFinite
        {
            handled = state.composer.setSlider(control, value: value, at: now)
        } else {
            handled = state.activate(id, at: now)
        }
        hooks.write(state)
        if handled {
            if control.hasPrefix("ai.chat.command.") {
                pendingFocus = "ai.chat.message"
            } else if hooks.focusCanvas(id) {
                var next = hooks.read()
                next.focus(id, at: now)
                hooks.write(next)
            }
            consume()
            finishFocus()
            hooks.invalidate()
        }
        return handled
    }
    private func command(_ selector: Selector, id: String) -> Bool {
        guard available, let client = clients[id], !client.input.isComposing else { return false }
        if selector == #selector(NSResponder.insertTab(_:))
            || selector == #selector(NSResponder.insertBacktab(_:))
        {
            capture(id, blur: true)
            hooks.navigate(selector == #selector(NSResponder.insertBacktab(_:)))
            return true
        }
        let names: [Selector: String] = [
            #selector(NSResponder.insertNewline(_:)): "Enter",
            #selector(NSResponder.cancelOperation(_:)): "Escape",
        ]
        guard let key = names[selector] else { return false }
        var modifiers: UICompositeModifiers = []
        let flags = NSApp.currentEvent?.modifierFlags ?? []
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.control) { modifiers.insert(.control) }
        var state = hooks.read()
        let handled = state.key(
            key, focused: id, at: time(), modifiers: modifiers, isEditing: client.field.editable,
            isComposing: false)
        publish(state)
        return handled
    }
    func pointerDown(_ event: NSEvent, hit: HitRegion?) {
        guard available, !removed, let canvas else { return }
        let point = canvas.convert(event.locationInWindow, from: nil)
        let now = time()
        var state = hooks.read()
        if !state.liveChat.overlayPanels.contains(where: { $0.contains(point.x, point.y) }),
            hit?.value != "ai.live-chat.model"
        {
            state.liveChat.dismissPopup(at: now)
        }
        if !state.chat.overlayPanels.contains(where: { $0.contains(point.x, point.y) }),
            hit?.value != "ai.chat.message"
        {
            state.chat.dismissPopup(at: now)
        }
        if !state.composer.overlayPanels.contains(where: { $0.contains(point.x, point.y) }),
            state.composer.model.layout?.bar.contains(point.x, point.y) != true
        {
            _ = state.composer.activate("ai.composer.outside", at: now)
        }
        hooks.write(state)
    }
    func hover(at point: CGPoint?) {
        guard !removed else { return }
        var state = hooks.read()
        if state.liveChat.hoverAttachment(
            x: point.map { Double($0.x) }, y: point.map { Double($0.y) }, at: time())
        {
            hooks.write(state)
            hooks.invalidate()
        }
    }
    private func scrollRemainder(id: String, vertical: Double, horizontal: Double) {
        guard let field = clients[id]?.field else {
            hooks.scroll(vertical, horizontal)
            return
        }
        let visible = field.rect.clipped(
            to: field.clip.map { $0.clipped(to: viewport) } ?? viewport)
        let x = visible.x + visible.width / 2, y = visible.y + visible.height / 2, now = time()
        var state = hooks.read()
        var outerY = vertical, outerX = horizontal
        if id.hasPrefix("ai.chat.") {
            let r = state.chat.scrollResult(
                x: x, y: y, deltaX: horizontal, deltaY: vertical, at: now)
            outerY = r.outerV
        } else if id.hasPrefix("ai.composer.") {
            let r = state.composer.scrollResult(
                by: vertical, horizontal: horizontal, x: x, y: y, at: now)
            outerY = r.remainderVertical
            outerX = r.remainderHorizontal
        }
        hooks.write(state)
        consume()
        hooks.scroll(outerY, outerX)
        hooks.invalidate()
    }
    private func deliver(_ event: UIAIChatExecution.Event, composer: Bool) {
        guard !removed else { return }
        let now = time()
        var state = hooks.read()
        let wasVisible = composer ? state.composer.model.visible : state.liveChat.available
        if composer {
            state.composer.providerEvent(event, at: now)
        } else {
            state.liveChat.providerEvent(event, at: now)
        }
        let isVisible = composer ? state.composer.model.visible : state.liveChat.available
        hooks.write(state)
        consume()
        // Hidden streams still persist chunks and deliver errors/effects. Their
        // latest presentation is prepared when the owner returns to the viewport.
        if available && (wasVisible || isVisible) { hooks.invalidate() }
    }
    private func execute(_ effect: UIAIChatState.Effect, composer: Bool) {
        let actor = composer ? composerExecution : execution
        let deliver: UIAIChatExecution.Deliver = { [weak self] event in
            await self?.deliver(event, composer: composer)
        }
        switch effect {
        case .send(let request):
            Task {
                await actor.execute(request, send: UILibraryLiveChatState.send, deliver: deliver)
            }
        case .cancel(let generation): Task { await actor.cancel(generation: generation) }
        case .approval(let request):
            Task {
                await actor.executeApproval(
                    request, handler: UILibraryLiveChatState.approve, deliver: deliver)
            }
        case .error(let text): hooks.announce(text)
        case .finished: break
        }
    }
    func consume() {
        guard !consuming, !removed else { return }
        consuming = true
        defer { consuming = false }
        for _ in 0..<8 {
            let effects = hooks.update { state in
                (
                    state.liveChat.takeEffects(), state.chat.takeEffects(),
                    state.composer.takeEffects(), state.voice.takeEffects()
                )
            }
            guard let (live, chat, composer, voice) = effects else { return }
            if live.isEmpty && chat.isEmpty && composer.isEmpty && voice.isEmpty { break }
            for effect in live {
                switch effect {
                case .chat(let effect): execute(effect, composer: false)
                case .focus(let id): _ = focus(id)
                case .copy(let text):
                    let request = hooks.read().liveChat.pendingCopy, success = copy(text)
                    var next = hooks.read()
                    if let request {
                        _ = next.liveChat.completeCopy(request, success: success, at: time())
                    }
                    hooks.write(next)
                case .openURL(let url): open(url)
                case .pickFiles(let generation, let accept):
                    pickFiles(
                        toward: "ai.live-chat.message", generation: generation, accept: accept)
                }
            }
            for effect in chat {
                switch effect {
                case .focus(let id): _ = focus(id)
                case .clipboardWrite(let request):
                    let success = copy(request.text)
                    var next = hooks.read()
                    _ = next.chat.completeCopy(
                        generation: request.generation, success: success, at: time())
                    hooks.write(next)
                case .cancelCopy: break
                case .announcement(let text): hooks.announce(text)
                case .action(let title, let description): hooks.toast(title + ". " + description)
                case .openDataGrid: hooks.jump(148)
                }
            }
            for effect in composer {
                switch effect {
                case .focus(let id, let all): _ = focus(id, selectAll: all)
                case .pickFiles(let generation, let accept):
                    pickFiles(toward: "ai.composer.input", generation: generation, accept: accept)
                case .readClipboard(let generation): pasteComposer(generation: generation)
                case .copy(let generation, let text):
                    let success = copy(text)
                    var next = hooks.read()
                    next.composer.acknowledgeCopy(
                        generation: generation, success: success, at: time())
                    hooks.write(next)
                case .live(let effect): execute(effect, composer: true)
                case .openURL(let url): open(url)
                case .announcement(let text), .error(let text): hooks.announce(text)
                case .addConnector: hooks.toast("Connector directory")
                case .send, .approval, .cancel: break  // The fixture owner schedules these pretend callbacks.
                }
            }
            for effect in voice {
                if case .result(let text) = effect, !text.isEmpty { hooks.announce(text) }
            }
        }
    }
    private func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }
    private func open(_ value: String) {
        guard let url = URL(string: value),
            ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "")
        else { return }
        NSWorkspace.shared.open(url)
    }
    private func addFiles(_ files: [UIAIFilePart], toward id: String, generation: UInt64?) {
        guard !removed else { return }
        if let client = clients[id] { temporaryFiles.formUnion(client.input.takeTemporaryFiles()) }
        let now = time()
        var state = hooks.read()
        if id.hasPrefix("ai.live-chat.") {
            _ = state.liveChat.addFiles(files, generation: generation, at: now)
        } else if id.hasPrefix("ai.composer.") {
            _ = state.composer.addFiles(files, generation: generation, at: now)
        }
        publish(state)
        preparePreviews()
    }
    private func preparePreviews() {
        guard !removed else { return }
        var state = hooks.read()
        let pendingLive = state.liveChat.prompt.presentationFiles.map {
            ("ai.live-chat", state.liveChat.generation, $0)
        }
        let pendingComposer = state.composer.model.files.map {
            (
                "ai.composer", state.composer.generation,
                UIAIFilePart(
                    id: $0.id, name: $0.name, mediaType: $0.mimeType, url: $0.url, size: $0.bytes)
            )
        }
        let sentLive = state.liveChat.visibleAttachmentFiles.map {
            ("ai.live-chat", state.liveChat.generation, $0)
        }
        // Pending files have priority. One bound covers decoded pixels, failures
        // and in-flight jobs, including the currently visible sent image tiles.
        var seen = Set<String>()
        let all = Array(
            (pendingLive + pendingComposer + sentLive).filter { item in
                item.2.mediaType.hasPrefix("image/")
                    && seen.insert(item.0 + ".preview." + item.2.id).inserted
            }.prefix(24))
        let keys = Set(all.map { $0.0 + ".preview." + $0.2.id })
        for key in Array(previewTasks.keys) where !keys.contains(key) {
            previewTasks.removeValue(forKey: key)?.cancel()
        }
        previewPixels = previewPixels.filter { keys.contains($0.key) }
        failedPreviews.formIntersection(keys)
        previewFiles = previewFiles.filter { keys.contains($0.key) }
        var changed = false
        for (owner, generation, file) in all {
            let key = owner + ".preview." + file.id
            if let previous = previewFiles[key], previous != file {
                previewTasks.removeValue(forKey: key)?.cancel()
                previewPixels[key] = nil
                failedPreviews.remove(key)
                if owner == "ai.live-chat" {
                    state.liveChat.setAttachmentPreview(
                        id: file.id, key: nil, generation: state.liveChat.generation, at: time())
                    changed = true
                } else {
                    state.composer.setAttachmentPreview(
                        id: file.id, key: nil, generation: state.composer.generation, at: time())
                    changed = true
                }
            }
            previewFiles[key] = file
            if let pixels = previewPixels[key] {
                let readable =
                    owner == "ai.live-chat"
                    ? state.liveChat.available : state.composer.model.visible
                if available && readable { _ = canvas?.prepareImage(pixels, key: key) }
                if owner == "ai.live-chat",
                    state.liveChat.attachmentPreviewKeys[file.id] != key
                        || (state.liveChat.prompt.files.contains(where: { $0.id == file.id })
                            && state.liveChat.prompt.previewKeys[file.id] != key)
                {
                    state.liveChat.setAttachmentPreview(
                        id: file.id, key: key, generation: state.liveChat.generation, at: time())
                    changed = true
                }
                continue
            }
            // Supplied local attachments only. Model-provided remote URLs never
            // trigger an implicit network read for a thumbnail.
            guard
                owner != "ai.live-chat" || state.liveChat.prompt.files.contains(file)
                    || state.liveChat.visibleAttachmentFiles.contains(file)
            else { continue }
            guard previewTasks[key] == nil, !failedPreviews.contains(key), let raw = file.url,
                let url = URL(string: raw), url.isFileURL
            else { continue }
            let worker = images
            previewTasks[key] = Task { [weak self] in
                let result = await worker.choose(url, limits: .init(maxBytes: 20 * 1024 * 1024))
                guard let self, !self.removed, !Task.isCancelled, self.previewFiles[key] == file
                else { return }
                self.previewTasks[key] = nil
                guard case .ready(let photo) = result else {
                    self.failedPreviews.insert(key)
                    return
                }
                var next = self.hooks.read()
                let matches: Bool
                if owner == "ai.live-chat" {
                    let sameDraft =
                        next.liveChat.generation == generation
                        && next.liveChat.prompt.files.contains(file)
                    // A Send changes the field generation but preserves the file.
                    // Adopt its completed local image through current membership.
                    let sameSent = next.liveChat.visibleAttachmentFiles.contains(file)
                    matches = sameDraft || sameSent
                } else {
                    matches =
                        next.composer.generation == generation
                        && next.composer.model.files.contains { candidate in
                            candidate.id == file.id && candidate.url == file.url
                                && candidate.mimeType == file.mediaType
                        }
                }
                guard matches else { return }
                self.previewPixels[key] = photo.preview
                let readable =
                    owner == "ai.live-chat" ? next.liveChat.available : next.composer.model.visible
                if self.available && readable {
                    _ = self.canvas?.prepareImage(photo.preview, key: key)
                }
                if owner == "ai.live-chat" {
                    next.liveChat.setAttachmentPreview(
                        id: file.id, key: key, generation: next.liveChat.generation, at: self.time()
                    )
                } else {
                    next.composer.setAttachmentPreview(
                        id: file.id, key: key, generation: generation, at: self.time())
                }
                self.publish(next)
            }
        }
        if changed { hooks.write(state) }
    }
    private func pasteComposer(generation: UInt64) {
        guard hooks.read().composer.generation == generation else { return }
        if let client = clients.values.first(where: {
            $0.field.id.hasPrefix("ai.composer.") && $0.field.editable && $0.field.multiline
        }), client.input.importFiles(from: .general) {
            return
        }
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        var state = hooks.read()
        _ = state.composer.pasteContent(text: text, generation: generation, at: time())
        publish(state)
    }
    private func dropOwner(at point: CGPoint) -> String? {
        guard available, !removed else { return nil }
        let state = hooks.read()
        if state.liveChat.attachmentBounds?.contains(point.x, point.y) == true {
            return "ai.live-chat.message"
        }
        if state.composer.attachmentBounds?.contains(point.x, point.y) == true {
            return "ai.composer.input"
        }
        return nil
    }
    private func dragFiles(_ pasteboard: NSPasteboard, at point: CGPoint, active: Bool)
        -> NSDragOperation
    {
        let types = pasteboard.types ?? [],
            hasFiles = types.contains(.fileURL) || types.contains(.png) || types.contains(.tiff)
        let owner = active && hasFiles ? dropOwner(at: point) : nil
        var state = hooks.read()
        let now = time()
        state.liveChat.setDropActive(owner == "ai.live-chat.message", at: now)
        state.composer.setDropActive(owner == "ai.composer.input", at: now)
        publish(state)
        return owner == nil ? [] : .copy
    }
    private func dropFiles(_ pasteboard: NSPasteboard, at point: CGPoint) -> Bool {
        defer { _ = dragFiles(pasteboard, at: point, active: false) }
        guard let owner = dropOwner(at: point), let client = clients[owner] else { return false }
        return client.input.importFiles(from: pasteboard)
    }
    private func pickFiles(toward id: String, generation: UInt64, accept: String) {
        guard available, !removed, let window = canvas?.window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if !accept.isEmpty {
            panel.allowedContentTypes = accept.split(separator: ",").compactMap { part in
                let value = part.trimmingCharacters(in: .whitespaces)
                if value == "image/*" { return .image }
                if value.hasPrefix(".") {
                    return UTType(filenameExtension: String(value.dropFirst()))
                }
                return UTType(mimeType: value)
            }
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, !self.removed, response == .OK else { return }
            let files = panel.urls.map { url in
                UIAIFilePart(
                    name: url.lastPathComponent,
                    mediaType: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                        ?? "application/octet-stream", url: url.absoluteString,
                    size: try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            }
            self.addFiles(files, toward: id, generation: generation)
        }
    }
    func remove(at now: Double) {
        guard !removed else { return }
        pendingFocus = nil
        for id in Array(clients.keys) {
            capture(id, blur: true)
            _ = clients[id]?.input.remove()
            capture(id, blur: true)
        }
        clients = [:]
        for task in previewTasks.values { task.cancel() }
        previewTasks = [:]
        previewPixels = [:]
        failedPreviews = []
        previewFiles = [:]
        canvas?.fileDragAction = nil
        canvas?.fileDropAction = nil
        removed = true
        available = false
        let execution = execution, composerExecution = composerExecution
        Task {
            await execution.unmount()
            await composerExecution.unmount()
        }
        for url in temporaryFiles { try? FileManager.default.removeItem(at: url) }
        temporaryFiles = []
    }
}
