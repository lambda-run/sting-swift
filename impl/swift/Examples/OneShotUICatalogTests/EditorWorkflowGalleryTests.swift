import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Native editor and generic workflow catalog integration") struct EditorWorkflowGalleryTests {
    private func prepare(
        _ state: inout UILibraryState, index: Int, width: Double = 1280, at time: Double = 0,
        available: Bool = true
    ) -> Double {
        state.navigationSelected = "c\(index)"
        let viewport = Rect(0, UILibrary.contentTop - 8, width, 1600 - UILibrary.contentTop + 8)
        let columns = UILibrary.columns(width: width),
            usable = UILibrary.contentWidth(width) - UILibrary.inset * 2
        state.containerPorts.measure(
            .init(
                fullWidth: max(0, usable - 40),
                columnWidth: max(
                    0, (usable - Double(columns - 1) * UILibrary.cardGap) / Double(columns) - 40),
                viewport: viewport,
                at: time))
        return UILibrary.withComponentHeights(state: state) {
            let scroll = UILibrary.navigationScrollTarget(index, width: width, height: 1600)
            state.containerPorts.prepare(
                .init(
                    bodies: UILibrary.containerPortBodies(width: width, scroll: scroll),
                    viewport: viewport,
                    at: time,
                    available: available,
                    reducedMotion: true))
            return scroll
        }
    }
    private func draw(
        _ state: UILibraryState, scroll: Double, width: Double = 1280, at time: Double = 0,
        native: Set<String> = []
    ) -> DisplayList {
        var p = UILibraryPresentation()
        p.time = time
        p.hintTime = time
        p.reduceMotion = true
        return UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(
                state: state, width: width, height: 1600, scroll: scroll,
                nativeContainerInputs: native, presentation: p)
        }
    }
    @Test func sourceOrderAndDynamicHeightsIncludeEditorsAndGenericMachines() throws {
        #expect(
            Array(UILibrary.componentTitles[168...170]) == [
                "Rich text editor", "Mentions and commands", "State machine",
            ])
        let forms = try #require(UILibrary.navigationGroups.first { $0.id == "forms" })
        #expect(forms.items.map(\.target) == [7, 168, 108, 169, 151, 120, 162, 118, 119, 163])
        for width in [390.0, 1280] {
            for i in 168...170 {
                var state = UILibraryState()
                _ = prepare(&state, index: i, width: width)
                UILibrary.withComponentHeights(state: state) {
                    let card = UILibrary.card(i, width: width)
                    #expect(card.height == state.containerPorts.heights[i] && card.height > 200)
                    if i != 169 {
                        #expect(card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
                    }
                }
            }
        }
    }
    @Test func nativeViewportClipsGrowingDocumentsWithoutChangingTheirCoordinates() {
        let document = Rect(30, -240, 340, 2400), viewport = Rect(0, 164, 390, 636),
            p = UILibraryEditorViewport(document: document, viewport: viewport)
        #expect(p.visible && p.frame == Rect(30, 164, 340, 636))
        #expect(p.documentFrame == Rect(0, -404, 340, 2400))
        let caret = Rect(10, 700, 1, 22)
        #expect(p.frame.y + p.documentFrame.y + caret.y == document.y + caret.y)
        #expect(
            !UILibraryEditorViewport(document: Rect(20, 900, 340, 200), viewport: viewport).visible)
    }
    @Test func richFormattingDetachesCopiedOwnersAndRequestsNativeWork() throws {
        var state = UILibraryState()
        let scroll = prepare(&state, index: 168)
        let text = state.containerPorts.richText.model.document.plainText,
            range = (text as NSString).range(of: "shipping")
        #expect(range.location != NSNotFound)
        state.containerPorts.richText.select(.init(range.location, range.length), at: 1)
        let copy = state, handled = state.containerPorts.activate("forms.richtext.tool.bold", at: 1)
        #expect(
            handled
                && state.containerPorts.richText.model.document
                    != copy.containerPorts.richText.model.document
        )
        let effects = state.containerPorts.richText.takeEffects()
        #expect(effects.contains(.nativeCommand(.bold)) && state.focusedValue == nil)
        let a = draw(state, scroll: scroll, at: 1), b = draw(state, scroll: scroll, at: 1),
            encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let encodedA = try encoder.encode(a.commands), encodedB = try encoder.encode(b.commands)
        #expect(encodedA == encodedB)
    }
    @Test func nativeTokenSnapshotsKeepTheirLeaseAcrossConsecutiveKeystrokes() {
        var state = UILibraryState()
        _ = prepare(&state, index: 169)
        let generation = state.containerPorts.mentions.generation
        let acceptedMutation1 = state.containerPorts.mentions.updateNative(
            document: .init("@a"), selection: NSRange(location: 2, length: 0), caret: nil,
            generation: generation, at: 1)
        #expect(acceptedMutation1)
        let acceptedMutation2 = state.containerPorts.mentions.updateNative(
            document: .init("@al"), selection: NSRange(location: 3, length: 0), caret: nil,
            generation: generation, at: 1.01)
        #expect(acceptedMutation2)
        let copy = state
        let acceptedMutation3 = state.containerPorts.activate("forms.mentions.option.0", at: 1.02)
        #expect(acceptedMutation3)
        #expect(
            state.containerPorts.mentions.model.document.tokens.count == 1
                && copy.containerPorts.mentions.model.document.tokens.isEmpty)
        #expect(state.focusedValue == nil)
    }
    @Test func genericWorkflowMutationCannotEscapeIntoCopiedCatalog() {
        var state = UILibraryState()
        _ = prepare(&state, index: 170)
        let copy = state, before = copy.containerPorts.workflows.model.engine.jobs.count
        let acceptedMutation4 = state.containerPorts.activate("diagrams.workflows.fire", at: 0)
        #expect(acceptedMutation4)
        #expect(state.containerPorts.workflows.model.engine.jobs.count > before)
        #expect(copy.containerPorts.workflows.model.engine.jobs.count == before)
        let escaped = state.containerPorts.workflows.model.engine
        escaped.fire("feature")
        #expect(
            state.containerPorts.workflows.model.engine.queue.count != escaped.queue.count
                || state.containerPorts.workflows.model.engine.jobs.count != escaped.jobs.count)
    }
    @Test func unavailableOwnersSuppressEditorInputsAndClocks() {
        var state = UILibraryState()
        _ = prepare(&state, index: 168)
        _ = prepare(&state, index: 168, at: 1, available: false)
        #expect(
            state.containerPorts.richText.nativeRegions.isEmpty
                && state.containerPorts.mentions.nativeFields.isEmpty)
        let acceptedMutation5 = !state.containerPorts.activate("forms.richtext.tool.bold", at: 1)
        #expect(acceptedMutation5)
        state.containerPorts.unmount(at: 2)
        #expect(!state.containerPorts.isAnimating && state.containerPorts.nextDeadline == nil)
        #expect(MemoryLayout<UILibraryState>.size <= 28 * 1024)
    }
}
