import AppKit
import StingRender

/// One surface owns requests and presentation. Only visible markers start work;
/// generations reject late reads after retry, removal or window closure.
@MainActor package final class ImagePreviewController {
    private struct Entry {
        var generation = UUID().uuidString
        var state: UIImagePreview.State = .loading
        var decoded: DecodedImagePreview?
        var task: Task<Void, Never>?
        var lastUsed = 0.0
    }
    package typealias Loader = @Sendable (String, ImageFileVersion?) async -> ImagePreviewLoad
    private let load: Loader
    private var entries: [String: Entry] = [:]
    private var visible = Set<String>()
    private var motion = ControlMotion()
    private weak var parent: NSView?
    private var closed = false
    private var windowObservation: WindowCloseObservation?
    private var revalidation: Task<Void, Never>?
    package var isAnimating: Bool { motion.isAnimating }
    package init(load: Loader? = nil, preloaded: [String: DecodedImagePreview] = [:]) {
        self.load =
            load ?? { path, version in
                return await Task.detached(priority: .utility) {
                    ImagePreviewLoader.load(path, version: version)
                }.value
            }
        for (source, image) in preloaded {
            let key = UUID().uuidString
            entries[source] = Entry(
                generation: key, state: .ready(key: key, width: image.width, height: image.height),
                decoded: image)
        }
    }
    package func reopen() { closed = false }
    package func observeWindow(_ window: NSWindow?) {
        windowObservation = nil
        if let window {
            reopen()
            windowObservation = WindowCloseObservation(window) { [weak self] in self?.close() }
        } else {
            close()
        }
    }
    package func close() {
        closed = true
        windowObservation = nil
        revalidation?.cancel()
        revalidation = nil
        for entry in entries.values { entry.task?.cancel() }
        entries.removeAll()
        visible.removeAll()
        motion.reset()
    }
    private func request(_ source: String, refresh: Bool = false) {
        guard !closed, entries[source]?.task == nil else { return }
        if refresh { entries[source] = Entry() }
        if entries[source] == nil { entries[source] = Entry() }
        let generation = entries[source]!.generation, version = entries[source]?.decoded?.version
        let loader = load
        entries[source]?.task = Task { [weak self] in
            let result = await loader(source, version)
            guard !Task.isCancelled, let self, !self.closed,
                self.entries[source]?.generation == generation
            else { return }
            let changed: Bool
            switch result {
            case .unchanged: changed = false
            case .failure(let message):
                changed = true
                self.entries[source]?.decoded = nil
                self.entries[source]?.state = .failure(message)
            case .ready(let image):
                changed = true
                let key = UUID().uuidString
                self.entries[source]?.generation = key
                self.entries[source]?.decoded = image
                self.entries[source]?.state = .ready(
                    key: key, width: image.width, height: image.height)
            }
            self.entries[source]?.task = nil
            self.synchronizeRevalidation()
            if changed { self.parent?.needsDisplay = true }
        }
    }
    /// Visible file images can change without another workspace event. The loader
    /// compares metadata off the UI actor and only decodes a changed file. Inline
    /// SVG sources are immutable, and failures retain their explicit retry flow.
    private func synchronizeRevalidation() {
        guard !closed,
            visible.contains(where: {
                entries[$0]?.decoded != nil && !$0.hasPrefix(SVGPreviewSource.prefix)
            })
        else {
            revalidation?.cancel()
            revalidation = nil
            return
        }
        guard revalidation == nil else { return }
        revalidation = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, !self.closed else { return }
                for source in self.visible
                where self.entries[source]?.decoded != nil
                    && !source.hasPrefix(SVGPreviewSource.prefix)
                {
                    self.request(source)
                }
            }
        }
    }
    @discardableResult package func perform(_ hit: HitRegion) -> Bool {
        if hit.action == .svgPresentation {
            _ = SVGPresentation.shared.select(hit.value)
            parent?.needsDisplay = true
            return true
        }
        guard hit.action == .imageRetry else { return false }
        guard visible.contains(hit.value), !closed else { return true }
        entries[hit.value]?.task?.cancel()
        entries[hit.value]?.task = nil
        request(hit.value, refresh: true)
        parent?.needsDisplay = true
        return true
    }
    package func update(
        _ frame: inout DisplayList, in parent: NSView, at time: Double, reduceMotion: Bool = false,
        focused: String? = nil, focusViewport: Rect? = nil,
        prepare: (ImagePreviewPixels, String) -> Void
    ) {
        guard !closed else { return }
        self.parent = parent
        var clips = DisplayClipStack(viewport: Rect(0, 0, frame.width, frame.height))
        var next = Set<String>(), commands: [DrawCommand] = []
        motion.beginFrame(at: time, reducedMotion: reduceMotion)
        for command in frame.commands {
            clips.consume(command)
            switch command {
            case .imagePreview(let rect, let source, let controls):
                let viewport = rect.clipped(to: clips.current)
                guard viewport.width > 0, viewport.height > 0 else { continue }
                next.insert(source)
                if entries[source] == nil
                    || (!visible.contains(source) && entries[source]?.decoded != nil)
                {
                    request(source)
                }
                entries[source]?.lastUsed = time
                let entry = entries[source]!
                var opacity = 1.0
                if let decoded = entry.decoded {
                    prepare(decoded.pixels, entry.generation)
                    opacity = motion.value(1, for: entry.generation, style: .gentle, initial: 0)
                }
                var image = DisplayList(width: frame.width, height: frame.height)
                UIImagePreview.draw(
                    entry.state, source: source, in: rect, controls: controls, opacity: opacity,
                    at: time, reduceMotion: reduceMotion,
                    focused: focused == source && (focusViewport?.contains(rect) ?? true),
                    into: &image)
                commands.append(.clip(viewport))
                commands += image.commands
                commands.append(.unclip)
                for var hit in image.hits {
                    if hit.action == .feedbackStatus {
                        hit.rect = hit.rect.clipped(to: viewport)
                    } else if hit.action == .openMedia {
                        hit.rect = hit.rect.clipped(to: viewport)
                        if hit.rect.width < 18 || hit.rect.height < 18 { continue }
                    } else if !viewport.contains(hit.rect) {
                        continue
                    }
                    frame.hits.append(hit)
                }
            default: commands.append(command)
            }
        }
        for source in visible.subtracting(next) {
            entries[source]?.task?.cancel()
            entries[source]?.task = nil
            if entries[source]?.decoded == nil { entries.removeValue(forKey: source) }
        }
        visible = next
        synchronizeRevalidation()
        let unused = entries.filter { !next.contains($0.key) }.sorted {
            $0.value.lastUsed > $1.value.lastUsed
        }
        for (source, _) in unused.dropFirst(4) { entries.removeValue(forKey: source) }
        motion.endFrame()
        frame.commands = commands
    }
}
