import Foundation
import Testing
import StingRender

@Suite struct SearchAndSettingsTests {
    @Test func searchUsesAllWordsInAnyOrderAndTreatsPunctuationLiterally() {
        #expect(SearchQuery(" pane   close ").score(title: "Close Active Pane") != nil)
        #expect(SearchQuery("pane close").score(title: "Split Pane Right") == nil)
        #expect(SearchQuery("cafe").score(title: "Open Café") != nil)
        #expect(SearchQuery("[draft]").score(title: "Open [draft]") != nil)
        #expect(SearchQuery(".*").score(title: "Open anything") == nil)
        #expect(SearchQuery("\n  \t").isEmpty)
    }
    @Test func exactAndPrefixTitlesRankAheadOfMetadata() throws {
        let query = SearchQuery("theme")
        let exact = try #require(query.score(title: "Theme"))
        let prefix = try #require(query.score(title: "Theme: Light"))
        let word = try #require(query.score(title: "Choose a theme"))
        let metadata = try #require(query.score(title: "Appearance", keywords: ["theme"]))
        #expect(exact < prefix && prefix < word && word < metadata)
        #expect(
            SearchQuery("colour").score(title: "Theme", keywords: ["colour", "palette"]) != nil)
    }
    @Test func groupedSettingsClampOnResizeAndOnlyKeepMatchingGroups() {
        let definitions = GeneralSettings.definitions
        let small = SettingsListLayout(
            definitions: definitions, viewport: Rect(16, 104, 668, 300), offset: 10_000)
        #expect(small.offset == small.maximumOffset && small.offset > 0)
        let large = SettingsListLayout(
            definitions: definitions, viewport: Rect(16, 104, 668, 4_000), offset: small.offset)
        #expect(large.offset == 0)
        #expect(large.rows.count == definitions.count)
        let matches = definitions.filter { $0.matches("column dividers") }
        let filtered = SettingsListLayout(
            definitions: matches, viewport: small.viewport, offset: small.offset)
        #expect(filtered.rows.count == 1 && filtered.headers.count == 1 && filtered.offset == 0)
        #expect(filtered.headers[0].group == GeneralSettings.group)
        let empty = SettingsListLayout(definitions: [], viewport: small.viewport, offset: .infinity)
        #expect(empty.rows.isEmpty && empty.headers.isEmpty && empty.offset == 0)
    }
    @Test(arguments: [100.0, 300, 420, 800])
    func keyboardRevealUsesTheSameFramesAsSettingsDrawing(height: Double) throws {
        let viewport = Rect(16, 104, 668, height)
        for definition in GeneralSettings.definitions {
            let layout = SettingsListLayout(
                definitions: GeneralSettings.definitions, viewport: viewport)
            let offset = layout.offset(revealing: definition.id)
            let revealed = SettingsListLayout(
                definitions: GeneralSettings.definitions, viewport: viewport, offset: offset)
            let row = try #require(revealed.rows.first { $0.definition.id == definition.id })
            #expect(revealed.contains(row))
        }
    }
    @Test func categoriesIsolatePreferencesAndSearchCrossesCategoryBoundaries() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        #expect(
            registry.groups.map(\.title) == [
                "Appearance", "Layout", "Workspace", "Voice", "Agent Behavior",
            ])
        #expect(registry.definitions(in: GeneralSettings.agentGroup).map(\.id) == [
            GeneralSettings.approval.id, GeneralSettings.autoQueue.id,
        ])
        #expect(
            registry.definitions(in: AppearanceSettings.layoutGroup).map(\.id) == [
                AppearanceSettings.roundedPanes.id, AppearanceSettings.paneGap.id,
                AppearanceSettings.outerPadding.id,
            ])
        #expect(
            registry.definitions(in: GeneralSettings.group).allSatisfy {
                $0.id != GeneralSettings.voice.id && $0.id != GeneralSettings.approval.id
            })
        #expect(
            registry.definitions(in: AppearanceSettings.group, matching: "dictation").map(\.id) == [
                GeneralSettings.voice.id, GeneralSettings.typingAccessID,
                GeneralSettings.cleanup.id, GeneralSettings.dictationPrompt.id,
                GeneralSettings.customPrompt.id,
            ])
        #expect(
            registry.definitions(in: GeneralSettings.voiceGroup, matching: "padding").count == 2)
        #expect(
            registry.definitions(in: GeneralSettings.voiceGroup, matching: "  ").map(\.id) == [
                GeneralSettings.voice.id, GeneralSettings.typingAccessID,
                GeneralSettings.microphone.id, GeneralSettings.cleanup.id,
                GeneralSettings.dictationPrompt.id, GeneralSettings.customPrompt.id,
                GeneralSettings.diarization.id,
            ])
        #expect(registry.definitions(in: nil).count == GeneralSettings.definitions.count)
        #expect(registry.definitions(in: nil, matching: "no-such-preference").isEmpty)
    }
    @Test func categoryWithoutHeadersStillRevealsAndClampsEverySetting() throws {
        let registry = try SettingsRegistry(GeneralSettings.definitions)
        let definitions = registry.definitions(in: AppearanceSettings.group)
        let viewport = Rect(220, 164, 624, 100)
        let layout = SettingsListLayout(
            definitions: definitions, viewport: viewport, showsHeaders: false)
        #expect(layout.headers.isEmpty)
        #expect(
            layout.contentHeight == SettingsListLayout.topInset + Double(definitions.count)
                * SettingsListLayout.rowStride)
        for definition in definitions {
            let revealed = SettingsListLayout(
                definitions: definitions, viewport: viewport,
                offset: layout.offset(revealing: definition.id), showsHeaders: false)
            #expect(
                revealed.contains(
                    try #require(revealed.rows.first { $0.definition.id == definition.id })))
        }
    }
    @Test func searchEditorAndClearTargetCannotOverlap() throws {
        for width in [280.0, 364, 546] {
            for hasQuery in [false, true] {
                var list = DisplayList(width: width + 48, height: 100)
                let frame = Rect(24, 20, width, 36)
                let editor = UIControls.search(
                    in: frame, hasQuery: hasQuery, focused: true, into: &list)
                #expect(editor.width > 0 && editor.height == 22)
                #expect(
                    frame.contains(editor.x, editor.y)
                        && frame.contains(editor.x + editor.width, editor.y + editor.height))
                if hasQuery {
                    let clear = try #require(list.hits.first)
                    #expect(clear.accessibility.label == "Clear search")
                    #expect(editor.x + editor.width < clear.rect.x)
                } else {
                    #expect(list.hits.isEmpty)
                }
            }
        }
    }
}
