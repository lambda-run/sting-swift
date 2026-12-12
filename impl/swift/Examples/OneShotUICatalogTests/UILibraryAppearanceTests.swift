import Testing
import StingRender
import OneShotUICatalogSupport

struct UILibraryAppearanceTests {
    @Test func inlineMaterialsRespectGlassBlurAndReducedTransparency() {
        var appearance = Appearance()
        appearance.glass = false
        #expect(appearance.inlineBackdropBlurRadius(reduceTransparency: false) == 0)
        appearance.glass = true
        appearance.setGlassBlurAmount(0.5)
        #expect(appearance.inlineBackdropBlurRadius(reduceTransparency: false) == 20)
        #expect(appearance.inlineBackdropBlurRadius(reduceTransparency: true) == 0)
        appearance.glassBlur = false
        #expect(appearance.inlineBackdropBlurRadius(reduceTransparency: false) == 0)
    }
    @Test(arguments: [294.0, 390, 420, 640, 920, 1280])
    func headerActionsRemainUsableAlongsideClose(width: Double) {
        let layout = UILibrary.headerLayout(width: width)
        let boxes = [
            layout.theme, layout.reset, SurfaceChrome.closeTarget(width: width),
        ]
        for box in boxes {
            #expect(box.x >= 0 && box.x + box.width <= width)
            #expect(box.y >= 0 && box.y + box.height <= 44)
            #expect(box.width >= 30 && box.height >= 30)
        }
        for index in 1..<boxes.count {
            #expect(boxes[index - 1].x + boxes[index - 1].width <= boxes[index].x)
        }
    }

    @Test func themeChoiceIsNamedForAssistiveNavigation() throws {
        var state = UILibraryState()
        state.themeLabel = "Paper"
        let list = UILibrary.draw(state: state, width: 420, height: 560)
        let hit = try #require(list.hits.first(where: { $0.value == "library.theme" }))
        #expect(hit.accessibility.label == "Theme, Paper")
        #expect(hit.action == .choose)
        #expect(hit.rect == UILibrary.headerLayout(width: 420).theme)
        #expect(!list.hits.contains { $0.value == "library.inputs" })
    }
}
