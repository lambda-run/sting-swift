import Foundation
import Testing
import StingProtocol
import StingRender

struct LineNumberCaptureTests {
    @Test func multiDigitEntryWaitsUntilTheLastDigitSettles() {
        var capture = LineNumberCapture()
        capture.arm("1", at: 0)
        let beforeSecondDigit = capture.take(at: 0.6)
        #expect(beforeSecondDigit == nil)
        capture.arm("11", at: 0.6)
        let oldDeadline = capture.take(at: LineNumberCapture.delay)
        #expect(oldDeadline == nil && capture.digits == "11")
        let jump = capture.take(at: 0.6 + LineNumberCapture.delay)
        #expect(jump == 10 && !capture.isActive)
        let second = capture.take(at: 2)
        #expect(second == nil)
    }
    @Test func immediateCommitCancellationAndZeroAreExplicit() {
        var capture = LineNumberCapture()
        capture.arm("5", at: 10)
        let jump = capture.take(at: 10.1, immediately: true)
        #expect(jump == 4)
        capture.arm("28", at: 20)
        capture.cancel()
        let cancelled = capture.take(at: 30)
        #expect(cancelled == nil)
        capture.arm("0", at: 40)
        let zero = capture.take(at: 41)
        #expect(zero == nil && !capture.isActive)
        capture.arm("1234567", at: 50)
        #expect(!capture.isActive)
    }
    @Test func followingCommandsKeepCountsAndBackspaceEditsThePrefix() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        var keys = NormalKeyState(), capture = LineNumberCapture()
        _ = keys.consume("2", registry: registry)
        capture.arm(keys.digits, at: 0)
        _ = keys.consume("0", registry: registry)
        capture.arm(keys.digits, at: 0.6)
        capture.cancel() // A command arrived before expiry.
        let command = keys.consume("j", registry: registry)
        #expect(command?.id == .next && command?.count == 20)
        let abandoned = capture.take(at: 2)
        #expect(abandoned == nil)
        _ = keys.consume("2", registry: registry)
        _ = keys.consume("8", registry: registry)
        let removed = keys.removeCountDigit()
        #expect(removed && keys.digits == "2")
        capture.arm(keys.digits, at: 2)
        let revised = capture.take(at: 3)
        #expect(revised == 1)
        keys.reset()
        _ = keys.consume("3", registry: registry)
        let repeated = keys.consume(".", registry: registry)
        #expect(repeated?.id == .repeatLast && repeated?.count == 3)
        _ = keys.consume("5", registry: registry)
        let absolute = keys.consume("shift+g", registry: registry)
        #expect(absolute?.id == .lastRow && absolute?.count == 5)
    }
    @Test func experimentalSettingIsOptInSearchableAndPersists() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        let definition = try #require(registry[GeneralSettings.experimentalLineNumberMovement.id])
        var settings = try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8))
        #expect(!settings.experimentalLineNumberMovement)
        #expect(definition.matches("experimental") && definition.matches("debounce"))
        try definition.apply(.toggle, in: &settings)
        let restored = try JSONDecoder().decode(UserSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.experimentalLineNumberMovement)
        try definition.apply(.reset, in: &settings)
        #expect(!settings.experimentalLineNumberMovement)
    }
    @Test func sourceJumpsUseLogicalLinesDespiteWrappingAndUnicode() {
        let text = "😀 first\r\nsecond\nthird\n"
        #expect(LineNumberCapture.utf16Offset(in: text, line: 1) == 10)
        #expect(LineNumberCapture.utf16Offset(in: text, line: 2) == 17)
        #expect(LineNumberCapture.utf16Offset(in: text, line: 999) == text.utf16.count)
        #expect(LineNumberCapture.lineIndex(in: text, utf16Offset: 9) == 0)
        #expect(LineNumberCapture.lineIndex(in: text, utf16Offset: 10) == 1)
        #expect(LineNumberCapture.lineIndex(in: "one\ntwo", utf16Offset: 7) == 1)
        let layout = SourcePreviewLayout(String(repeating: "long ", count: 40) + "\nsecond\nthird", path: "a.txt", width: 160)
        let row = layout.rows.firstIndex { $0.line == 2 }!
        #expect(row > 1)
        #expect(layout.scrollOffset(forLine: 1, height: 20) == Double(row) * 20 + 12)
    }

    @Test func visibleSourceCursorMovesEvenWhenTheFileFitsWithoutScrolling() throws {
        let source = (1...40).map { "line \($0)" }.joined(separator: "\n")
        let viewport = Rect(0, 0, 500, 1000)
        let jump = try #require(UISourcePreview.moveLine(
            in: source, path: "example.hpp", viewport: viewport, truncated: false,
            lineNumbers: .relative, currentLine: nil, scroll: 0, to: 10))
        #expect(jump.line == 10 && jump.scroll == 0)
        let motion = try #require(UISourcePreview.moveLine(
            in: source, path: "example.hpp", viewport: viewport, truncated: false,
            lineNumbers: .relative, currentLine: jump.line, scroll: jump.scroll, by: 20))
        #expect(motion.line == 30 && motion.scroll == 0)

        let node = ResourceNode(
            id: "source", title: "example.hpp",
            content: .textFile(path: "example.hpp", body: source))
        let pane = Pane(id: "source-pane", resourceID: node.id)
        var state = CanvasState()
        state.sidebar = false
        state.panes = .leaf(pane)
        state.activePane = pane.id
        state.editorLineNumbers = .relative
        state.sourceLines[try #require(pane.activeTabID)] = motion.line
        let list = WorkspaceLayout().draw(
            snapshot: .init(nodes: [node]), state: state, width: viewport.width,
            height: viewport.height, frames: [:])
        let activeLabels = list.commands.compactMap { command -> String? in
            if case .rightText(_, let label, _, .accent, _) = command { return label }
            return nil
        }
        #expect(activeLabels == ["31"])
    }
}
