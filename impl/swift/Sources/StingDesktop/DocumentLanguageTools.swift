import AppKit
import StingAppKit
import StingProtocol
import StingProviders
import StingRender

@MainActor final class DocumentLanguageTools: NSObject {
    typealias Object = EditorLanguageServer.Object
    private let server: EditorLanguageServer
    private weak var editor: NSTextView?
    private weak var host: NSView?
    private let failure: (String) -> Void
    var definition: ((URL, DocumentTextPosition) -> Void)?
    private var starting: Task<Void, Error>?
    private var flushing: Task<Void, Never>?
    private var inspection: Task<Void, Never>?
    private var prompt: NoticeWindow?
    private var choices: ChoicePopover?
    private var info: DocumentLanguageCard?
    private var showsManualInfo = false
    private var pointerOffset: Int?
    private var pointerInspection: Task<Void, Never>?
    private var pointerDetails: [String]?
    private var pointerMessage: String?
    private struct Diagnostic {
        let range: NSRange
        let message: String
        let color: NSColor
    }
    private var diagnostics: [Diagnostic] = []
    private var closed = false

    init?(editor: NSTextView, host: NSView, path: String?, workspace: String, registration: LanguageServerOverride?, failure: @escaping (String) -> Void) {
        guard let path, path.hasPrefix("/") else { return nil }
        let file = URL(fileURLWithPath: path).standardizedFileURL
        guard let config = LanguageServerConfiguration.resolve(for: file, workspace: URL(fileURLWithPath: workspace), override: registration) else {
            if registration?.enabled == true {
                failure("Language server executable unavailable for ." + file.pathExtension)
            }
            return nil
        }
        self.editor = editor
        self.host = host
        self.failure = failure
        server = EditorLanguageServer(file: file, config: config)
        super.init()
        server.diagnostics = { [weak self] version, items in self?.showDiagnostics(items, version: version) }
        server.messageRequest = { [weak self] message, actions, reply in
            guard let self, !self.closed, self.prompt == nil else { reply(nil); return }
            do {
                var answered = false
                let prompt = try NoticeWindow(title: config.executable.lastPathComponent,
                    message: message, choices: actions) { index in
                    answered = true
                    reply(index)
                }
                self.prompt = prompt
                prompt.didClose = { [weak self] in
                    self?.prompt = nil
                    if !answered { reply(nil) }
                }
                prompt.showWindow(nil)
            } catch { reply(nil) }
        }
        let text = editor.string
        starting = Task { [server] in try await server.open(text: text) }
    }

