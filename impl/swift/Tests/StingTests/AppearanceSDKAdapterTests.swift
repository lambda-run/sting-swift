import Foundation
import Testing
import OneShotUI
import StingProtocol
import StingRender

struct AppearanceSDKAdapterTests {
    @Test func unknownKeysStillThrowWorkspaceErrorWithTheirFullSettingsPath() throws {
        struct Nested: Decodable { let appearance: Appearance }
        do {
            _ = try JSONDecoder().decode(
                Nested.self, from: Data(#"{"appearance":{"glassOpactiy":0.5}}"#.utf8))
            Issue.record("An unknown appearance setting must be rejected")
        } catch WorkspaceError.invalid(let message) {
            #expect(message == "Unknown setting: appearance.glassOpactiy")
        } catch {
            Issue.record("Expected the original WorkspaceError, received \(error)")
        }
        // Strict validation must run before the Core decoder sees invalid values.
        do {
            _ = try JSONDecoder().decode(
                Appearance.self, from: Data(#"{"typo":true,"theme":23}"#.utf8))
            Issue.record("Unknown keys must win over value decoding")
        } catch WorkspaceError.invalid(let message) {
            #expect(message == "Unknown setting: typo")
        } catch {
            Issue.record("Strict key validation ran too late: \(error)")
        }
    }
    @Test func rootAndSDKShareTheOriginalFlatSchemaIncludingLegacyKeys() throws {
        let bytes = Data(
            #"{"theme":"glass","glass":true,"rounded":false,"roundedPanes":false,"paneGap":12,"outerPadding":16,"sidebarWidth":240,"sidebarPlacement":"right","textScale":1.25,"glassBlur":false,"glassOpacity":0.61,"glassBlurAmount":0.42,"glassRefreshRate":120,"glassNativeBlur":true,"showsWindowFPS":false,"previousTheme":"mirage"}"#
                .utf8)
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var root = try decoder.decode(Appearance.self, from: bytes)
        var core = try decoder.decode(UIAppearanceValues.self, from: bytes)
        #expect(try encoder.encode(root) == encoder.encode(core))
        let object = try #require(
            JSONSerialization.jsonObject(with: encoder.encode(root)) as? [String: Any])
        #expect(
            Set(object.keys)
                == Set([
                    "theme", "glass", "rounded", "roundedPanes", "paneGap", "outerPadding",
                    "sidebarWidth", "sidebarPlacement", "textScale", "glassBlur", "glassOpacity",
                    "glassBlurAmount", "glassRefreshRate", "glassNativeBlur", "showsWindowFPS",
                    "previousTheme",
                ]))
        root.migrateLegacyGlass()
        core.migrateLegacyGlass()
        root.setGlassBlurAmount(0.25)
        core.setGlassBlurAmount(0.25)
        root.adjustGlassOpacity(by: -0.2)
        core.adjustGlassOpacity(by: -0.2)
        root.adjustTextScale(by: 0.1)
        core.adjustTextScale(by: 0.1)
        #expect(try encoder.encode(root) == encoder.encode(core))
        #expect(
            root.resolve(.panel, reduceTransparency: false)
                == core.resolve(.panel, reduceTransparency: false))
        #expect(root.inlineBackdropBlurRadius(reduceTransparency: false) == 10)
        #expect(try decoder.decode(Appearance.self, from: encoder.encode(root)) == root)
        #expect(try encoder.encode(Appearance()) == encoder.encode(UIAppearanceValues()))
    }
    @Test func aliasesRetainCommandsAndMutableValueSemantics() {
        for theme in ColorTheme.allCases {
            #expect(ColorTheme(commandID: theme.commandID) == theme)
        }
        #expect(ColorTheme(commandID: .sidebar) == nil)
        var original = Appearance()
        original.theme = .paper
        var copy = original
        copy.theme = .mirage
        copy.sidebarPlacement = .right
        copy.glass = true
        #expect(original.theme == .paper && original.sidebarPlacement == .left && !original.glass)
        #expect(copy.theme == .mirage && copy.sidebarPlacement == .right && copy.glass)
        #expect(Appearance.paneGapRange == UIAppearanceValues.paneGapRange)
        #expect(Appearance.outerPaddingRange == UIAppearanceValues.outerPaddingRange)
        #expect(Appearance.sidebarWidthRange == UIAppearanceValues.sidebarWidthRange)
        #expect(Appearance.textScaleRange == UIAppearanceValues.textScaleRange)
        #expect(GlassMaterial.opacityRange == UIGlassMaterial.opacityRange)
    }
    @Test func fpsSwitchEditsThePersistedHUDState() throws {
        let row = try #require(AppearanceSettings.definitions.first { $0.id == AppearanceSettings.showFPS.id })
        guard case .segments = row.control else { Issue.record("Expected a segmented FPS switch"); return }
        var settings = UserSettings()
        #expect(row.choices(in: settings).map(\.title) == ["None", "Simple", "Graph"])
        for mode in ["graph", "none", "simple"] {
            try row.apply(.select(mode), in: &settings)
            settings = try JSONDecoder().decode(UserSettings.self, from: JSONEncoder().encode(settings))
            #expect(row.choices(in: settings).filter(\.selected).map(\.id) == [mode])
            #expect(settings.appearance.displaysFPS == (mode != "none"))
            #expect(settings.appearance.frameCounterDetail == (mode == "simple" ? .fps : .graph))
        }
    }
    @Test func fpsDetailPreservesLegacyVisibilityAndRoundTrips() throws {
        var appearance = try JSONDecoder().decode(Appearance.self, from: Data(#"{"showsWindowFPS":false}"#.utf8))
        #expect(!appearance.displaysFPS)
        #expect(appearance.frameCounterDetail == .timings)
        appearance.frameCounterDetail = .graph
        let saved = try JSONEncoder().encode(appearance)
        #expect(try JSONDecoder().decode(Appearance.self, from: saved) == appearance)
    }

}
