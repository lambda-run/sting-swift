import Foundation
import Testing
import OneShotUI
import StingRender

struct LayerThemeResolutionTests {
    @Test func bakedThemeColorsInvalidateLayerCachesWithoutChangingInputSnapshots() {
        let bounds = Rect(12, 16, 40, 40)
        let original = UIDrawingLayer(
            id: "card", revision: 7, width: 40, height: 40, in: bounds, rotation: 0.03,
            opacity: 0.7,
            commands: [
                .fill(Rect(0, 0, 40, 40), .panel),
                .text(Rect(4, 4, 32, 20), "Card", 12, .text, false),
            ])
        let raw = DrawCommand.layer(original)
        guard case .layer(let light) = raw.resolvingColors(with: .light),
            case .layer(let dark) = raw.resolvingColors(with: .sting),
            case .layer(let again) = raw.resolvingColors(with: .light),
            case .fill(_, let lightFill) = light.commands[0],
            case .fill(_, let darkFill) = dark.commands[0]
        else {
            Issue.record("Layer theme adaptation lost drawing")
            return
        }
        #expect(
            lightFill == ColorTheme.light.resolve(.panel)
                && darkFill == ColorTheme.sting.resolve(.panel))
        #expect(
            lightFill != darkFill && light.revision != dark.revision
                && light.revision == again.revision)
        #expect(
            original.revision == 7 && light.id == original.id && light.destination == bounds
                && light.rotation == 0.03 && light.opacity == 0.7)
        guard case .fill(_, let rawFill) = original.commands[0] else {
            Issue.record("Original layer lost its fill")
            return
        }
        #expect(rawFill.role == .panel)
    }
}
