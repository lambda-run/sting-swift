import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Rich text editor catalog and native boundary") struct RichTextEditorGalleryTests {
    private let body = Rect(20, 160, 650, 700), viewport = Rect(0, 144, 900, 1200)
    private func prepared(reduced: Bool = true) -> UILibraryRichTextEditorState {
        var state = UILibraryRichTextEditorState()
        state.prepare(in: body, viewport: viewport, at: 0, reducedMotion: reduced)
        return state
    }
    @Test func exactAuthoredFixtureAndTwelveAccessibleTools() throws {
        let state = prepared()
        #expect(UILibraryRichTextEditorState.cardIndex == 168)
        #expect(state.model.document.html == UILibraryRichTextEditorState.sample)
        #expect(
            state.model.document.blocks.map(\.kind) == [
                .h2, .paragraph, .unorderedListItem, .unorderedListItem, .blockquote,
            ])
        #expect(
            state.nativeRegions.map(\.id) == ["forms.richtext.body"] && state.fields.isEmpty
                && state.overlayPanels.isEmpty)
        var list = DisplayList(width: 900, height: 1600)
        state.draw(in: body, into: &list)
        let tools = list.hits.filter { $0.value.hasPrefix("forms.richtext.tool.") }
        #expect(
            tools.count == 12
                && tools.allSatisfy {
                    $0.accessibility.role == .toggleButton && $0.accessibility.pressed != nil
                })
        #expect(
            tools.contains { $0.accessibility.label == "H1 heading" }
                && tools.contains { $0.accessibility.label == "H2 heading" })
        #expect(
            state.navigationCandidates(hits: tools).map(\.value) == ["forms.richtext.tool.bold"])
    }
    @Test func realSelectedRangeDrivesBubbleAndToolbarRovingIsOneTabStop() {
        var state = prepared()
        state.focus("forms.richtext.body", at: 0.1)
        state.select(.init(13, 10), at: 0.1)
        #expect(state.model.selection == .init(13, 10) && state.overlayPanels.count == 1)
        var overlay = DisplayList(width: 900, height: 1600)
        state.drawOverlays(into: &overlay)
        #expect(overlay.hits.filter { $0.value.hasPrefix("forms.richtext.bubble.") }.count == 4)
        #expect(state.navigationCandidates(hits: overlay.hits).isEmpty)
        let moved = state.key("ArrowRight", focused: "forms.richtext.tool.bold", at: 0.2)
        #expect(moved && state.toolbarNavigationID == "forms.richtext.tool.italic")
        let untouched = state
        _ = state.activate("forms.richtext.tool.bold", at: 0.3)
        #expect(
            state.model.document.marks(at: 14).bold && !untouched.model.document.marks(at: 14).bold)
    }
    @Test func nativeMaskHidesOnlyTextAndPreservesEditableRegionAndFooter() {
        let state = prepared()
        var gpu = DisplayList(width: 900, height: 1600),
            native = DisplayList(width: 900, height: 1600)
        state.draw(in: body, into: &gpu)
        state.draw(in: body, nativeInputs: ["forms.richtext.body"], into: &native)
        let gpuDocument = gpu.commands.contains {
            if case .styledText(_, let runs, _, _) = $0 {
                return runs.map(\.text).joined() == "Launch notes"
            }
            return false
        }
        let nativeDocument = native.commands.contains {
            if case .styledText(_, let runs, _, _) = $0 {
                return runs.map(\.text).joined() == "Launch notes"
            }
            return false
        }
        #expect(gpuDocument && !nativeDocument)
        #expect(
            native.hits.contains {
                $0.value == "forms.richtext.body" && $0.accessibility.hidden == true
            })
        #expect(
            native.commands.contains {
                if case .text(_, let text, _, _, _) = $0 { return text == state.model.footerText }
                return false
            })
    }
    @Test func nativeTypingStateAndLinkShortcutHaveExplicitFocusAndNoBlurSteal() {
        var state = prepared()
        let document = state.model.document
        state.setNativeSnapshot(
            document: document, selection: .init(13), isComposing: false,
            typingMarks: .init(bold: true), at: 0.1)
        #expect(state.model.typingMarks.bold && state.model.active.contains(.bold))
        state.setNativeSnapshot(
            document: document, selection: .init(13, 4), isComposing: false, typingMarks: .init(),
            linkDraft: "", synchronizeLinkDraft: true, selectionRect: Rect(40, 280, 80, 24), at: 0.2
        )
        let opened = state.takeEffects()
        #expect(opened.contains(.focus("forms.richtext.link")) && state.fields.count == 1)
        let ime = state.key(
            "Enter", focused: "forms.richtext.link", at: 0.3, isEditing: true, isComposing: true)
        #expect(!ime)
        state.blurField("forms.richtext.link", at: 0.4)
        let closed = state.takeEffects()
        #expect(
            closed.contains(.nativeCancelLink(restoringFocus: false))
                && !closed.contains(.focus("forms.richtext.body")) && state.fields.isEmpty)
    }
    @Test func resizeAndLongDocumentsGrowBodyAndUnmountFlushesPendingHTML() {
        var state = prepared()
        let original = state.height
        state.setNativeSnapshot(
            document: .plain(String(repeating: "Long paragraph words. ", count: 100)),
            selection: .init(0), isComposing: false, at: 0.1)
        #expect(state.height > original && (state.nativeRegions.first?.rect.height ?? 0) > 200)
        let wide = state.height
        _ = state.measure(width: 310, viewportWidth: 390, at: 0.2)
        #expect(state.height > wide)
        let generation = state.generation
        state.unmount(at: 0.3)
        let effects = state.takeEffects()
        #expect(
            effects.contains {
                if case .change(let delivery) = $0 {
                    return delivery.html.contains("Long paragraph")
                }
                return false
            })
        #expect(
            state.nativeRegions.isEmpty && state.fields.isEmpty && state.nextDeadline == nil
                && state.generation != generation)
    }
    @Test func boundedBubbleAndFooterMotionSettleWhenOffscreen() {
        var state = prepared(reduced: false)
        state.focus("forms.richtext.body", at: 0.1)
        state.select(.init(13, 4), at: 0.1)
        #expect(state.isAnimating && state.motion.bubblePose.opacity == 0)
        state.prepare(in: body, viewport: viewport, at: 0.25)
        #expect(state.motion.bubblePose.opacity > 0)
        state.setSaveState(.saving, at: 0.3)
        state.setSaveState(.saved, at: 0.5)
        state.prepare(in: body, viewport: viewport, at: 1)
        #expect(!state.isAnimating && state.motion.displayedSave == .saved)
        state.focus(nil, at: 1.1)
        #expect(state.isAnimating && state.overlayPanels.count == 1)
        state.prepare(in: body, viewport: Rect(0, 2000, 900, 100), at: 1.11)
        #expect(!state.isAnimating && state.nativeRegions.isEmpty && state.overlayPanels.isEmpty)
    }
}
