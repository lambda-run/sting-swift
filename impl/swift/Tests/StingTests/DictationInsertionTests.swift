import Foundation
import Testing
import StingSpeech
import StingRender

struct DictationInsertionTests {
    @Test func liveHypothesesReplaceTheSameSelection() {
        let draft = DictationInsertion(
            original: "Ask about tomorrow.", range: NSRange(location: 10, length: 8))
        #expect(draft.text(for: "next week") == "Ask about next week.")
        #expect(draft.text(for: "next Monday") == "Ask about next Monday.")
        #expect(draft.original == "Ask about tomorrow.")
    }

    @Test func repeatedDictationAddsWordBoundariesWithoutDuplicatingText() {
        let first = DictationInsertion(
            original: "Everyone can see one.", range: NSRange(location: 21, length: 0))
        #expect(first.text(for: "Yeah.") == "Everyone can see one. Yeah.")
        let second = DictationInsertion(
            original: "Hello world", range: NSRange(location: 5, length: 0))
        #expect(second.text(for: ",") == "Hello, world")
        let unicode = DictationInsertion(original: "🗡️", range: NSRange(location: 3, length: 0))
        #expect(unicode.text(for: "Sting") == "🗡️ Sting")
    }

    @Test func pasteConfirmationAllowsHostFormattingWithoutAcceptingPartialOrOldText() {
        let insertion = DictationInsertion(
            original: "Earlier draft", range: NSRange(location: 13, length: 0))
        let words = "Hello world. This is complete."
        #expect(insertion.isConfirmed(by: insertion.text(for: words), transcript: words))
        #expect(
            insertion.isConfirmed(
                by: "Earlier draft\nHello world.\nThis is complete.\n", transcript: words))
        #expect(
            insertion.isConfirmed(
                by: "Editor prefix: Earlier draft Hello world. This is complete.\n",
                transcript: words))
        #expect(!insertion.isConfirmed(by: "Earlier draft Hello world. This is", transcript: words))
        #expect(!insertion.isConfirmed(by: insertion.original, transcript: words))
        let old = DictationInsertion(
            original: words + " existing draft", range: NSRange(location: 0, length: 0))
        #expect(!old.isConfirmed(by: old.original + " unrelated update", transcript: words))
        #expect(old.isConfirmed(by: words + "\n" + old.original, transcript: words))
    }

    @Test func waveformStaysBetweenToolbarControlsAsTheyExpand() {
        for width in [390.0, 600, 900] {
            for expansion in [0.0, 0.5, 1] {
                let toolbar = ComposerToolbar(
                    width: width, height: 184,
                    labels: [
                        .attach: "Add material", .route: "Automatic", .approval: "Ask for approval",
                        .model: "Settings",
                    ],
                    expansion: [.attach: expansion, .approval: expansion, .model: expansion])
                let waveform = toolbar.voiceRect
                let left = toolbar.items.prefix(3).map { $0.rect.x + $0.rect.width }.max()!
                let right = toolbar.items.first(where: { $0.action == .model })!.rect.x
                #expect(waveform.x >= left)
                #expect(waveform.x + waveform.width <= right)
                #expect(waveform.width >= 0)
            }
        }
    }
}
