import Foundation
import Testing
import StingProtocol
import StingRender

struct RegisteredShortcutsTests {
    @Test func sourceBindingsAreRemappableAndKeepWorkspaceScopes() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        let find = try #require(registry.resolve("/", scope: .source))
        let repeatFind = try #require(registry.resolve("n", scope: .source))
        #expect(find != registry.resolve("/", scope: .normal))
        #expect(repeatFind != .notifications)
        #expect(registry.resolve("n", scope: .normal) == .notifications)
        #expect(registry.resolve("n", scope: .confirmation) == .confirmNo)
        #expect(registry.resolve("shift+v", scope: .normal) == .visualRows)
        #expect(registry.resolve("ctrl+w h", scope: .source)?.rawValue == NavigationShortcut.paneLeft.rawValue)
        #expect(registry.resolve("ctrl+^", scope: .normal)?.rawValue == NavigationShortcut.alternateBuffer.rawValue)
        #expect(registry.resolve("ctrl+o", scope: .normal) == nil)
        let remapped = try registry.applying(.init(bindings: [find.rawValue: "alt+f"]))
        #expect(remapped.resolve("alt+f", scope: .source) == find)
        #expect(remapped.resolve("/", scope: .source) == registry.resolve("/", scope: .normal))
        #expect(remapped.resolve("/", scope: .normal) == registry.resolve("/", scope: .normal))
    }

    @Test func countedWordMotionsAndOperatorsShareNormalKeyParsing() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        var input = NormalKeyState()
        func keys(_ chords: String, scope: CommandScope = .source) -> (CommandID?, Int) {
            var result: (CommandID?, Int) = (nil, 0)
            for chord in chords.split(separator: " ") {
                if let match = input.consume(String(chord), registry: registry, scope: scope) {
                    result = (match.id, match.count)
                }
            }
            return result
        }
        #expect(keys("0").0?.rawValue == "source.motion.lineStart")
        let ten = keys("1 0 w")
        #expect(ten.0?.rawValue == "source.motion.nextWord" && ten.1 == 10)
        let six = keys("2 d 3 w")
        #expect(six.0?.rawValue == "source.edit.delete.nextWord" && six.1 == 6)
        #expect(keys("d 3 0 w").1 == 30)
        #expect(keys("d 0").0?.rawValue == "source.edit.delete.lineStart")
        #expect(keys("c i w").0?.rawValue == "source.edit.change.insideWord")
        #expect(keys("y i w").0?.rawValue == "source.edit.yank.insideWord")
        #expect(keys("d d").0 == .removeLine)
        #expect(keys("d", scope: .sourceVisual).0?.rawValue == "source.visual.delete")
        #expect(keys("1 0 j", scope: .normal).1 == 10)
    }

    @Test func configuredDigitChordsWorkInSourceMode() throws {
        let base = try CommandRegistry(definitions: CommandRegistry.catalog)
        let id = try #require(base.resolve("/", scope: .source))
        let registry = try base.applying(.init(bindings: [id.rawValue: "ctrl+w 2 f"]))
        var input = NormalKeyState()
        #expect(input.consume("ctrl+w", registry: registry, scope: .source) == nil)
        #expect(input.consume("2", registry: registry, scope: .source) == nil)
        #expect(input.consume("f", registry: registry, scope: .source)?.id == id)
    }

    @Test func wordRangesRespectPunctuationNewlinesAndComposedCharacters() {
        let text = "  one.two three\n  four 👩🏽‍💻x"
        let model = SourceTextNavigation(text)
        func contents(_ range: NSRange) -> String { (text as NSString).substring(with: range) }
        #expect(model.offset(for: .firstNonblank, from: 0) == 2)
        #expect(model.offset(for: .nextWord, from: 2) == 5)
        #expect(model.offset(for: .nextWORD, from: 2) == 10)
        #expect(model.offset(for: .previousWord, from: 10) == 6)
        #expect(model.offset(for: .lineEnd, from: 2) == 14)
        #expect(contents(model.editRange(.motion(.nextWord), operation: .delete, from: 2, count: 3)) == "one.two ")
        #expect(contents(model.editRange(.motion(.nextWord), operation: .change, from: 2, count: 1)) == "one")
        #expect(contents(model.editRange(.motion(.nextWord), operation: .delete, from: 10, count: 1)) == "three")
        #expect(contents(model.editRange(.insideWord, operation: .yank, from: 7, count: 1)) == "two")
        #expect(model.selection(.character, anchor: 23, focus: 23).map(contents) == ["👩🏽‍💻"])
        #expect(model.selection(.block, anchor: 2, focus: 19).map(contents) == ["on", "fo"])
        #expect(model.selection(.line, anchor: 3, focus: 19).map(contents) == [text])
        let shortLine = SourceTextNavigation("start\nx\nfinish")
        #expect(shortLine.selection(.block, anchor: 3, focus: 7, focusColumn: 3) == [NSRange(location: 3, length: 1)])
    }

    @Test func sourceSearchWrapsInBothDirectionsAndAcceptsCounts() {
        let model = SourceTextNavigation("word\nother word\nword")
        #expect(model.match("word", from: 0)?.location == 11)
        #expect(model.match("word", from: 0, count: 2)?.location == 16)
        #expect(model.match("word", from: 16)?.location == 0)
        #expect(model.match("word", from: 0, backward: true)?.location == 16)
        #expect(model.match("Word", from: 0) == nil)
    }

    @Test func halfPageMovesThePreviewViewportAsWellAsTheCaret() throws {
        let source = (1...80).map { "line \($0)" }.joined(separator: "\n")
        let viewport = Rect(0, 0, 640, 240)
        let down = try #require(UISourcePreview.moveLine(in: source, path: nil, viewport: viewport,
            truncated: false, lineNumbers: .absolute, currentLine: 0, scroll: 0, halfPages: 1))
        #expect(down.line > 0 && down.scroll > 0)
        let up = try #require(UISourcePreview.moveLine(in: source, path: nil, viewport: viewport,
            truncated: false, lineNumbers: .absolute, currentLine: down.line, scroll: down.scroll, halfPages: -1))
        #expect(up.line == 0 && up.scroll == 0)
    }

    @Test func paneZoomAndAlternateTabKeepTheUnderlyingLayout() throws {
        var state = CanvasState()
        var left = Pane(id: "left", resourceID: "a")
        left.open("b")
        let originalAlternate = try #require(left.alternateTabID)
        let originalActive = try #require(left.activeTabID)
        left.activateTab(originalAlternate)
        #expect(left.alternateTabID == originalActive)
        let decoded = try JSONDecoder().decode(Pane.self, from: JSONEncoder().encode(left))
        #expect(decoded.alternateTabID == originalActive)
        let right = Pane(id: "right", resourceID: "c")
        state.panes = .split(.horizontal, 0.4, .leaf(left), .leaf(right))
        let tree = state.panes
        let frame = Rect(0, 0, 900, 500)
        state.activePane = left.id
        #expect(tree.neighbor(of: left.id, toward: .right, in: frame) == right.id)
        state.togglePaneZoom()
        #expect(state.paneFrames(in: frame) == [left.id: frame])
        #expect(state.panes == tree)
        state.activePane = right.id
        #expect(state.paneFrames(in: frame) == tree.frames(in: frame))
        #expect(state.paneFocusHistory.first == left.id)
    }
}
