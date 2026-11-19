import Foundation
import Testing
import OneShotUI
@testable import StingRender
@testable import OneShotUICatalogSupport

@Suite("AI catalog ownership and navigation") struct AIComponentsIntegrationTests {
    private func prepare(
        _ state: inout UILibraryState, index: Int, width: Double = 1280, at time: Double = 0,
        available: Bool = true
    ) -> Double {
        let viewport = Rect(0, 164, width, 1236),
            usable = UILibrary.contentWidth(width) - UILibrary.inset * 2,
            columns = UILibrary.columns(width: width)
        state.containerPorts.measure(
            .init(
                fullWidth: max(0, usable - 40),
                columnWidth: max(
                    0, (usable - Double(columns - 1) * UILibrary.cardGap) / Double(columns) - 40),
                viewport: viewport,
                at: time))
        return UILibrary.withComponentHeights(state: state) {
            let offset = UILibrary.navigationScrollTarget(index, width: width, height: 1400)
            state.containerPorts.prepare(
                .init(
                    bodies: UILibrary.containerPortBodies(width: width, scroll: offset),
                    viewport: viewport,
                    overlayViewport: Rect(0, 0, width, 1400),
                    at: time,
                    available: available,
                    reducedMotion: true))
            return offset
        }
    }
    @Test func newComponentsFollowPinnedAIOrderAndKeepLegacyExamples() throws {
        let ai = try #require(UILibrary.navigationGroups.first { $0.id == "ai" }),
            inputs = try #require(UILibrary.navigationGroups.first { $0.id == "inputs" })
        #expect(
            ai.items.map(\.target) == [
                173, 174, 175, 92, 97, 101, 100, 110, 111, 94, 176, 103, 157, 153, 88, 141, 5, 20,
            ])
        #expect(!inputs.items.contains { $0.target == 110 })
        #expect(
            Array(UILibrary.componentTitles[173...176]) == [
                "Live chat (real stream)", "Chat", "Chat composer", "Voice input",
            ])
        for width in [390.0, 1280] {
            for index in 173...176 {
                var state = UILibraryState()
                _ = prepare(&state, index: index, width: width)
                UILibrary.withComponentHeights(state: state) {
                    let card = UILibrary.card(index, width: width)
                    #expect(card.height == state.containerPorts.heights[index] && card.height > 160)
                    if index != 176 {
                        #expect(card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
                    }
                }
            }
        }
    }
    @Test func copiedCatalogDoesNotShareLiveDraftOrVoiceActivity() {
        var state = UILibraryState()
        _ = prepare(&state, index: 173)
        let before = state
        let accepted = state.containerPorts.liveChat.updateField(
            id: "ai.live-chat.message", text: "Plan our launch week", at: 1)
        #expect(accepted && state.containerPorts.liveChat.prompt.text == "Plan our launch week")
        #expect(before.containerPorts.liveChat.prompt.text.isEmpty)
        _ = prepare(&state, index: 176, at: 2)
        let copied = state, started = state.containerPorts.activate("ai.voice.toggle", at: 2)
        #expect(started && state.containerPorts.voice.model.listening)
        #expect(!copied.containerPorts.voice.model.listening)
        _ = prepare(&state, index: 176, at: 3, available: false)
        #expect(
            !state.containerPorts.voice.isAnimating
                && state.containerPorts.voice.nextDeadline == nil)
    }
    @Test func sharedNativeDescriptorsIncludeReadOnlyDocumentAndEditablePrompt() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 175)
        let input = try #require(
            state.containerPorts.composer.fields.first { $0.id == "ai.composer.input" })
        #expect(input.multiline && input.editable && input.enabled)
        let document = try #require(
            state.containerPorts.composer.fields.first { $0.id == "ai.composer.document" })
        #expect(
            document.multiline && !document.editable
                && document.text.contains("Q3 revenue grew 18%"))
        #expect(state.containerPorts.aiFields.map(\.id).contains(input.id))
    }
    @Test func nativeDraftCommitAfterHideKeepsItsLeaseWithoutOpeningMenus() {
        var state = UILibraryState()
        _ = prepare(&state, index: 173)
        let generation = state.containerPorts.liveChat.generation
        _ = prepare(&state, index: 173, at: 1, available: false)
        let accepted = state.containerPorts.liveChat.updateField(
            id: "ai.live-chat.message", text: "Final composition",
            selection: NSRange(location: 17, length: 0), generation: generation, at: 1)
        #expect(accepted && state.containerPorts.liveChat.prompt.text == "Final composition")
        #expect(state.containerPorts.liveChat.overlayPanels.isEmpty)
    }
    @Test func genericSliderIDsRoutePointerKeyboardAndNavigationToComposer() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 175)
        let opened = state.containerPorts.activate("ai.composer.settings", at: 1)
        #expect(opened)
        var list = DisplayList(width: 1280, height: 1400)
        state.containerPorts.drawOverlays(into: &list)
        var hit = try #require(list.hits.first { $0.keyboardID == "slider:ai.composer.speed" })
        let slider = try #require(hit.slider)
        hit.value = String(slider.maximum)
        let changed = state.containerPorts.activate(hit, at: 1)
        #expect(changed)
        #expect(state.containerPorts.composer.model.settings.speed == "Fast")
        #expect(UILibraryContainerPortsState.owns("slider:ai.composer.speed"))
        #expect(
            state.containerPorts.navigationCandidates(list.hits).contains {
                $0.keyboardID == "slider:ai.composer.speed"
            })
        state.containerPorts.focus("slider:ai.composer.speed", at: 1)
        let key = state.containerPorts.key(
            "ArrowLeft", focused: "slider:ai.composer.speed", at: 1.1)
        #expect(key)
        #expect(state.containerPorts.composer.model.settings.speed == "Normal")
    }
}
