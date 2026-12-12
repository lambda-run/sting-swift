import AppKit
import Foundation
import Testing
import StingAppKit
import StingRender

struct SourceEditorSyntaxTests {
    @MainActor @Test func editorSyntaxUsesTemporaryUTF16RangesAcrossLinesAndEdits() throws {
        let source = "/* 👩🏽‍💻\r\ncomment */\tlet count = 42\r\n"
        let storage = NSTextStorage(string: source)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        func range(_ text: String) -> NSRange { (storage.string as NSString).range(of: text) }
        func ink(at index: Int) -> NSColor? {
            layout.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil)
                as? NSColor
        }

        let syntax = SourceSyntax(semanticTokens: [
            (range("comment */"), "comment"), (range("let"), "keyword"), (range("42"), "number")
        ])
        let endOfComment = range("comment */")
        let visible = NSRange(
            location: endOfComment.location + 1, length: storage.length - endOfComment.location - 1)
        var light = Appearance()
        light.theme = .light
        syntax.apply(in: visible, to: layout, appearance: light)
        #expect(ink(at: endOfComment.location) == nil)
        #expect(ink(at: visible.location) != nil)
        let keyword = try #require(ink(at: range("let").location))
        #expect(ink(at: range("count").location) == nil)
        #expect(ink(at: range("42").location) != nil)
        #expect(storage.string.utf16.elementsEqual(source.utf16))
        #expect(storage.attribute(.foregroundColor, at: range("let").location, effectiveRange: nil) == nil)

        storage.replaceCharacters(in: range("/*"), with: "//")
        let whole = NSRange(location: 0, length: storage.length)
        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: whole)
        SourceSyntax(semanticTokens: [(range("let"), "keyword")]).apply(in: whole, to: layout, appearance: Appearance())
        #expect(ink(at: range("comment").location) == nil)
        #expect(ink(at: range("let").location) != keyword)
    }

    @MainActor @Test func semanticSymbolsUseEditablePalette() throws {
        let source = "let Alias = make() // note"
        let settings = ##"{"theme":"light","syntaxColors":{"light":{"function":"#123456"}}}"##
        let appearance = try JSONDecoder().decode(Appearance.self, from: Data(settings.utf8))
        let storage = NSTextStorage(string: source)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let whole = NSRange(location: 0, length: storage.length)
        let symbol = (source as NSString).range(of: "Alias")
        SourceSyntax(semanticTokens: [(symbol, "method"), ((source as NSString).range(of: "// note"), "comment")]).apply(in: whole, to: layout, appearance: appearance)
        let expected = NSColor(srgbRed: 18.0 / 255, green: 52.0 / 255, blue: 86.0 / 255, alpha: 1)
        #expect(layout.temporaryAttribute(.foregroundColor, atCharacterIndex: symbol.location, effectiveRange: nil) as? NSColor == expected)
        #expect(layout.temporaryAttribute(.obliqueness, atCharacterIndex: storage.length - 1, effectiveRange: nil) != nil)
        let persisted = try JSONDecoder().decode(Appearance.self, from: JSONEncoder().encode(appearance))
        #expect(persisted == appearance)
        #expect(persisted.resolve(.source(.function), reduceTransparency: false) == .hex(0x123456))
        #expect(persisted.resolve(.source(.keyword), reduceTransparency: false) == .hex(0xa3228f))
    }

    @MainActor @Test func missingTokensLeaveSourceUnstyled() {
        let storage = NSTextStorage(string: "def example(): return 'text'")
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        SourceSyntax(semanticTokens: []).apply(
            in: NSRange(location: 0, length: storage.length), to: layout, appearance: Appearance())
        #expect(layout.temporaryAttributes(atCharacterIndex: 0, effectiveRange: nil).isEmpty)
    }
}