    func changed() {
        beginInteraction()
        diagnostics = []
        editor?.needsDisplay = true
        choices?.close()
        flushing?.cancel()
        flushing = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(100))
                guard let self else { return }
                try await starting?.value
                try Task.checkCancellation()
                if let editor { try await server.synchronize(editor.string) }
            } catch { /* Interactive queries surface connection errors. */ }
        }
    }

    func semanticSyntax(for source: String) async -> SourceSyntax? {
        do {
            try await starting?.value
            try Task.checkCancellation()
            guard !closed, editor?.string == source else { return nil }
            let tokens = try await server.semanticTokens(for: source)
            guard !closed, !Task.isCancelled, editor?.string == source, !tokens.isEmpty else { return nil }
            return SourceSyntax(semanticTokens: tokens.map { ($0.range, $0.type) })
        } catch { return nil }
    }

    func saved(_ text: String) {
        Task { [weak self] in
            guard let self, !closed else { return }
            do {
                try await starting?.value
                if let editor { try await server.synchronize(editor.string) }
                try await server.didSave(text)
            } catch {}
        }
    }

    func close() {
        closed = true
        prompt?.close()
        info?.removeFromSuperview()
        flushing?.cancel()
        beginInteraction()
        choices?.close()
        server.diagnostics = nil
        Task { [server] in await server.close() }
    }

    func addMenuItems(to menu: NSMenu) {
        menu.addItem(.separator())
        for (title, selector) in [("Symbol Information", #selector(hover)),
            ("Go to Definition", #selector(goToDefinition)), ("Complete Symbol", #selector(complete))] {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
        }
    }

    @objc func hover() { inspect("hover") }
    @objc func goToDefinition() { inspect("definition") }
    func jumpToDefinition(at offset: Int) { inspect("definition", at: offset) }
    @objc func complete() { inspect("completion") }

    func beginInteraction() {
        inspection?.cancel()
        viewportChanged()
    }

    func viewportChanged() {
        showsManualInfo = false
        pointerMoved(to: nil)
        info?.isHidden = true
    }

    func pointerMoved(to offset: Int?) {
        guard offset != pointerOffset else { return }
        pointerInspection?.cancel()
        if !showsManualInfo { info?.isHidden = true }
        pointerMessage = nil
        pointerDetails = nil
        pointerOffset = offset
        guard let offset, !closed else { return }
        pointerInspection = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(400))
                guard let self, let editor, editor.window?.isKeyWindow == true else { return }
                pointerDetails = []
                updatePointerInfo()

                try await starting?.value
                try Task.checkCancellation()
                let source = editor.string
                let result = try await server.query("hover", text: source, offset: offset)
                guard !Task.isCancelled, editor.string == source else { return }
                pointerDetails = Self.symbolDetails(result)
                updatePointerInfo()
            } catch { /* Passive hover leaves the editor undisturbed if the server is unavailable. */ }
        }
    }

    private func updatePointerInfo() {
        guard !showsManualInfo, let offset = pointerOffset, let pointerDetails, let editor, editor.window?.isKeyWindow == true,
            !editor.isHiddenOrHasHiddenAncestor else { return }
        let details = diagnosticMessages(at: offset)
        let messages = details.isEmpty ? pointerDetails : details
        let message = messages.isEmpty ? nil : messages.joined(separator: "\n\n")
        guard message != pointerMessage else { return }
        pointerMessage = message
        info?.isHidden = true
        if let message { presentInfo(message, at: offset) }
    }

    private func inspect(_ method: String, at offset: Int? = nil) {
        guard let editor, !closed else { return }
        let source = editor.string, selection = editor.selectedRange()
        let location = offset ?? selection.location
        beginInteraction()
        inspection = Task { [weak self] in
            guard let self else { return }
            do {
                try await starting?.value
                try Task.checkCancellation()
                let result = try await server.query(method, text: source, offset: location)
                guard !closed, !Task.isCancelled, editor.string == source, editor.selectedRange() == selection else { return }
                switch method {
                case "hover":
                    let details = diagnosticMessages(at: location) + Self.symbolDetails(result)
                    showInfo(details.isEmpty ? "No symbol information at the caret." : details.joined(separator: "\n\n"))
                case "definition":
                    let target = (result as? [Object])?.first ?? result as? Object
                    let uri = target?["uri"] as? String ?? target?["targetUri"] as? String
                    let range = target?["range"] as? Object ?? target?["targetSelectionRange"] as? Object
                    guard let uri, let url = URL(string: uri), url.isFileURL,
                        let position = Self.position(range?["start"]) else {
                        if offset == nil { showInfo("No local definition found.") }
                        return
                    }
                    if server.represents(url) {
                        let range = NSRange(location: position.offset(in: source), length: 0)
                        editor.setSelectedRange(range)
                        editor.scrollRangeToVisible(range)
                    } else { definition?(url, position) }
                default: try showCompletions(result, source: source, selection: selection)
                }
            } catch {
                if !Task.isCancelled, !closed { failure(error.localizedDescription) }
            }
        }
    }

    private static func symbolDetails(_ result: Any) -> [String] {
        guard let contents = (result as? Object)?["contents"] else { return [] }
        return (contents as? [Any] ?? [contents]).compactMap { item in
            guard let value = (item as? Object)?["value"] as? String ?? item as? String,
                !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return value
        }
    }

    private static func position(_ object: Any?) -> DocumentTextPosition? {
        guard let value = object as? Object, let line = value["line"] as? Int,
            let column = value["character"] as? Int, line >= 0, column >= 0 else { return nil }
        return DocumentTextPosition(line: line, column: column)
    }

    private static func range(_ object: Any?, in source: String) -> NSRange? {
        guard let json = object as? Object, let start = position(json["start"]), let end = position(json["end"]) else { return nil }
        let a = start.offset(in: source), b = end.offset(in: source)
        guard b >= a else { return nil }
        return NSRange(location: a, length: b - a)
    }

    private func diagnosticMessages(at offset: Int) -> [String] {
        diagnostics.filter {
            NSLocationInRange(offset, $0.range) || ($0.range.length == 0 && offset == $0.range.location)
        }.map(\.message)
    }

    private func showDiagnostics(_ items: [Object], version: Int?) {
        guard let editor, !closed, server.matches(editor.string), version == nil || version == server.version else { return }
        let source = editor.string
        let characters = source as NSString
        diagnostics = items.compactMap { item in
            guard var range = Self.range(item["range"], in: source), let message = item["message"] as? String else {
                return nil
            }
            if range.length == 0 {
                // A point diagnostic at the end of a line is drawn under its last character.
                var start = 0, end = 0
                characters.getLineStart(&start, end: nil, contentsEnd: &end, for: range)
                if end > start {
                    range = characters.rangeOfComposedCharacterSequence(at: min(range.location, end - 1))
                }
            }
            let color: NSColor
            switch item["severity"] as? Int {
            case 2: color = .systemOrange
            case 3, 4: color = .systemBlue
            default: color = .systemRed
            }
            return Diagnostic(range: range, message: message, color: color)
        }
        editor.needsDisplay = true
        updatePointerInfo()
    }

    func drawDiagnostics(in dirtyRect: NSRect) {
        guard !diagnostics.isEmpty, let editor, let layout = editor.layoutManager, let container = editor.textContainer else {
            return
        }
        let origin = editor.textContainerOrigin
        let dirty = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y)
        let visibleGlyphs = layout.glyphRange(forBoundingRect: dirty, in: container)
        let visibleCharacters = layout.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)
        for diagnostic in diagnostics {
            let range = NSIntersectionRange(diagnostic.range, visibleCharacters)
            guard range.length > 0 else { continue }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            diagnostic.color.setStroke()
            layout.enumerateEnclosingRects(forGlyphRange: glyphs,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
                let baseline = origin.y + rect.maxY - 1.5
                let step = floor(max(0, dirty.minX - rect.minX) / 2)
                let left = origin.x + rect.minX + step * 2
                let right = origin.x + min(rect.maxX, dirty.maxX)
                guard left < right else { return }
                let path = NSBezierPath()
                path.lineJoinStyle = .round
                path.lineWidth = 1
                var x = left, crest = step.truncatingRemainder(dividingBy: 2) == 0
                var y = baseline + (crest ? 1 : -1)
                path.move(to: NSPoint(x: x, y: y))
                while x < right {
                    let width = min(2, right - x)
                    y += (crest ? -width : width)
                    x += width
                    path.line(to: NSPoint(x: x, y: y))
                    crest.toggle()
                }
                path.stroke()
            }
        }
    }

    private func anchor(_ editor: NSTextView, at offset: Int) -> NSRect? {
        guard let layout = editor.layoutManager, let container = editor.textContainer,
            let length = editor.textStorage?.length, (0...length).contains(offset) else { return nil }
        let origin = editor.textContainerOrigin
        if offset == length {
            layout.ensureLayout(for: container)
            if layout.extraLineFragmentTextContainer === container {
                let line = layout.extraLineFragmentUsedRect
                return NSRect(x: origin.x + line.minX, y: origin.y + line.minY, width: 1, height: line.height)
            }
        }
        guard length > 0 else { return nil }
        let glyph = layout.glyphIndexForCharacter(at: min(offset, length - 1))
        let glyphRect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let start = line.minX + layout.location(forGlyphAt: glyph).x
        let x = offset == length ? max(start, glyphRect.maxX) : start
        return NSRect(x: origin.x + x, y: origin.y + line.minY,
            width: offset == length ? 1 : max(1, glyphRect.width), height: line.height)
    }

    private func showInfo(_ message: String) {
        pointerMoved(to: nil)
        info?.isHidden = true
        showsManualInfo = presentInfo(message)
    }

    @discardableResult private func presentInfo(_ message: String, at offset: Int? = nil) -> Bool {
        guard let editor, let host, editor.window?.isKeyWindow == true,
            let position = anchor(editor, at: offset ?? editor.selectedRange().location),
            editor.visibleRect.intersects(position) else { return false }
        if info == nil, let surface = try? SurfaceCanvas(width: 1, height: 1) {
            let card = DocumentLanguageCard(surface: surface)
            card.isHidden = true
            host.addSubview(card)
            info = card
        }
        return info?.present(message, near: host.convert(position, from: editor),
            in: host.convert(editor.visibleRect, from: editor), passive: offset != nil) == true
    }

    private func showCompletions(_ result: Any, source: String, selection: NSRange) throws {
        guard let editor, let anchor = anchor(editor, at: selection.location), editor.visibleRect.intersects(anchor) else {
            return
        }
        let items = (result as? [Object]) ?? ((result as? Object)?["items"] as? [Object]) ?? []
        let supported = items.filter {
            $0["label"] is String && $0["insertTextFormat"] as? Int != 2
                && ($0["additionalTextEdits"] as? [Object] ?? []).isEmpty
        }
        guard !supported.isEmpty else { showInfo("No symbol completions at the caret."); return }
        let fallback = selection.length > 0 ? selection : editor.rangeForUserCompletion
        choices?.close()
        choices = try ChoicePopover(title: "Complete symbol", choices: supported.map {
            .init(title: $0["label"] as? String ?? "", detail: $0["detail"] as? String ?? "")
        }, tabSelects: true, searchable: true, choose: { [weak editor] index in
            guard let editor, editor.string == source, editor.selectedRange() == selection else { return }
            let item = supported[index], edit = item["textEdit"] as? Object
            let range = Self.range(edit?["range"] ?? edit?["replace"], in: source)
                ?? (fallback.location == NSNotFound ? selection : fallback)
            guard let value = edit?["newText"] as? String ?? item["insertText"] as? String ?? item["label"] as? String else { return }
            editor.insertText(value, replacementRange: range)
        }, dismissed: { [weak self] in self?.choices = nil })
        choices?.show(below: anchor, in: editor)
    }

    deinit {
        let server = server
        Task { @MainActor in await server.close() }
    }
}
