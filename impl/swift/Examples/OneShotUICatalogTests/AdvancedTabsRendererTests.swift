import Foundation
import CoreText
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct AdvancedTabsRendererTests {
    @Test func fixtureUsesActualTabRecordsAndLazyWeeklyDigestStateSurvivesReentry() {
        var state = UILibraryAdvancedTabsState()
        state.prepare(width: 294, viewportWidth: 334, at: 0, visible: false, reducedMotion: false)
        #expect(
            state.settings.selectedID == "Profile" && state.projects.selectedID == "Deployments")
        #expect(state.settingPanels.creationCount == 1 && state.projectPanels.creationCount == 1)
        let selected = state.select("Notifications", settings: true, at: 1)
        #expect(selected)
        state.prepare(width: 294, viewportWidth: 334, at: 1, visible: false, reducedMotion: false)
        state.toggleDigest(at: 1)
        #expect(state.settingPanels.value(for: "Notifications")?.digest == false)
        _ = state.select("Billing", settings: true, at: 2)
        state.prepare(width: 294, viewportWidth: 334, at: 2, visible: false, reducedMotion: false)
        _ = state.select("Notifications", settings: true, at: 3)
        state.prepare(width: 294, viewportWidth: 334, at: 3, visible: false, reducedMotion: false)
        #expect(
            state.settingPanels.creationCount == 3
                && state.settingPanels.value(for: "Notifications")?.digest == false)
        #expect(
            state.focusOrder == [
                "navigation.advanced.settings.tab.Notifications",
                "navigation.advanced.settings.digest",
                "navigation.advanced.projects.tab.Deployments",
            ])
    }
    @Test func scrollingInitializerReusesProductionGeometryWithoutAnOverflowMenu() {
        let frame = Rect(10, 20, 294, 36),
            layout = UITabStripLayout(scrolling: frame, count: 9, preferredExtent: 100, scroll: 680)
        #expect(
            layout.viewport == frame && layout.overflow.width == 0 && !layout.compact
                && layout.maximumScroll == 606 && layout.scroll == 606)
        #expect(layout.visibleRange.contains(8) && layout.viewport.contains(layout.row(8)))
        var navigation = UITabNavigation(
            ids: UILibraryAdvancedTabsState.projects.map(\.id), selectedID: "Settings")
        navigation.advance(at: 0, visible: false, reducedMotion: false)
        let local = UITabStripLayout(scrolling: Rect(0, 0, 294, 36), count: 9, preferredExtent: 100)
        navigation.prepare(frames: (0..<9).map { local.row($0) }, viewportLength: 294, at: 0)
        var list = DisplayList(width: 500, height: 100)
        UITabs.drawAdvanced(
            UILibraryAdvancedTabsState.projects, navigation: navigation, layout: layout, id: "p",
            label: "Project views", into: &list)
        #expect(
            !list.hits.contains {
                $0.accessibility.role == .popup || $0.accessibility.role == .menuItem
            })
        let allTabs = list.hits.filter { $0.accessibility.role == .tab }
        #expect(
            allTabs.count == 9
                && allTabs.allSatisfy {
                    $0.accessibility.hidden != true && $0.accessibility.enabled == true
                })
        #expect(
            allTabs.map(\.value) == UILibraryAdvancedTabsState.projects.map { "p.tab." + $0.id })
        #expect(
            allTabs.filter { $0.accessibility.only == true }.allSatisfy {
                !$0.acceptsInput && $0.rect.width == 0
            })
    }
    @Test func externalTabStopsSurviveWheelScrollingWithoutChangingRawAXRecords() {
        var state = UILibraryAdvancedTabsState()
        state.prepare(width: 294, viewportWidth: 334, at: 0, visible: false, reducedMotion: true)
        let selected = "navigation.advanced.projects.tab.Deployments"
        let scrolled = state.projects.scroll(by: 100_000, at: 1)
        #expect(scrolled)
        var list = DisplayList(width: 400, height: 600)
        state.draw(in: Rect(10, 10, 294, state.contentHeight), into: &list)
        let before = HitRegion(Rect(0, 0, 10, 10), .choose, "before"),
            after = HitRegion(Rect(0, 0, 10, 10), .choose, "after")
        let raw = [before] + list.hits + [after], rawSelected = raw.first { $0.value == selected }!
        #expect(
            rawSelected.accessibility.only == true && !rawSelected.acceptsInput
                && rawSelected.accessibility.role == .tab)
        let candidates = state.navigationCandidates(hits: raw)
        #expect(candidates.map(\.value) == raw.map(\.value))
        let external = UICompositeNavigation.collapsing(candidates, stops: [:]).filter {
            $0.acceptsInput && ($0.accessibility.role != .tab || $0.accessibility.checked == true)
        }
        let projects = external.filter { $0.value.hasPrefix("navigation.advanced.projects.tab.") }
        #expect(
            projects.count == 1 && projects.first?.value == selected
                && projects.first?.accessibility.role == .button)
        let index = external.firstIndex { $0.value == selected }!
        let forward = external.index(after: index), backward = external.index(before: index)
        #expect(
            external[forward].value == "after"
                && external[backward].value == "navigation.advanced.settings.tab.Profile")
        #expect(
            external[external.index(before: forward)].value == selected
                && external[external.index(after: backward)].value == selected)
        state.focusNavigationTarget(selected, at: 2)
        #expect(
            state.projects.focusedID == "Deployments" && state.projects.selectedID == "Deployments")
        let body = state.geometry(in: Rect(10, 10, 294, state.contentHeight))!.projectsList
        var revealed = DisplayList(width: 400, height: 600)
        state.draw(in: Rect(10, 10, 294, state.contentHeight), into: &revealed)
        let visible = UITabStripLayout(
            scrolling: body, count: 9,
            preferredExtent: state.projects.maximumScroll / 9 + body.width / 9,
            scroll: state.projects.scrollOffset)
        #expect(visible.viewport.contains(visible.row(2)))
        #expect(revealed.hits.first { $0.value == selected }?.accessibility.only != true)
        #expect(
            raw.first { $0.value == selected }?.accessibility.only == true
                && raw.first { $0.value == selected }?.accessibility.role == .tab)
    }
    @Test func nonclosableTabsKeepTheirFullRightEdgeClickableAndDisabledTabsAreReadOnly() {
        for vertical in [false, true] {
            let
                tabs = [
                    UITab("a", "First", closable: false), UITab("b", "Second", closable: false),
                ], frame = vertical ? Rect(20, 30, 150, 80) : Rect(20, 30, 294, 36),
                layout = UITabStripLayout(
                    scrolling: frame, count: 2, vertical: vertical,
                    preferredExtent: vertical ? 40 : 110)
            var navigation = UITabNavigation(
                ids: ["a", "b"], selectedID: "a", disabled: ["b"],
                orientation: vertical ? .vertical : .horizontal)
            navigation.advance(at: 0, visible: false, reducedMotion: false)
            let local = UITabStripLayout(
                scrolling: Rect(0, 0, frame.width, frame.height), count: 2, vertical: vertical,
                preferredExtent: vertical ? 40 : 110)
            navigation.prepare(
                frames: [local.row(0), local.row(1)],
                viewportLength: vertical ? frame.height : frame.width, at: 0)
            var list = DisplayList(width: 400, height: 150)
            UITabs.drawAdvanced(
                tabs, navigation: navigation, layout: layout, id: "tabs", label: "Tabs", into: &list
            )
            let a = list.hits.first { $0.value == "tabs.tab.a" }!,
                b = list.hits.first { $0.value == "tabs.tab.b" }!, row = layout.row(0)
            #expect(a.rect.contains(row.x + row.width - 0.25, row.y + row.height / 2))
            #expect(
                !b.acceptsInput && b.accessibility.role == .tab && b.accessibility.enabled == false)
        }
    }
    @Test func focusRingUsesActualHostFocusInsteadOfRememberedLogicalNavigationFocus() {
        var state = UILibraryAdvancedTabsState()
        state.prepare(width: 294, viewportWidth: 334, at: 0, visible: false, reducedMotion: false)
        _ = state.select("Notifications", settings: true, at: 1)
        state.prepare(width: 294, viewportWidth: 334, at: 1, visible: false, reducedMotion: false)
        #expect(state.settings.focusedID == "Notifications")
        for (focus, expected) in [
            ("navigation.advanced.settings.digest", 1), ("unrelated", 0),
            ("navigation.advanced.settings.tab.Notifications", 1),
        ] {
            var list = DisplayList(width: 400, height: 600)
            state.draw(in: Rect(10, 10, 294, state.contentHeight), focused: focus, into: &list)
            let rings = list.commands.filter {
                if case .roundedStroke(_, _, _, let ink) = $0 { return ink.role == .accent }
                return false
            }
            #expect(rings.count == expected)
        }
    }
    @Test func sourcePanelsAndAllTabCaptionsFitWithValidAXContainersAndBalancedClips() {
        for (width, viewport) in [(294.0, 334.0), (294.0, 444.0), (444.0, 484.0)] {
            for coarse in [false, true] {
                var state = UILibraryAdvancedTabsState()
                state.prepare(
                    width: width, viewportWidth: viewport, coarse: coarse, at: 0, visible: false,
                    reducedMotion: false)
                for id in UILibraryAdvancedTabsState.settings.map(\.id) {
                    _ = state.select(id, settings: true, at: 0)
                    state.prepare(
                        width: width, viewportWidth: viewport, coarse: coarse, at: 0,
                        visible: false, reducedMotion: false)
                    let bounds = Rect(10, 20, width, state.contentHeight - state.bodyOffset - 20)
                    var list = DisplayList(width: 600, height: 800)
                    state.draw(in: bounds, into: &list)
                    #expect(list.hits.allSatisfy { bounds.contains($0.rect) })
                    let groups = Set(
                        list.hits.filter { $0.accessibility.role == .group }.map(\.value))
                    #expect(
                        list.hits.allSatisfy {
                            $0.accessibility.parentID.map { groups.contains($0) } ?? true
                        })
                    for command in list.commands {
                        if case .text(let rect, let text, let size, _, let mono) = command,
                            UILibraryAdvancedTabsState.settings.contains(where: { $0.title == text }
                            )
                        {
                            let line = CTLineCreateWithAttributedString(
                                TextTypography.attributed(
                                    [StyledTextRun(text, .text)], size: size, mono: mono))
                            #expect(
                                rect.width + 0.001
                                    >= CTLineGetTypographicBounds(line, nil, nil, nil))
                        }
                    }
                    var clips = 0
                    for command in list.commands {
                        if case .clip = command { clips += 1 }
                        if case .clipRounded = command { clips += 1 }
                        if case .unclip = command { clips -= 1 }
                        #expect(clips >= 0)
                    }
                    #expect(clips == 0)
                }
            }
        }
    }
    @Test func headerAndPanelMeasurementAreCachedAcrossPageScrollingAndHiddenFrames() {
        var state = UILibraryAdvancedTabsState()
        state.prepare(width: 294, viewportWidth: 334, at: 0, visible: false, reducedMotion: false)
        let revision = state.layoutRevision, settingsRevision = state.settings.layoutRevision,
            projectsRevision = state.projects.layoutRevision,
            panelRevision = state.settingPanels.value(for: "Profile")!.layoutRevision
        for i in 1...500 {
            state.prepare(
                width: 294, viewportWidth: 334, at: Double(i), visible: false, reducedMotion: false)
            _ = state.geometry(in: Rect(10, Double(i), 294, 500))
        }
        #expect(
            state.layoutRevision == revision && state.settings.layoutRevision == settingsRevision
                && state.projects.layoutRevision == projectsRevision
                && state.settingPanels.value(for: "Profile")?.layoutRevision == panelRevision)
    }
}
