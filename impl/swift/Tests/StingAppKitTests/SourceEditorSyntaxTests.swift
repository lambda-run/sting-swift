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

        let syntax = SourceEditorSyntax(source, path: "test.swift")
        let endOfComment = range("comment */")
        let visible = NSRange(
            location: endOfComment.location + 1, length: storage.length - endOfComment.location - 1)
        syntax.apply(in: visible, to: layout, theme: .light)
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
        SourceEditorSyntax(storage.string, path: "test.swift").apply(in: whole, to: layout, theme: .sting)
        #expect(ink(at: range("comment").location) == nil)
        #expect(ink(at: range("let").location) != keyword)
    }

    @MainActor @Test func editorSyntaxRecognizesPythonAndLeavesPlainTextUnstyled() {
        let source = "def example():\n    return 'text' # comment"
        for (path, highlighted) in [("entropy.py", true), ("notes.txt", false)] {
            let storage = NSTextStorage(string: source)
            let layout = NSLayoutManager()
            storage.addLayoutManager(layout)
            SourceEditorSyntax(source, path: path).apply(
                in: NSRange(location: 0, length: storage.length), to: layout, theme: .light)
            for token in ["def", "'text'", "# comment"] {
                let index = (source as NSString).range(of: token).location
                let color = layout.temporaryAttribute(
                    .foregroundColor, atCharacterIndex: index, effectiveRange: nil)
                #expect((color != nil) == highlighted)
            }
        }
    }
}
