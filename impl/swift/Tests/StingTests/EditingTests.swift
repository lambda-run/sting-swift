import Foundation
import Testing
import StingProtocol
import StingRuntime

struct EditingTests {
    @Test func previewSelectionAddressesTheSameTextInTheNativeBuffer() {
        let preview = "top\n😀 foo\nbar"
        let buffer = "top\r\n😀 foo\r\nbar" as NSString
        let range = (preview as NSString).range(of: "foo\nba")
        let end = DocumentTextPosition(text: preview, utf16Offset: NSMaxRange(range)).offset(in: buffer as String)
        let start = DocumentTextPosition(text: preview, utf16Offset: range.location).offset(in: buffer as String)
        #expect(buffer.substring(with: NSRange(location: start, length: end - start)) == "foo\r\nba")
    }

    @Test func deleteLogicalLinesAtTheVisibleCaret() throws {
        func deleting(_ text: String, _ offset: Int, _ count: Int = 1) throws -> String {
            let range = try #require(DocumentLineEdit.deletion(in: text, at: offset, count: count))
            return (text as NSString).replacingCharacters(in: range, with: "")
        }
        #expect(try deleting("first\n😀 middle\nlast", 8) == "first\nlast")
        #expect(try deleting("one\r\ntwo\r\nthree", 6, 2) == "one")
        #expect(try deleting("a\nb\n", 2) == "a\n")
        #expect(try deleting("a\r\n", 3) == "a")
        #expect(try deleting("last", 4) == "")
        #expect(DocumentLineEdit.deletion(in: "", at: 0, count: 1) == nil)
    }

    @Test func fileEditsAreSavedAndExternalChangesAreProtected() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("example.swift")
        try "let x = 1\n".write(to: file, atomically: true, encoding: .utf8)
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "example.swift", content: .artifact(path: file.path)))
        )
        let opened = try #require(await engine.openDocument(id))
        let saved = try await engine.saveDocument(opened, text: "let x = 2\n")
        #expect(try String(contentsOf: file, encoding: .utf8) == "let x = 2\n")
        try "external change".write(to: file, atomically: true, encoding: .utf8)
        await #expect(throws: WorkspaceError.self) {
            try await engine.saveDocument(saved, text: "overwrite")
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "external change")
    }
    @Test func notesAreEditableButMachinesAreNot() async throws {
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "Note", content: .note(body: "Original"))))
        let note = try #require(await engine.openDocument(id))
        _ = try await engine.saveDocument(note, text: "Updated note")
        #expect(await engine.snapshot().node(id)?.content.text == "Updated note")
        #expect(try await engine.openDocument(await engine.snapshot().localMachine!.id) == nil)
    }
    @Test func textFilesLargerThanOldLimitStillOpenAsDocuments() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: path) }
        let body = String(repeating: "x", count: 1_100_000)
        try body.write(to: path, atomically: true, encoding: .utf8)
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "large.txt", content: .artifact(path: path.path))))
        #expect(try await engine.openDocument(id)?.originalText.count == body.count)
    }

}
