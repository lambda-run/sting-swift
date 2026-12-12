import Foundation
import Testing
import StingRender
import OneShotUICatalogSupport

struct SecretColorFileTests {
    @Test func maskedAndNativeFieldsNeverEmitSecrets() {
        let secret = "Café-PRIVATE-827!", rect = Rect(20, 20, 300, 40)
        for native in [false, true] {
            var list = DisplayList(width: 340, height: 100)
            UISecretField.draw(secret, id: "fixture", nativeEditor: native, in: rect,
                editAction: .editSecret, toggleAction: .toggleSecret, into: &list)
            #expect(
                !String(decoding: try! JSONEncoder().encode(list), as: UTF8.self).contains(secret))
            #expect(list.hits.allSatisfy { $0.rect.height >= 32 })
        }
        var disabled = DisplayList(width: 340, height: 100)
        UISecretField.draw(secret, id: "fixture", enabled: false, in: rect,
            editAction: .editSecret, toggleAction: .toggleSecret, into: &disabled)
        #expect(disabled.hits.isEmpty)
        let layout = UISecretFieldLayout(in: rect)
        #expect(layout.editor.x + layout.editor.width <= layout.toggle.x)
    }
    @Test func passwordChecklistCountsUnicodeWithoutClaimingStrength() {
        #expect(UIPasswordChecks("").count == 0)
        #expect(UIPasswordChecks("éééééééé").values == [true, false, false, false])
        #expect(UIPasswordChecks("Éclair２!").count == 4)
        #expect(!UIPasswordChecks("a👩🏽‍💻").length)
    }
    @Test func hexValidationAndHueAreBoundedAndDeterministic() {
        #expect(UIRGBColor(hex: " #aB3\n")?.hex == "#AABB33")
        #expect(UIRGBColor(hex: "2563eb")?.hex == "#2563EB")
        for value in ["", "#12", "#12345", "#12345678", "#１２３", "#zzzzzz", "#123 45"] {
            #expect(UIRGBColor(hex: value) == nil)
        }
        #expect(UIRGBColor.hue(0) == UIRGBColor.hue(360))
        #expect(UIRGBColor.hue(.nan) == UIRGBColor.hue(0))
        #expect(UIRGBColor(hex: "#00FF00")!.hue == 120)
        #expect(UIRGBColor(hex: "#808080")!.hue == 0)
        var state = UILibraryState()
        let picked = state.activate(HitRegion(Rect(0, 0, 1, 1), .colorSwatch, "#DC2626"))
        #expect(picked)
        #expect(state.colorDraft == "#DC2626" && !state.colorInvalid)
        var slider = HitRegion(Rect(0, 0, 1, 1), .adjustSlider, "999")
        slider.keyboardID = "slider:input.hue"
        let adjusted = state.activate(slider)
        #expect(adjusted && state.colorHue == 360)
    }
    @Test func fileRowsExposeRetryRemoveAndReadableProgress() throws {
        var state = UIFileInputState()
        state.items = [
            UIFileItem(id: "one", name: "notes.md", phase: .reading(.nan)),
            UIFileItem(
                id: "two", name: "large.bin", phase: .failure("File exceeds the size limit.")),
        ]
        var list = DisplayList(width: 350, height: 240)
        UIFileInput.draw(state, id: "fixture", in: Rect(20, 20, 310, 180),
            limits: "Up to 2 files · 20 MB each", help: "Local import demo · Nothing is sent", browseAction: .browseFiles, retryAction: .retryFile, removeAction: .removeFile, into: &list)
        #expect(state.reading)
        #expect(list.hits.filter { $0.action == .removeFile }.count == 2)
        #expect(list.hits.filter { $0.action == .retryFile }.map(\.value) == ["two"])
        #expect(list.hits.contains { $0.value.contains("Reading 0%") })
        _ = try JSONEncoder().encode(list)
    }
    @Test func skeletonProducesFiniteGeometryAndChangesOnlyWhenTimeAdvances() throws {
        func sample(_ time: Double) throws -> Data {
            var list = DisplayList(width: 350, height: 100)
            UISkeleton.row(in: Rect(20, 20, 310, 36), at: time, into: &list)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return try encoder.encode(list)
        }
        #expect(try sample(0) == sample(.nan))
        #expect(try sample(0) != sample(0.2))
    }
}
