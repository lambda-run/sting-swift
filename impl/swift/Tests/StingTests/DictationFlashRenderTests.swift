import Foundation
import OneShotUI
import StingRender
import Testing

extension RenderTests {
    @Test func dictationDeltaKeepsWrappedTextAndUsesTheResolvedAccent() {
        let original = String(repeating: "unchanged words ", count: 8) + "café at three"
        let revised = String(repeating: "unchanged words ", count: 8) + "café at four"
        var flash = UITextChangeFlash()
        flash.update(original, at: 0)
        flash.update(revised, at: 1)
        let base = Ink(0.2, 0.3, 0.4), accent = Ink(0.9, 0.5, 0.1)
        for state in [
            VoiceOverlayState.transcript(revised, []),
            .cleaning(original: original, partial: revised, progress: 0.5),
        ] {
            let active = VoiceOverlayLayout().draw(
                state, textFlash: flash, time: 1, transcriptInk: base, accentInk: accent)
            let runs = active.commands.flatMap { command -> [StyledTextRun] in
                if case .styledText(_, let runs, _, _) = command { return runs }
                return []
            }
            #expect(
                runs.filter { $0.ink == UIBinaryPalette.mix(base, accent, 1) }
                    .map(\.text) == ["four"])
            #expect(runs.filter { $0.ink == base }.map(\.text).joined().contains("café at "))
            let settled = VoiceOverlayLayout().draw(
                state, textFlash: flash, time: 1.1, transcriptInk: base, accentInk: accent)
            #expect(
                settled.commands.allSatisfy { command in
                    if case .styledText(_, let runs, _, _) = command {
                        return runs.allSatisfy { $0.ink == base }
                    }
                    return true
                })
        }
    }
}
