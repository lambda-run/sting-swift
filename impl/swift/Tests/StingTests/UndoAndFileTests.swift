import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingRender

struct UndoAndFileTests {
    @Test func ddIsRemappableAndUsesNormalModeOnly() throws {
        let registry = try CommandRegistry(definitions: CommandRegistry.catalog)
        var keys = NormalKeyState()
        #expect(keys.consume("d", registry: registry) == nil)
        #expect(keys.consume("d", registry: registry)?.id == .removeLine)
        #expect(registry.resolve("d d", scope: .global) == nil)
        #expect(!CommandFocusPolicy.allows(.removeLine, in: .document))
    }
    @Test func nativeTrashAndUndoRestoreTheActualFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("trash-test.txt")
        try Data("Preserved".utf8).write(to: path)
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "Test", content: .artifact(path: path.path))))
        _ = try await engine.send(.remove(id: id))
        #expect(!FileManager.default.fileExists(atPath: path.path))
        #expect(await engine.snapshot().node(id) == nil)
        _ = try await engine.send(.undo)
        #expect(try String(contentsOf: path, encoding: .utf8) == "Preserved")
        #expect(await engine.snapshot().node(id) != nil)
    }
    @Test func undoRenamesMovesAndCreatesWithoutReplacingOtherResources() async throws {
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "Original", content: .note(body: "Body"))))
        _ = try await engine.send(.rename(id: id, title: "Renamed"))
        _ = try await engine.send(.move(id: id, parentID: await engine.snapshot().localMachine!.id))
        _ = try await engine.send(.undo)
        #expect(await engine.snapshot().node(id)?.parentID == nil)
        _ = try await engine.send(.undo)
        #expect(await engine.snapshot().node(id)?.title == "Original")
        _ = try await engine.send(.undo)
        #expect(await engine.snapshot().node(id) == nil)
        #expect(await engine.snapshot().localMachine != nil)
    }
    @Test func utf16EditingPreservesEncodingAndCanBeUndone() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString + ".txt")
        defer { try? FileManager.default.removeItem(at: path) }
        let original = TextEncoding.utf16LE.encode("Hello λ")
        try original.write(to: path)
        let engine = try WorkspaceEngine()
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "UTF16", content: .artifact(path: path.path))))
        let doc = try #require(await engine.openDocument(id))
        #expect(doc.originalText == "Hello λ" && doc.encoding == .utf16LE)
        _ = try await engine.saveDocument(doc, text: "Updated λ")
        #expect(TextEncoding.decode(try Data(contentsOf: path))?.0 == "Updated λ")
        _ = try await engine.send(.undo)
        #expect(try Data(contentsOf: path) == original)
    }
    @Test func binaryWireReadEditAndUndoProtectExternalChanges() async throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString + ".bin")
        defer { try? FileManager.default.removeItem(at: path) }
        let original = Data([0, 1, 2, 255])
        try original.write(to: path)
        let engine = try WorkspaceEngine(), session = DaemonSession(engine: engine)
        let id = try #require(
            await engine.send(
                .create(parentID: nil, title: "Bytes", content: .artifact(path: path.path))))
        #expect(try await engine.openDocument(id) == nil)
        let reply = await session.handle(WireRequest(id: "read", operation: .openBinary(id: id)))
        let doc = try #require(reply.binary)
        #expect(doc.bytes == original && doc.isComplete)
        _ = try await engine.saveBinary(doc, data: Data([3, 1, 2, 255]))
        _ = try await engine.send(.undo)
        #expect(try Data(contentsOf: path) == original)
        try Data([4, 1, 2, 255]).write(to: path)
        await #expect(throws: WorkspaceError.self) {
            try await engine.saveBinary(doc, data: original)
        }
    }
    @Test func chartIsExplicitAndTokenChartControlIsGone() throws {
        let json = Data(
            #"{"title":"Latency","xLabel":"seconds","yLabel":"ms","series":[{"name":"worker","style":"line","points":[{"x":0,"y":12},{"x":1,"y":8}]}]}"#
                .utf8)
        let plot = try JSONDecoder().decode(Plot.self, from: json)
        try plot.validate()
        var list = DisplayList(width: 800, height: 400)
        plot.draw(in: Rect(0, 0, 800, 400), into: &list)
        #expect(!list.commands.isEmpty)
        let layout = WorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(), state: CanvasState(), width: 1200, height: 800,
            frames: [:])
        #expect(!layout.hits.contains(where: { $0.action.rawValue == "chart" }))
    }
    @Test func permissionErrorsKeepTheirTypeAcrossTheWire() throws {
        let error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        #expect(WorkspaceError.isFileAccessDenied(error))
        let posix = NSError(domain: NSPOSIXErrorDomain, code: Int(POSIXErrorCode.EACCES.rawValue))
        let wrapped = NSError(
            domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
            userInfo: [NSUnderlyingErrorKey: posix])
        #expect(WorkspaceError.isFileAccessDenied(wrapped))
        #expect(
            !WorkspaceError.isFileAccessDenied(
                NSError(domain: NSPOSIXErrorDomain, code: Int(POSIXErrorCode.ENOSPC.rawValue))))
        let reply = WireReply(id: "save", error: "Access denied", errorCode: .fileAccessDenied)
        #expect(
            try WireCodec.decoder().decode(WireReply.self, from: WireCodec.encoder().encode(reply))
                .errorCode == .fileAccessDenied)
    }
    @Test func selectedFolderBookmarkReachesTheDaemon() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bookmark = try folder.bookmarkData(
            options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let engine = try WorkspaceEngine()
        let reply = await DaemonSession(engine: engine).handle(
            WireRequest(id: "grant", operation: .grantFileAccess(bookmark: bookmark)))
        #expect(reply.error == nil)
        await engine.shutdown()
    }

}
