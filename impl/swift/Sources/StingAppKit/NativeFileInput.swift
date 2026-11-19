import AppKit
import StingRender

@MainActor package final class FileDropTarget: NSView {
    package var browse: (() -> Void)?
    package var dropped: (([URL]) -> Void)?
    package var hovering: ((Bool) -> Void)?
    package override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(false)
    }
    package required init?(coder: NSCoder) { fatalError() }
    package override func mouseDown(with event: NSEvent) { browse?() }
    package static func urls(in pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            as? [URL]) ?? []
    }
    package override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let valid = !Self.urls(in: sender.draggingPasteboard).isEmpty
        hovering?(valid)
        return valid ? .copy : []
    }
    package override func draggingExited(_ sender: (any NSDraggingInfo)?) { hovering?(false) }
    package override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        hovering?(false)
        let urls = Self.urls(in: sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        dropped?(urls)
        return true
    }
}

/// Reads selected local files off the main thread. No network transfer or write
/// occurs. Request identities prevent removed/retried reads from updating a row.
@MainActor package final class NativeFileInput {
    package typealias Reader =
        @Sendable (URL, Int, @escaping @Sendable (Double) -> Void) async throws -> Int
    package let drop = FileDropTarget(frame: .zero)
    package private(set) var state = UIFileInputState()
    private let reader: Reader
    private let maximumCount: Int
    private let maximumBytes: Int
    private var urls: [String: URL] = [:]
    private var requests: [String: UUID] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var panel: NSOpenPanel?
    package var changed: ((UIFileInputState) -> Void)?
    package var chooseFiles: (() -> [URL])?
    package init(
        in host: NSView, maximumCount: Int = 2, maximumBytes: Int = 20_000_000,
        reader: @escaping Reader = NativeFileInput.read
    ) {
        self.maximumCount = max(1, maximumCount)
        self.maximumBytes = max(1, maximumBytes)
        self.reader = reader
        host.addSubview(drop)
        drop.isHidden = true
        drop.browse = { [weak self] in self?.browse() }
        drop.dropped = { [weak self] in self?.accept($0) }
        drop.hovering = { [weak self] value in
            self?.state.dragging = value
            self?.publish()
        }
    }
    package func place(in rect: Rect, hidden: Bool) {
        drop.frame = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
        drop.isHidden = hidden
        if hidden, state.dragging {
            state.dragging = false
            publish()
        }
    }
    package func browse() {
        guard !drop.isHidden else { return }
        if let chooseFiles {
            accept(chooseFiles())
            return
        }
        guard panel == nil, let owner = drop.window else { return }
        let panel = NSOpenPanel()
        self.panel = panel
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        panel.beginSheetModal(for: owner) { [weak self, weak panel] response in
            guard let self, self.panel === panel else { return }
            self.panel = nil
            if response == .OK, let panel { self.accept(panel.urls) }
        }
    }
    package func accept(_ candidates: [URL]) {
        state.message = nil
        for url in candidates {
            guard url.isFileURL else {
                state.message = "Choose local files."
                continue
            }
            let url = url.standardizedFileURL
            guard !urls.values.contains(url) else { continue }
            guard state.items.count < maximumCount else {
                state.message = "You can import up to \(maximumCount) files."
                continue
            }
            let id = UUID().uuidString
            urls[id] = url
            state.items.append(UIFileItem(id: id, name: url.lastPathComponent))
            start(id)
        }
        publish()
    }
    package func remove(_ id: String) {
        requests.removeValue(forKey: id)
        tasks.removeValue(forKey: id)?.cancel()
        urls.removeValue(forKey: id)
        state.items.removeAll { $0.id == id }
        state.message = nil
        publish()
    }
    package func retry(_ id: String) {
        guard state.items.contains(where: { $0.id == id }), requests[id] == nil else { return }
        start(id)
        publish()
    }
    private func start(_ id: String) {
        guard let url = urls[id], let index = state.items.firstIndex(where: { $0.id == id }) else {
            return
        }
        let request = UUID()
        requests[id] = request
        state.items[index].phase = .reading(0)
        let reader = reader, limit = maximumBytes
        tasks[id] = Task { [weak self] in
            do {
                let bytes = try await reader(url, limit) { [weak self] value in
                    Task { @MainActor [weak self] in
                        guard let self, self.requests[id] == request,
                            let index = self.state.items.firstIndex(where: { $0.id == id })
                        else { return }
                        self.state.items[index].phase = .reading(
                            min(1, max(0, value.isFinite ? value : 0)))
                        self.publish()
                    }
                }
                self?.finish(id, request: request, phase: .ready(bytes))
            } catch {
                self?.finish(
                    id, request: request,
                    phase: error is CancellationError
                        ? .cancelled : .failure(error.localizedDescription))
            }
        }
    }
    private func finish(_ id: String, request: UUID, phase: UIFileItem.Phase) {
        guard requests[id] == request, let index = state.items.firstIndex(where: { $0.id == id })
        else { return }
        requests[id] = nil
        tasks[id] = nil
        state.items[index].phase = phase
        publish()
    }
    package func cancel() {
        panel?.cancel(nil)
        panel = nil
        requests.removeAll()
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        for index in state.items.indices {
            if case .reading = state.items[index].phase { state.items[index].phase = .cancelled }
        }
        state.dragging = false
        publish()
    }
    package func reset() {
        cancel()
        urls.removeAll()
        state = UIFileInputState()
        publish()
    }
    private func publish() { changed?(state) }
    package nonisolated static func read(
        _ url: URL, limit: Int, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> Int {
        let work = Task.detached(priority: .userInitiated) {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true else { throw failure("Choose a regular file.") }
            guard (values.fileSize ?? 0) <= limit else {
                throw failure("File exceeds the size limit.")
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var total = 0, last = 0.0
            while true {
                try Task.checkCancellation()
                let data =
                    try handle.read(upToCount: min(65_536, max(1, limit - total + 1))) ?? Data()
                if data.isEmpty { break }
                total += data.count
                guard total <= limit else { throw failure("File exceeds the size limit.") }
                let fraction = min(1, Double(total) / Double(max(1, values.fileSize ?? total)))
                if fraction - last >= 0.05 {
                    last = fraction
                    progress(fraction)
                }
            }
            try Task.checkCancellation()
            return total
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }
    nonisolated private static func failure(_ message: String) -> NSError {
        NSError(
            domain: "Sting.LocalImport", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
