import Foundation
import Testing
import StingProtocol
import StingProviders
import StingRender

struct SettingsTests {
    private func location() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(UserSettings.filename)
    }
    private func repository(_ file: URL) -> SettingsFile<UserSettings> {
        SettingsFile(file: file) { try $0.validate() }
    }

    @Test func createsOneDocumentAndRestoresPreferencesOnRestart() async throws {
        let file = try location()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = repository(file)
        let base = try await store.load(orCreate: UserSettings())
        var edited = base
        edited.appearance.theme = .paper
        edited.appearance.glass = true
        edited.appearance.setGlassOpacity(0.61)
        edited.appearance.setGlassBlurAmount(0.4)
        edited.keyboard.bindings[CommandID.sidebar.rawValue] = "ctrl+b"
        edited.showHiddenFiles = true
        edited.treeGuides = false
        edited.voiceEnabled = false
        edited.voiceInputDeviceUID = "stable-device-uid"
        edited.voiceCleanup = .fast
        edited.dictationPrompt = .custom
        edited.dictationCustomPrompt = "Keep paragraphs short.\nPreserve technical terms."
        edited.voiceDiarization = true
        edited.treeColumnDividers = true
        edited.approval = .ask
        edited.inferenceOptions["test/model"] = .init(effort: .high, speed: .fast)
        _ = try await store.merge(base: base, edited: edited)
        let restored = try await repository(file).load(orCreate: UserSettings())
        #expect(restored.appearance == edited.appearance)
        #expect(restored.keyboard.bindings == edited.keyboard.bindings)
        #expect(restored.showHiddenFiles && !restored.treeGuides && !restored.voiceEnabled)
        #expect(
            restored.voiceInputDeviceUID == "stable-device-uid" && restored.voiceCleanup == .fast)
        #expect(restored.dictationPrompt == .custom)
        #expect(restored.dictationCustomPrompt == edited.dictationCustomPrompt)
        #expect(restored.voiceDiarization)
        #expect(restored.treeColumnDividers)
        #expect(restored.approval == .ask && restored.inferenceOptions == edited.inferenceOptions)
    }

    @Test func paneLayoutSurvivesSettingsFileReload() async throws {
        let file = try location()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let repository = repository(file)
        let base = try await repository.load(orCreate: UserSettings())
        var canvas = CanvasState()
        canvas.sidebar = false
        canvas.setNavigationVisible(true)
        canvas.panes = canvas.panes.docking("navigation", beside: "main", at: .bottom)
        canvas.setInspectorVisible(false)
        var edited = base
        edited.paneLayout = PaneLayoutMemory(state: canvas, inputHeights: ["main": 220])
        _ = try await repository.merge(base: base, edited: edited)
        let reloaded = try await self.repository(file).read()
        #expect(reloaded.paneLayout == edited.paneLayout)
        var reopened = CanvasState()
        try #require(reloaded.paneLayout).restore(into: &reopened)
        reopened.setInspectorVisible(true)
        #expect(reopened.panes.leaves.contains { $0.content == .inspector })
        #expect(reopened.panes.leaves.contains { $0.content == .navigation })
    }

    @Test func staleJSONDraftPreservesUnrelatedUIAndExternalChanges() async throws {
        let file = try location()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = repository(file)
        let original = try await store.load(orCreate: UserSettings())
        var external = original
        external.appearance.theme = .paper
        external.keyboard.bindings[CommandID.sidebar.rawValue] = "ctrl+b"
        try SettingsFile<UserSettings>.encoded(external).write(to: file, options: .atomic)
        var draft = original
        draft.appearance.glass = true
        draft.keyboard.bindings[CommandID.inspector.rawValue] = "ctrl+shift+b"
        let result = try await store.merge(base: original, edited: draft)
        #expect(result.appearance.theme == .paper && result.appearance.glass)
        #expect(result.keyboard.bindings.count == 2)
    }

    @Test func conflictingFieldDoesNotOverwriteNewerValue() async throws {
        let file = try location()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = repository(file)
        let base = try await store.load(orCreate: UserSettings())
        var external = base
        external.appearance.theme = .paper
        let bytes = try SettingsFile<UserSettings>.encoded(external)
        try bytes.write(to: file, options: .atomic)
        var draft = base
        draft.appearance.theme = .gruvbox
        await #expect(throws: (any Error).self) { try await store.merge(base: base, edited: draft) }
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test func invalidFileIsPreservedRatherThanResetOrOverwritten() async throws {
        let file = try location()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = repository(file)
        let base = try await store.load(orCreate: UserSettings())
        let invalid = Data("{invalid json".utf8)
        try invalid.write(to: file, options: .atomic)
        await #expect(throws: (any Error).self) { try await store.read() }
        var changed = base
        changed.showHiddenFiles = true
        await #expect(throws: (any Error).self) {
            try await store.merge(base: base, edited: changed)
        }
        #expect(try Data(contentsOf: file) == invalid)
    }

    @Test func repairsInvalidJSONOnlyIfTheSourceIsUnchanged() async throws {
        let file = try location()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = repository(file)
        let invalid = Data("{invalid".utf8)
        try invalid.write(to: file, options: .atomic)
        var fixed = UserSettings()
        fixed.showHiddenFiles = true
        _ = try await store.repair(fixed, replacing: invalid)
        #expect(try await store.read().showHiddenFiles)
        await #expect(throws: (any Error).self) {
            try await store.repair(UserSettings(), replacing: invalid)
        }
        #expect(try await store.read().showHiddenFiles)
    }

    @Test func validatesSchemaKeysBindingsAndRanges() throws {
        for text in [
            #"{"version":42}"#, #"{"typo":true}"#, #"{"appearance":{"opacity":0.2}}"#,
            #"{"keyboard":{"binding":{}}}"#,
            #"{"keyboard":{"version":1,"bindings":{"unknown.command":"ctrl+b"}}}"#,
            #"{"appearance":{"theme":"sting","glass":true,"rounded":true,"glassOpacity":2}}"#,
        ] {
            #expect(throws: (any Error).self) {
                try JSONDecoder().decode(UserSettings.self, from: Data(text.utf8))
            }
        }
        let partial = try JSONDecoder().decode(
            UserSettings.self, from: Data(#"{"treeGuides":false}"#.utf8))
        #expect(!partial.treeGuides && partial.voiceEnabled)
        #expect(partial.voiceInputDeviceUID.isEmpty && partial.voiceCleanup == .off)
        #expect(!partial.voiceDiarization)
    }

    @Test func removingOverrideKeepsOtherBindings() async throws {
        let file = try location()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        var base = UserSettings()
        base.keyboard.bindings[CommandID.sidebar.rawValue] = "ctrl+b"
        let store = repository(file)
        _ = try await store.load(orCreate: base)
        var external = base
        external.keyboard.bindings[CommandID.inspector.rawValue] = "ctrl+shift+b"
        try SettingsFile<UserSettings>.encoded(external).write(to: file, options: .atomic)
        var edited = base
        edited.keyboard.bindings.removeValue(forKey: CommandID.sidebar.rawValue)
        let merged = try await store.merge(base: base, edited: edited)
        #expect(merged.keyboard.bindings[CommandID.sidebar.rawValue] == nil)
        #expect(merged.keyboard.bindings[CommandID.inspector.rawValue] == "ctrl+shift+b")
    }
}
