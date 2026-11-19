import Foundation
import Testing
import StingProtocol
import StingRender

struct SettingDefinitionTests {
    @Test func textSizeIsBoundedSavedAndResettable() throws {
        var appearance = Appearance()
        appearance.adjustTextScale(by: 0.1)
        #expect(appearance.textScale == 1.1)
        appearance.adjustTextScale(by: -0.1)
        #expect(appearance.textScale == 1)
        appearance.adjustTextScale(by: 100)
        #expect(appearance.textScale == 2)
        appearance.adjustTextScale(by: -100)
        #expect(appearance.textScale == 0.75)
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        let setting = try #require(registry[AppearanceSettings.textSize.id])
        #expect(setting.matches("font size"))
        var settings = UserSettings()
        try AppearanceSettings.textSize.set(1.4, in: &settings)
        let restored = try JSONDecoder().decode(
            UserSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.appearance.textScale == 1.4)
        #expect(setting.numberValue(in: settings) == 1.4)
        #expect(
            try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8)).appearance.textScale
                == 1)
        for invalid in [Double.nan, .infinity, 0.1, 3] {
            #expect(throws: (any Error).self) {
                try AppearanceSettings.textSize.set(invalid, in: &settings)
            }
        }
        try setting.apply(.reset, in: &settings)
        #expect(settings.appearance.textScale == 1)
    }

    @Test func treeColumnDividersAreSearchableAndIndependentOfTreeGuides() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        let setting = try #require(registry[GeneralSettings.treeColumnDividers.id])
        #expect(setting.matches("column lines"))
        #expect(setting.matches("vertical dividers"))
        var settings = try JSONDecoder().decode(
            UserSettings.self, from: Data(#"{"treeGuides":false}"#.utf8))
        #expect(!settings.treeColumnDividers)
        try setting.apply(.toggle, in: &settings)
        #expect(settings.treeColumnDividers && !settings.treeGuides)
        let restored = try JSONDecoder().decode(
            UserSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.treeColumnDividers && !restored.treeGuides)
        try setting.apply(.reset, in: &settings)
        #expect(!settings.treeColumnDividers && !settings.treeGuides)
    }

    @Test func paddingSearchFindsDistinctCanonicalAppearanceSettings() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        let matches = registry.definitions.filter { $0.matches("padding") }
        #expect(
            Set(matches.map(\.id)) == [
                AppearanceSettings.outerPadding.id, AppearanceSettings.paneGap.id,
            ])
        #expect(
            registry.definitions.filter { $0.matches("window padding") }.map(\.id) == [
                AppearanceSettings.outerPadding.id
            ])
        #expect(
            registry.definitions.filter { $0.matches("pane gap") }.map(\.id) == [
                AppearanceSettings.paneGap.id
            ])
        #expect(
            registry.definitions.filter { $0.matches("frosted") }.map(\.id) == [
                AppearanceSettings.blur.id
            ])
    }

    @Test func windowPaddingRoundTripsIndependentlyOfPaneSpacing() throws {
        var settings = UserSettings()
        try AppearanceSettings.outerPadding.set(20, in: &settings)
        try AppearanceSettings.paneGap.set(4, in: &settings)
        let restored = try JSONDecoder().decode(
            UserSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.appearance.outerPadding == 20)
        #expect(restored.appearance.paneGap == 4)
        let legacy = try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8))
        #expect(legacy.appearance.outerPadding == Appearance().outerPadding)
        #expect(throws: (any Error).self) {
            try AppearanceSettings.outerPadding.set(49, in: &settings)
        }
        #expect(settings.appearance.outerPadding == 20)
    }

    @Test func blurUpdateRateIsSearchableAndPersistsTheSelectedCaptureLimit() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        let setting = try #require(registry[AppearanceSettings.blurRefreshRate.id])
        #expect(setting.group == AppearanceSettings.group)
        #expect(setting.matches("blur capture rate"))
        #expect(setting.matches("blur update rate"))
        #expect(setting.matches("blur refresh rate"))
        #expect(setting.title == GlassControl.refresh.title)
        var settings = UserSettings()
        #expect(setting.choices(in: settings).map(\.id) == ["30", "60", "120"])
        #expect(setting.choices(in: settings).filter(\.selected).map(\.id) == ["60"])
        try setting.apply(.select("120"), in: &settings)
        let restored = try JSONDecoder().decode(
            UserSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.appearance.blurRefreshRate == .adaptive)
        #expect(restored.appearance.blurRefreshRate.captureLimit(displayMaximum: 144) == 120)
        #expect(restored.appearance.blurRefreshRate.captureLimit(displayMaximum: 60) == 60)
    }

    @Test func typedAndErasedEditsPreserveIndependentFieldsAndJSONSchema() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        var settings = UserSettings()
        settings.appearance.glass = true
        let roundedWindows = try #require(registry[AppearanceSettings.roundedWindows.id])
        try roundedWindows.apply(.toggle, in: &settings)
        #expect(!settings.appearance.rounded && settings.appearance.roundedPanes)
        #expect(settings.appearance.glass)
        try AppearanceSettings.paneGap.set(14, in: &settings)
        let encoded = try JSONEncoder().encode(settings)
        let restored = try JSONDecoder().decode(UserSettings.self, from: encoded)
        #expect(restored.appearance == settings.appearance)
        let object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(object["definitions"] == nil)
        let appearance = try #require(object["appearance"] as? [String: Any])
        #expect(appearance["rounded"] as? Bool == false)
        #expect(appearance["paneGap"] as? Double == 14)
    }

    @Test func unsupportedEditsAndInvalidJSONNeverChangeTheValue() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        let theme = try #require(registry[AppearanceSettings.theme.id])
        var settings = UserSettings()
        try theme.apply(.select(ColorTheme.paper.rawValue), in: &settings)
        #expect(
            theme.choices(in: settings).filter(\.selected).map(\.id) == [ColorTheme.paper.rawValue])
        #expect(throws: (any Error).self) { try theme.apply(.select("unknown"), in: &settings) }
        #expect(throws: (any Error).self) { try theme.apply(.toggle, in: &settings) }
        #expect(throws: (any Error).self) {
            try AppearanceSettings.theme.setJSON(Data("\"glass\"".utf8), in: &settings)
        }
        #expect(throws: (any Error).self) {
            try GeneralSettings.hiddenFiles.setJSON(Data("\"true\"".utf8), in: &settings)
        }
        #expect(throws: (any Error).self) {
            try AppearanceSettings.paneGap.set(.nan, in: &settings)
        }
        #expect(settings.appearance.theme == .paper)
        #expect(
            !settings.showHiddenFiles
                && settings.appearance.paneGap == UserSettings().appearance.paneGap)
    }

    @Test func numberAdjustmentsClampAndResetToTheDocumentDefault() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        let gap = try #require(registry[AppearanceSettings.paneGap.id])
        var settings = UserSettings()
        try gap.apply(.adjust(100), in: &settings)
        #expect(settings.appearance.paneGap == AppearanceSettings.paneGapRange.upperBound)
        try gap.apply(.adjust(-100), in: &settings)
        #expect(settings.appearance.paneGap == AppearanceSettings.paneGapRange.lowerBound)
        try gap.apply(.reset, in: &settings)
        #expect(settings.appearance.paneGap == UserSettings().appearance.paneGap)
        #expect(throws: (any Error).self) { try gap.apply(.adjust(.infinity), in: &settings) }
    }

    @Test func contributionsNeedNoNewSettingSpecificUIBranch() throws {
        let contributed = SettingDefinition<Bool>(
            id: .init(rawValue: "example.guides"), title: "Example guides",
            read: { $0.treeGuides }, write: { $0.treeGuides = $1 }
        ).toggle()
        let registry = try SettingsRegistry(GeneralSettings.definitions + [contributed])
        var settings = UserSettings()
        try #require(registry[contributed.id]).apply(.toggle, in: &settings)
        #expect(!settings.treeGuides)
        #expect(registry.groups.contains(contributed.group))
        #expect(throws: (any Error).self) { try SettingsRegistry([contributed, contributed]) }
        let malformed = SettingDefinition<Bool>(
            id: .init(rawValue: "example..guides"), title: "Malformed",
            read: { $0.treeGuides }, write: { $0.treeGuides = $1 }
        ).toggle()
        #expect(throws: (any Error).self) { try SettingsRegistry([malformed]) }
    }
    @Test func dictationPromptsAndCustomTextAreEditableAndResettable() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        let prompt = try #require(registry[GeneralSettings.dictationPrompt.id])
        let custom = try #require(registry[GeneralSettings.customPrompt.id])
        var settings = UserSettings()
        #expect(prompt.choices(in: settings).count == 3)
        try prompt.apply(.select("custom"), in: &settings)
        try custom.apply(.text("Use paragraphs.\nKeep names."), in: &settings)
        #expect(settings.dictationPrompt == .custom)
        #expect(settings.dictationCustomPrompt == "Use paragraphs.\nKeep names.")
        try custom.apply(.reset, in: &settings)
        try prompt.apply(.reset, in: &settings)
        #expect(settings.dictationCustomPrompt.isEmpty)
        #expect(settings.dictationPrompt == .cleanup)
        let legacy = try JSONDecoder().decode(UserSettings.self, from: Data("{}".utf8))
        #expect(legacy.dictationPrompt == .cleanup && legacy.dictationCustomPrompt.isEmpty)
    }

    @Test func microphoneChoicesPersistUIDsAndCleanupIsOptional() throws {
        let definition = GeneralSettings.microphone.choices([
            GeneralSettings.automaticMicrophone,
            SettingOption(id: "builtin-uid", title: "MacBook microphone", value: "builtin-uid"),
        ])
        var settings = UserSettings()
        #expect(definition.choices(in: settings).first?.selected == true)
        #expect(settings.voiceCleanup == .off)
        try definition.apply(.select("builtin-uid"), in: &settings)
        #expect(settings.voiceInputDeviceUID == "builtin-uid")
        try definition.apply(.reset, in: &settings)
        #expect(settings.voiceInputDeviceUID.isEmpty)
    }

    @Test func typingPermissionIsAnIndependentSystemAction() throws {
        let definition = GeneralSettings.typingAccess(granted: false)
        #expect(definition.id != GeneralSettings.voice.id)
        #expect(definition.label(in: UserSettings()) == "Request permission…")
        #expect(
            GeneralSettings.typingAccess(granted: true).label(in: UserSettings())
                == "Manage permission…")
        guard case .action(let command) = definition.control else {
            Issue.record("Typing permission must be a system action, not a stored toggle")
            return
        }
        #expect(command == .voiceTypingAccess)
        var settings = UserSettings()
        #expect(throws: (any Error).self) { try definition.apply(.toggle, in: &settings) }
    }

}
