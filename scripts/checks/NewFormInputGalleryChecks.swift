import StingAppKit
import AppKit
import StingRender
import OneShotUICatalogSupport

@MainActor private final class DelayedFileReads {
    var pending: [CheckedContinuation<Int, Error>] = []
    var reader: NativeFileInput.Reader {
        { [self] _, _, _ in
            try await withCheckedThrowingContinuation { continuation in
                Task { @MainActor in self.pending.append(continuation) }
            }
        }
    }
}

@MainActor enum NewFormInputGalleryChecks {
    static func run(_ controller: UILibraryWindow) async throws {
        func frame() -> DisplayList {
            var list = DisplayList(width: 920, height: 780)
            controller.render(&list, width: 920, height: 780)
            return list
        }
        func hit(_ action: HitAction) -> HitRegion { frame().hits.first { $0.action == action }! }
        func wait(line: Int = #line, _ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            preconditionFailure("New native input fixture timed out at line \(line)")
        }
        controller.handle(HitRegion(Rect(0, 0, 1, 1), .apply, "library.inputs"))
        _ = frame()
        let secure = controller.surface.subviews.compactMap { $0 as? NSSecureTextField }.first!
        let secret = secure.delegate as! NativeSecretInput
        secret.value = "Éclair👩🏽‍💻２!"
        secret.changed?(secret.value)
        secret.focus()
        (secure.currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: 2, length: 3))
        controller.handle(hit(.toggleSecret))
        precondition(secret.revealed && !secret.visible.isHidden && secure.isHidden)
        controller.surface.draw()
        let revealedChildren = controller.surface.accessibilityChildren() ?? []
        precondition(
            revealedChildren.contains { ($0 as AnyObject) === secret.visible }
                && !revealedChildren.contains { ($0 as AnyObject) === secure })
        precondition(
            (secret.visible.currentEditor() as? NSTextView)?.selectedRange()
                == NSRange(location: 2, length: 3))
        let textView = secret.visible.currentEditor() as! NSTextView
        textView.insertText("XY", replacementRange: NSRange(location: 2, length: 3))
        precondition(secret.value == secret.visible.stringValue && secret.value.contains("XY"))
        let selection = textView.selectedRange()
        controller.handle(hit(.toggleSecret))
        precondition(
            !secret.revealed && secret.visible.stringValue.isEmpty
                && !secret.visible.isAccessibilityElement())
        precondition((secure.currentEditor() as? NSTextView)?.selectedRange() == selection)
        precondition(
            secret.control(
                secure, textView: secure.currentEditor() as! NSTextView,
                doCommandBy: #selector(NSResponder.insertTab(_:))))

        let field = controller.surface.subviews.compactMap { $0 as? NSTextField }.first {
            $0.accessibilityLabel() == "Hex colour"
        }!
        let color = field.delegate as! NativeSearchInput
        color.focus()
        color.text = "#ABC"
        color.changed?(color.text)
        precondition(frame().hits.contains { $0.value == "Selected colour: #AABBCC" })
        color.text = "#12oops"
        color.changed?(color.text)
        precondition(frame().hits.contains { $0.value == "Enter a 3- or 6-digit hex colour." })
        precondition(
            color.command?(#selector(NSResponder.cancelOperation(_:))) == true
                && color.text == "#AABBCC")
        controller.handle(
            frame().hits.first { $0.action == .colorSwatch && $0.value == "#16A34A" }!)
        precondition(color.text == "#16A34A")
        let hue = frame().hits.first { $0.keyboardID == "slider:input.hue" }!
        let point = CGPoint(x: hue.rect.x + hue.rect.width, y: hue.rect.y + 20)
        precondition(controller.surface.pointerAction?(point) == true)
        controller.surface.pointerEnded?(point)
        precondition(
            frame().hits.first { $0.keyboardID == "slider:input.hue" }!.slider!.value == 360)
        controller.handle(hit(.toggleSecret))
        precondition(secret.revealed)
        controller.scroll(-100_000)
        _ = frame()
        precondition(
            secret.visible.stringValue.isEmpty && secret.secure.isHidden && !secret.revealed)
        controller.surface.draw()
        let hiddenChildren = controller.surface.accessibilityChildren() ?? []
        precondition(
            !hiddenChildren.contains {
                ($0 as AnyObject) === secure || ($0 as AnyObject) === secret.visible
            }, "Hidden native editors must not remain in the surface accessibility tree")
        controller.scroll(UILibrary.card(36, width: 920).y - UILibrary.contentTop + 8)
        _ = frame()

        // All file tests use owned temporary files and a private pasteboard.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "sting-file-input-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("notes.txt"),
            second = directory.appendingPathComponent("second.txt")
        try Data(repeating: 65, count: 131_080).write(to: url)
        try Data("test".utf8).write(to: second)
        let bytes = try await NativeFileInput.read(url, limit: 200_000, progress: { _ in })
        precondition(bytes == 131_080)
        do {
            _ = try await NativeFileInput.read(url, limit: 10, progress: { _ in })
            preconditionFailure("Oversize files must fail")
        } catch {}
        do {
            _ = try await NativeFileInput.read(directory, limit: 200_000, progress: { _ in })
            preconditionFailure("Directories must fail")
        } catch {}
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.writeObjects([url as NSURL])
        precondition(FileDropTarget.urls(in: pasteboard) == [url])
        let host = NSView(), gate = DelayedFileReads(),
            files = NativeFileInput(in: host, reader: gate.reader)
        files.place(in: Rect(0, 0, 300, 64), hidden: false)
        files.chooseFiles = { [url] }
        files.browse()
        try await wait { gate.pending.count == 1 }
        let old = files.state.items[0].id
        files.remove(old)
        gate.pending[0].resume(returning: 5)
        try await Task.sleep(for: .milliseconds(30))
        precondition(files.state.items.isEmpty)
        files.accept([url, second, url, directory])
        precondition(files.state.items.count == 2 && files.state.message != nil)
        try await wait { gate.pending.count == 3 }
        let retry = files.state.items[0].id
        files.cancel()
        precondition(!files.state.reading)
        files.retry(retry)
        try await wait { gate.pending.count == 4 }
        gate.pending[1].resume(returning: 8)
        gate.pending[2].resume(returning: 9)
        try await Task.sleep(for: .milliseconds(30))
        precondition(files.state.reading, "Late cancelled requests must not finish a retry")
        gate.pending[3].resume(returning: 10)
        try await wait { files.state.items.first?.phase == .ready(10) }
        files.reset()
        precondition(files.state.items.isEmpty)
        let liveDrop = controller.surface.subviews.compactMap { $0 as? FileDropTarget }.first!
        liveDrop.dropped?([second])
        try await wait { frame().hits.contains { $0.value.contains("second.txt. Ready") } }
        controller.scroll(-100_000)
        controller.scroll(UILibrary.navigationScrollTarget(37, width: 920, height: 780))
        _ = frame()
        try await wait { frame().hits.contains { $0.value == "3 documents loaded" } }
        controller.handle(frame().hits.first { $0.value == "skeleton.reload" }!)
        precondition(frame().hits.contains { $0.value == "Loading documents" })
        controller.close()
        try await Task.sleep(for: .milliseconds(1000))
        precondition(
            frame().hits.contains { $0.value == "Loading documents" },
            "Close-time native focus callbacks must not restart loading")
        controller.showWindow(nil)
        precondition(secret.value.isEmpty && secret.visible.stringValue.isEmpty)
        try await wait { frame().hits.contains { $0.value == "3 documents loaded" } }
        print(
            "New input checks passed: secure native reveal/edit/caret, hidden plaintext cleanup, hex validation, swatches/hue drag, local read limits, private file drops, stale/cancelled retries, finite skeleton and close/reset"
        )
    }
}
