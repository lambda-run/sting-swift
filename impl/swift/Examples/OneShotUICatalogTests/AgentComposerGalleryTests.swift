import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Agent composer source gallery") struct AgentComposerGalleryTests {
    private func prepare(
        _ state: inout UILibraryAgentComposerState, width: Double = 1024, at time: Double = 0,
        available: Bool = true, reduced: Bool = true
    ) {
        let viewport = Rect(0, 0, width, 1600)
        _ = state.measure(width: width - 40, viewportWidth: width, at: time)
        state.prepare(
            in: Rect(20, 0, width - 40, state.height), viewport: viewport, at: time,
            available: available, reducedMotion: reduced)
    }
    @Test func defaultUsesExactShowcaseFixturesAndNativeFields() throws {
        var state = UILibraryAgentComposerState()
        prepare(&state)
        #expect(state.model.items == UIAgentComposerFixtures.items)
        #expect(state.model.connectors == UIAgentComposerFixtures.connectors)
        #expect(state.model.models == UIAgentComposerFixtures.models)
        let input = try #require(state.fields.first { $0.id == "ai.composer.input" })
        #expect(input.multiline && input.editable)
        let document = try #require(state.fields.first { $0.id == "ai.composer.document" })
        #expect(!document.editable)
        #expect(document.text == UIAgentComposerFixtures.document)
        #expect(state.height >= 440)
    }
    @Test func sourceSampleUsesRealAttachmentMetadataAndNoFileIO() {
        var state = UILibraryAgentComposerState()
        prepare(&state)
        _ = state.activate("ai.composer.add", at: 0)
        let sampled = state.activate("ai.composer.sample.0", at: 0)
        #expect(sampled)
        #expect(state.model.files.first?.name == "Q3 report.pdf")
        #expect(state.model.files.first?.bytes == 248000)
        let effects = state.takeEffects()
        #expect(
            !effects.contains {
                if case .pickFiles = $0 { return true }
                return false
            })
    }
    @Test func scriptedReplyDefersActionsUntilDecisionAndConfirmsAfterSourceDelay() throws {
        var state = UILibraryAgentComposerState()
        prepare(&state)
        state.updateField("ai.composer.input", text: "email them", at: 0.1)
        let sent = state.commitField("ai.composer.input", at: 0.1)
        #expect(sent)
        prepare(&state, at: 0.11)
        #expect(state.model.waiting)
        let id = try #require(state.model.messages.last?.id)
        #expect(state.model.messages.last?.action?.tool == "gmail.send")
        let approved = state.activate("ai.composer.approve.\(id)", at: 0.2)
        #expect(approved)
        #expect(state.model.messages.last?.approval == nil)
        prepare(&state, at: 0.899)
        #expect(state.model.messages.last?.approval == nil)
        prepare(&state, at: 0.901)
        #expect(state.model.messages.last?.approval?.text == "Approved. The action ran.")
        #expect(!state.model.busy)
    }
    @Test func nativeDocumentSelectionAddsOnlySelectedTextAsContext() throws {
        var state = UILibraryAgentComposerState()
        prepare(&state)
        let field = try #require(state.fields.first { $0.id == "ai.composer.document" })
        state.updateField(
            field.id, text: field.text, selection: NSRange(location: 0, length: 10),
            generation: field.generation, at: 0.1)
        #expect(state.model.selectionText == "Q3 revenue")
        let added = state.activate("ai.composer.addSelection", at: 0.1)
        #expect(added)
        #expect(state.model.context == ["“Q3 revenue”"])
        state.updateField(
            field.id, text: "edited document", selection: NSRange(location: 0, length: 6),
            generation: field.generation, at: 0.2)
        #expect(state.model.document == UIAgentComposerFixtures.document)
    }
    @Test func consumedDocumentSelectionRejectsTheOldNativeBlurSnapshot() throws {
        for keyboard in [false, true] {
            var state = UILibraryAgentComposerState()
            prepare(&state)
            let original = try #require(state.fields.first { $0.id == "ai.composer.document" })
            state.updateField(
                original.id, text: original.text, selection: NSRange(location: 0, length: 10),
                generation: original.generation, at: 0.1)
            let handled =
                keyboard
                ? state.key("Enter", focused: "ai.composer.addSelection", at: 0.1)
                : state.activate("ai.composer.addSelection", at: 0.1)
            #expect(handled)
            let current = try #require(state.fields.first { $0.id == original.id })
            #expect(current.generation > original.generation)
            #expect(current.selection == NSRange(location: 0, length: 0))
            #expect(state.model.selectionText.isEmpty)
            state.updateField(
                original.id, text: original.text, selection: NSRange(location: 0, length: 10),
                generation: original.generation, at: 0.2)
            #expect(state.model.selectionText.isEmpty)
            #expect(state.lastTime == 0.1)
            #expect(state.model.context == ["“Q3 revenue”"])
            state.updateField(
                current.id, text: current.text, selection: NSRange(location: 3, length: 7),
                generation: current.generation, at: 0.15)
            #expect(state.model.selectionText == "revenue")
        }
    }
    @Test func connectorDialogIsNonmodalAndSearchIsNativeOverlayField() throws {
        var state = UILibraryAgentComposerState()
        prepare(&state)
        _ = state.activate("ai.composer.connectors", at: 0.1)
        let search = try #require(state.fields.first { $0.id == "ai.composer.connectorSearch" })
        #expect(search.overlay)
        state.updateField(
            search.id, text: "no such connector", selection: NSRange(location: 17, length: 0),
            generation: search.generation, at: 0.2)
        #expect(state.model.shownConnectors.isEmpty)
        var list = DisplayList(width: 1024, height: 1600)
        state.drawOverlays(into: &list)
        let panel = try #require(list.hits.first { $0.value == "ai.composer.panel" })
        #expect(panel.accessibility.modal == false)
        #expect(!state.overlayPanels.isEmpty)
    }
    @Test func dropAndPasteRespectGenerationAndSelection() {
        var state = UILibraryAgentComposerState()
        prepare(&state)
        state.updateField(
            "ai.composer.input", text: "hello world", selection: NSRange(location: 6, length: 5),
            at: 0)
        let pasted = state.pasteContent(text: "there", generation: state.generation, at: 0)
        #expect(pasted)
        #expect(state.model.draft == "hello there")
        let generation = state.generation,
            added = state.addFiles(
                [.init(id: "file", name: "drop.txt", mediaType: "text/plain", size: 20)],
                generation: generation, at: 0)
        #expect(added)
        let sent = state.commitField("ai.composer.input", at: 0)
        #expect(sent)
        let stale = state.addFiles([.init(name: "stale.txt")], generation: generation, at: 0.1)
        #expect(!stale)
        #expect(state.model.files.isEmpty)
        #expect(state.attachmentBounds != nil)
    }
    @Test func headlessDrawingCoversNarrowWideAndEveryPopupWithoutWindows() throws {
        for width in [390.0, 1280] {
            var state = UILibraryAgentComposerState()
            prepare(&state, width: width)
            for tool in ["add", "mode", "connectors", "settings"] {
                _ = state.activate("ai.composer." + tool, at: 0)
                prepare(&state, width: width)
                var list = DisplayList(width: width, height: 1600)
                state.draw(in: Rect(20, 0, width - 40, state.height), into: &list)
                state.drawOverlays(into: &list)
                #expect(UIDrawingLayer.inspect(list.commands) != nil)
                _ = try JSONEncoder().encode(list)
                let candidates = state.navigationCandidates(hits: list.hits)
                #expect(!candidates.isEmpty)
                _ = state.activate("ai.composer.outside", at: 0)
            }
        }
    }
    @Test func unavailableAndUnmountedOwnersDiscardNativeFocusAndPendingDemoWork() {
        var state = UILibraryAgentComposerState()
        prepare(&state)
        _ = state.activate("ai.composer.mode", at: 0)
        prepare(&state, at: 0.1, available: false)
        #expect(state.fields.isEmpty)
        #expect(state.overlayPanels.isEmpty)
        let effects = state.takeEffects()
        #expect(
            !effects.contains {
                if case .focus = $0 { return true }
                return false
            })
        prepare(&state, at: 0.2)
        state.updateField("ai.composer.input", text: "hello", at: 0.2)
        _ = state.commitField("ai.composer.input", at: 0.2)
        state.unmount(at: 0.3)
        prepare(&state, at: 1)
        #expect(state.model.messages.last?.text == "")
        #expect(state.fields.isEmpty)
        #expect(state.nextDeadline == nil)
        #expect(state.model.pending == nil)
    }
}
