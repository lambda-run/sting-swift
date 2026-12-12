import Foundation
import Testing
import StingProtocol
import StingRuntime
import StingRender

struct UndoAndFileTests {
    @Test func folderTabUndoesTheBatchInsteadOfTheFolderCreation() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("source")
        let destination = root.appendingPathComponent("destination")
        try manager.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        let names = ["a.txt", "b.txt"]
        for name in names { try Data(name.utf8).write(to: source.appendingPathComponent(name)) }
        let engine = try WorkspaceEngine()
        let from = try #require(try await engine.send(.create(
            parentID: nil, title: "From", content: .directory(path: source.path))))
        let to = try #require(try await engine.send(.create(
            parentID: nil, title: "To", content: .project(path: destination.path))))
        try await engine.discover(from)
        let files = await engine.snapshot().children(of: from).map(\.id)
        try #require(files.count == 2)
        try await engine.send(.transferFiles(.init(source: .resources(files), folderID: to, copy: false)))
        try await engine.discover(to)
        let index = WorkspaceIndex(await engine.snapshot())
        let state = CanvasState()
        let target = try #require(state.undoTarget(in: Pane(resourceID: to), index: index))
        #expect(target == .workspace)
        #expect(state.undoTarget(in: Pane(resourceID: from), index: index) == .workspace)
        #expect(state.undoTarget(in: Pane(content: .tree), index: index) == .workspace)
        #expect(state.undoTarget(in: Pane(resourceID: files[0]), index: index) == .resource(files[0]))
        #expect(state.undoTarget(in: Pane(content: .inspector), index: index) == nil)
        let conflict = source.appendingPathComponent(names[1])
        try Data("new".utf8).write(to: conflict)
        await #expect(throws: WorkspaceError.self) { try await engine.send(target.command) }
        #expect(try String(contentsOf: conflict, encoding: .utf8) == "new")
        #expect(names.allSatisfy { manager.fileExists(atPath: destination.appendingPathComponent($0).path) })
        try manager.removeItem(at: conflict)
        try await engine.send(target.command)
        let restored = await engine.snapshot()
        #expect(restored.node(to) != nil)
        #expect(files.allSatisfy { restored.node($0)?.parentID == from })
        for name in names {
            #expect(try String(contentsOf: source.appendingPathComponent(name), encoding: .utf8) == name)
            #expect(!manager.fileExists(atPath: destination.appendingPathComponent(name).path))
        }
        await engine.shutdown()
    }

    @Test func undoSaveThenUndoMoveTracksAtomicFileReplacement() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("destination")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let file = root.appendingPathComponent("a.txt")
        try Data("old".utf8).write(to: file)
        let engine = try WorkspaceEngine()
        let id = try #require(try await engine.send(.create(
            parentID: nil, title: "File", content: .artifact(path: file.path))))
        let to = try #require(try await engine.send(.create(
            parentID: nil, title: "Folder", content: .directory(path: folder.path))))
        try await engine.send(.transferFiles(.init(source: .resources([id]), folderID: to, copy: false)))
        let document = try #require(try await engine.openDocument(id))
        _ = try await engine.saveDocument(document, text: "edited")
        let binary = try await engine.openBinary(id)
        _ = try await engine.saveBinary(binary, data: Data("EDITED".utf8))
        try await engine.send(.undo)
        try await engine.send(.undo)
        try await engine.send(.undo)
        #expect(try String(contentsOf: file, encoding: .utf8) == "old")
        #expect(await engine.snapshot().node(id)?.parentID == nil)
        await engine.shutdown()
    }

    @Test func savingAnExternalReplacementDoesNotAuthorizeUndoingTheOldMove() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("destination")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let file = root.appendingPathComponent("a.txt")
        let moved = folder.appendingPathComponent("a.txt")
        try Data("original".utf8).write(to: file)
        let engine = try WorkspaceEngine()
        let id = try #require(try await engine.send(.create(
            parentID: nil, title: "File", content: .artifact(path: file.path))))
        let to = try #require(try await engine.send(.create(
            parentID: nil, title: "Folder", content: .directory(path: folder.path))))
        try await engine.send(.transferFiles(.init(source: .resources([id]), folderID: to, copy: false)))
        try manager.moveItem(at: moved, to: root.appendingPathComponent("elsewhere.txt"))
        try Data("replacement".utf8).write(to: moved)
        let document = try #require(try await engine.openDocument(id))
        _ = try await engine.saveDocument(document, text: "edited")
        try await engine.send(.undo)
        await #expect(throws: WorkspaceError.self) { try await engine.send(.undo) }
        #expect(try String(contentsOf: moved, encoding: .utf8) == "replacement")
        #expect(!manager.fileExists(atPath: file.path))
        await engine.shutdown()
    }

    @Test func unchangedRenameAndMoveDoNotConsumeUndo() async throws {
        let engine = try WorkspaceEngine()
        let id = try #require(try await engine.send(.create(parentID: nil, title: "A", content: .note(body: ""))))
        try await engine.send(.rename(id: id, title: "B"))
        try await engine.send(.move(id: id, parentID: nil))
        try await engine.send(.moveMany(ids: [id], parentID: nil))
        try await engine.send(.rename(id: id, title: " B "))
        try await engine.send(.undo)
        #expect(await engine.snapshot().node(id)?.title == "A")
        await engine.shutdown()
    }

    @Test func undoAndRedoAMoveAcrossTwoRestarts() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("destination")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let workspace = root.appendingPathComponent("workspace.json")
        let file = root.appendingPathComponent("a.txt")
        try Data("saved".utf8).write(to: file)
        let engine = try WorkspaceEngine(file: workspace)
        let id = try #require(try await engine.send(.create(
            parentID: nil, title: "File", content: .artifact(path: file.path))))
        let to = try #require(try await engine.send(.create(
            parentID: nil, title: "Folder", content: .directory(path: folder.path))))
        try await engine.send(.transferFiles(.init(source: .resources([id]), folderID: to, copy: false)))
        await engine.shutdown()
        let reopened = try WorkspaceEngine(file: workspace)
        #expect(await reopened.snapshot().node(id)?.parentID == to)
        try await reopened.send(.undo)
        #expect(try String(contentsOf: file, encoding: .utf8) == "saved")
        await reopened.shutdown()
        let third = try WorkspaceEngine(file: workspace)
        try await third.send(.redo)
        #expect(await third.snapshot().node(id)?.parentID == to)
        #expect(try String(contentsOf: folder.appendingPathComponent("a.txt"), encoding: .utf8) == "saved")
        #expect(!manager.fileExists(atPath: file.path))
        await third.shutdown()
    }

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
    @Test func fileDropMovesTheFileKeepsItsIdentityAndCanUndo() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sourceFolder = root.appendingPathComponent("source")
        let destinationFolder = root.appendingPathComponent("destination")
        try manager.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let source = sourceFolder.appendingPathComponent("sample.txt")
        let destination = destinationFolder.appendingPathComponent(source.lastPathComponent)
        try Data("original".utf8).write(to: source)
        let engine = try WorkspaceEngine()
        let from = try #require(try await engine.send(
            .create(parentID: nil, title: "Source", content: .directory(path: sourceFolder.path))))
        let to = try #require(try await engine.send(
            .create(parentID: nil, title: "Destination", content: .directory(path: destinationFolder.path))))
        try await engine.discover(from)
        let file = try #require(await engine.snapshot().children(of: from).first)
        let note = try #require(try await engine.send(
            .create(parentID: file.id, title: "About this file", content: .note(body: "Keep me"))))
        let move = LocalFileDrop(source: .resources([file.id]), folderID: to, copy: false)

        #expect(try await engine.send(.transferFiles(move)) == file.id)
        #expect(!manager.fileExists(atPath: source.path))
        #expect(try String(contentsOf: destination, encoding: .utf8) == "original")
        #expect(await engine.snapshot().node(file.id)?.parentID == to)
        try await engine.discover(to)
        #expect(await engine.snapshot().children(of: to).map(\.id) == [file.id])
        #expect(await engine.snapshot().node(note)?.parentID == file.id)

        try Data("replacement".utf8).write(to: source)
        try await engine.discover(from)
        let recreated = try #require(await engine.snapshot().children(of: from).first)
        #expect(recreated.id != file.id)
        await #expect(throws: WorkspaceError.self) { try await engine.send(.undo) }
        #expect(try String(contentsOf: source, encoding: .utf8) == "replacement")
        try manager.removeItem(at: source)
        try await engine.discover(from)
        #expect(try await engine.send(.undo) == file.id)
        #expect(try String(contentsOf: source, encoding: .utf8) == "original")
        #expect(!manager.fileExists(atPath: destination.path))
        #expect(await engine.snapshot().node(file.id)?.parentID == from)
        await engine.shutdown()
    }

    @Test func externalDropCopiesAndPreservesTheWholeBatchOnNameCollision() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("destination")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let a = root.appendingPathComponent("a.txt"), b = root.appendingPathComponent("b.txt")
        let copyA = directory.appendingPathComponent(a.lastPathComponent)
        let copyB = directory.appendingPathComponent(b.lastPathComponent)
        try Data("first".utf8).write(to: a)
        try Data("second".utf8).write(to: b)
        try Data("existing".utf8).write(to: copyB)
        let engine = try WorkspaceEngine()
        let to = try #require(try await engine.send(
            .create(parentID: nil, title: "Destination", content: .directory(path: directory.path))))
        let drop = LocalFileDrop(source: .files([a.path, b.path]), folderID: to, copy: true)

        await #expect(throws: WorkspaceError.self) { try await engine.send(.transferFiles(drop)) }
        #expect(!manager.fileExists(atPath: copyA.path))
        #expect(try String(contentsOf: copyB, encoding: .utf8) == "existing")

        try manager.removeItem(at: copyB)
        _ = try await engine.send(.transferFiles(drop))
        #expect(try String(contentsOf: copyA, encoding: .utf8) == "first")
        #expect(try String(contentsOf: copyB, encoding: .utf8) == "second")
        _ = try await engine.send(.undo)
        #expect(!manager.fileExists(atPath: copyA.path))
        #expect(!manager.fileExists(atPath: copyB.path))
        #expect(try String(contentsOf: a, encoding: .utf8) == "first")
        #expect(try String(contentsOf: b, encoding: .utf8) == "second")
        await engine.shutdown()
    }
    @Test func resourceUndoSkipsNewerChangesToAnotherResource() async throws {
        let engine = try WorkspaceEngine()
        let first = try #require(await engine.send(.create(parentID: nil, title: "First", content: .note(body: "A"))))
        let second = try #require(await engine.send(.create(parentID: nil, title: "Second", content: .note(body: "B"))))
        let unedited = try #require(await engine.snapshot().localMachine?.id)
        _ = try await engine.send(.rename(id: first, title: "First edited"))
        _ = try await engine.send(.rename(id: second, title: "Second edited"))

        let session = DaemonSession(engine: engine)
        let request = WireRequest(id: "undo", command: .undoResource(id: first))
        let decoded = try WireCodec.decoder().decode(
            WireRequest.self, from: WireCodec.encoder().encode(request))
        let result = await session.handle(decoded)
        #expect(result.error == nil)
        #expect(await engine.snapshot().node(first)?.title == "First")
        #expect(await engine.snapshot().node(second)?.title == "Second edited")

        await #expect(throws: WorkspaceError.self) { try await engine.send(.undoResource(id: unedited)) }
        #expect(await engine.snapshot().node(second)?.title == "Second edited")
        _ = try await engine.send(.undo)
        #expect(await engine.snapshot().node(second)?.title == "Second")
    }
    @Test func resourceUndoCannotRevertAnOlderGroupedMoveOverANewerMove() async throws {
        let engine = try WorkspaceEngine()
        let first = try #require(await engine.send(.create(parentID: nil, title: "First", content: .note(body: "A"))))
        let second = try #require(await engine.send(.create(parentID: nil, title: "Second", content: .note(body: "B"))))
        let machine = try #require(await engine.snapshot().localMachine?.id)
        _ = try await engine.send(.moveMany(ids: [first, second], parentID: machine))
        _ = try await engine.send(.move(id: second, parentID: nil))

        await #expect(throws: WorkspaceError.self) { try await engine.send(.undoResource(id: first)) }
        #expect(await engine.snapshot().node(first)?.parentID == machine)
        #expect(await engine.snapshot().node(second)?.parentID == nil)
        _ = try await engine.send(.undoResource(id: second))
        _ = try await engine.send(.undoResource(id: first))
        #expect(await engine.snapshot().node(first)?.parentID == nil)
        #expect(await engine.snapshot().node(second)?.parentID == nil)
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
