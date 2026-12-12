import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Headless authored helper checks. No app, native editor, GPU, window or input.
struct EmojiPickerCatalogTests {
    @Test func closingNativeSearchKeepsItsQueryInTheFinitePopupExit() {
        var model = UILibrary.emojiPickerFixture()
        let body = Rect(20, 76, 294, 36), viewport = Rect(0, 0, 334, 600)
        model.advance(at: 0, visible: true, reducedMotion: false)
        _ = model.setOpen(true, at: 0)
        model.updateSearch("rocket", at: 0)
        _ = UILibrary.prepareEmojiPicker(
            &model, in: body, viewport: viewport, at: 0.4, visible: true)
        _ = model.dismiss(.outside, at: 0.4)
        _ = UILibrary.prepareEmojiPicker(
            &model, in: body, viewport: viewport, at: 0.46, visible: true)
        var list = DisplayList(width: 334, height: 600)
        UILibrary.emojiPickerOverlay(
            in: body, model: model, viewport: viewport, nativeSearch: true, into: &list)
        #expect(
            !model.isOpen && model.isPresented && model.popupOpacity > 0 && model.popupOpacity < 1)
        #expect(
            list.commands.contains {
                if case .text(_, let text, _, _, _) = $0 { return text == "rocket" }
                return false
            })
        #expect(!list.hits.contains { $0.acceptsInput })
    }
    @Test func commandOnlyHelperFlagsRenderModelTextAndSearchPlaceholder() {
        var model = UILibrary.emojiPickerFixture()
        model.advance(at: 0, visible: true, reducedMotion: true)
        _ = model.setOpen(true, at: 0)
        let body = Rect(20, 76, 294, 36), viewport = Rect(0, 0, 334, 600)
        _ = UILibrary.prepareEmojiPicker(
            &model, in: body, viewport: viewport, at: 0.2, visible: true, reducedMotion: true)
        var list = DisplayList(width: 334, height: 600)
        UILibrary.emojiPickerExample(
            in: Rect(0, 0, 334, 132), model: model, nativeEditor: false, into: &list)
        UILibrary.emojiPickerOverlay(
            in: body, model: model, viewport: viewport, nativeSearch: false, into: &list)
        let captions = list.commands.compactMap { command -> String? in
            if case .text(_, let text, _, _, _) = command { return text }
            return nil
        }
        #expect(captions.contains(model.placeholder) && captions.contains("Search emoji"))
        #expect(list.hits.first { $0.value == "forms.emoji.input" }?.accessibility.hidden != true)
        #expect(
            list.hits.first { $0.value == "forms.emoji.picker.search" }?.accessibility.hidden != true
        )
    }
    @Test func fixtureStartsEmptyAndOnlyDrawsRealEditorChrome() {
        var model = UILibrary.emojiPickerFixture(), list = DisplayList(width: 334, height: 240)
        let card = Rect(0, 0, 334, 132), body = Rect(20, 76, 294, 36)
        _ = UILibrary.prepareEmojiPicker(
            &model, in: body, viewport: Rect(0, 0, 334, 600), at: 0, visible: true,
            reducedMotion: true)
        UILibrary.emojiPickerExample(in: card, model: model, into: &list)
        #expect(
            model.text.isEmpty && model.recent.isEmpty && model.reactions.isEmpty && !model.isOpen)
        #expect(list.hits.first { $0.value == "forms.emoji.input" }?.accessibility.hidden == true)
        #expect(
            list.hits.first { $0.value == "forms.emoji.trigger" }?.accessibility.expanded == false)
        let fakeEditorText = list.commands.contains { command in
            if case .text(_, let text, _, _, _) = command { return text == model.placeholder }
            return false
        }
        #expect(!fakeEditorText, "The native editor supplies text, selection and placeholder")
        #expect(
            !list.commands.contains {
                if case .backdrop = $0 { return true }
                return false
            })
    }
    @Test func popupIsAGlobalOverlayWithOneStopPerCompositeAndNativeSearchAnchor() {
        var model = UILibrary.emojiPickerFixture()
        model.advance(at: 0, visible: true, reducedMotion: true)
        _ = model.pick("❤️", at: 0)
        _ = model.setOpen(true, at: 0)
        let body = Rect(20, 76, 294, 36), viewport = Rect(0, 0, 334, 600)
        let popup = UILibrary.prepareEmojiPicker(
            &model, in: body, viewport: viewport, at: 0.2, visible: true, reducedMotion: true)
        var list = DisplayList(width: 334, height: 600)
        UILibrary.emojiPickerExample(in: Rect(0, 0, 334, 132), model: model, into: &list)
        #expect(!list.hits.contains { $0.value.hasPrefix("forms.emoji.picker") })
        UILibrary.emojiPickerOverlay(in: body, model: model, viewport: viewport, into: &list)
        #expect(
            popup != nil
                && list.hits.contains {
                    $0.value == "forms.emoji.picker.search" && $0.accessibility.hidden == true
                })
        let navigation = UILibrary.emojiPickerNavigation(list.hits, model: model)
        #expect(navigation.filter { $0.keyboardID == "forms.emoji.picker.categories" }.count == 1)
        #expect(navigation.filter { $0.keyboardID == "forms.emoji.picker.grid" }.count == 1)
        #expect(
            navigation.contains {
                $0.value == "forms.emoji.input" && $0.accessibility.hidden == true
            })
        let values = navigation.map(\.value),
            trigger = values.firstIndex(of: "forms.emoji.trigger")!,
            category = values.firstIndex(of: "forms.emoji.picker.category.0")!,
            reaction = values.firstIndex(of: "forms.emoji.reaction.2764-fe0f")!
        #expect(
            category == trigger + 1 && category < reaction,
            "Overlay drawing must preserve the source inline Tab order")
        #expect(
            UILibrary.emojiPickerFocusID(.picker(.cell(.main, 5))) == "forms.emoji.picker.main.5")
    }
    @Test func ownerLossCancelsPresenceEvenWithMarkedSearchAndKeepsInputHistory() {
        var model = UILibrary.emojiPickerFixture()
        model.advance(at: 0, visible: true, reducedMotion: false)
        _ = model.pick("🚀", at: 0)
        _ = model.setOpen(true, at: 0)
        model.updateSearch("ろ", isComposing: true, at: 0)
        let popup = UILibrary.prepareEmojiPicker(
            &model, in: Rect(20, 76, 294, 36), viewport: Rect(0, 0, 334, 600), at: 0.05,
            visible: false, ownerAvailable: false)
        #expect(
            popup == nil && !model.isPresented && !model.isAnimating && model.nextDeadline == nil)
        #expect(model.text == "🚀" && model.recent == ["🚀"] && model.reactions.first?.count == 1)
    }
    @Test func narrowWidthsWrapReactionChipsAndPrepareIsStable() {
        for width in [160.0, 294.0, 460.0] {
            var model = UILibrary.emojiPickerFixture()
            for emoji in ["😀", "👍", "🚀", "❤️", "🔥", "🎉", "🐶", "🍕"] { _ = model.pick(emoji, at: 0) }
            model.prepare(width: width)
            let height = model.contentHeight, revision = model.layoutRevision
            for _ in 0..<20 { model.prepare(width: width) }
            let geometry = model.layout(in: Rect(20, 76, width, height))!
            #expect(model.layoutRevision == revision && geometry.reactions.count == 8)
            #expect(geometry.reactions.values.allSatisfy { geometry.bounds.contains($0) })
            var list = DisplayList(width: width + 40, height: height + 96)
            UILibrary.emojiPickerExample(
                in: Rect(0, 0, width + 40, height + 96), model: model, into: &list)
            #expect(list.hits.filter { $0.value.hasPrefix("forms.emoji.reaction.") }.count == 8)
            #expect(
                list.hits.filter { $0.value == "forms.emoji.reactions" }.allSatisfy {
                    !$0.acceptsInput
                })
        }
    }
}
