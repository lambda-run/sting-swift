import Foundation
import Testing
import StingProtocol
import StingRender
import OneShotUICatalogSupport

struct TabStripComponentTests {
    @Test(arguments: [52.5, 100, 160, 420])
    func selectedTabsFitTheirViewportAndCompactStripsExposeAllTabs(width: Double) throws {
        let tabs = (0..<12).map { UITab("t\($0)", "Document \($0)") }
        let frame = Rect(17.5, 31.5, width, 30)
        let initial = UITabStripLayout(in: frame, count: tabs.count)
        let layout = UITabStripLayout(in: frame, count: tabs.count, scroll: initial.revealing(11))
        var list = DisplayList(width: 600, height: 150)
        UITabs.draw(tabs, selectedID: "t11", layout: layout,
            selectAction: .tabSelect, closeAction: .tabClose, overflowAction: .tabList, overflowValue: "owner", into: &list)
        if layout.compact {
            let chooser = try #require(list.hits.first)
            #expect(chooser.action == .tabList && chooser.accessibility.role == .popup)
            #expect(chooser.accessibility.label?.contains("Document 11") == true)
        } else {
            #expect(layout.viewport.contains(layout.row(11)))
            #expect(
                list.hits.contains {
                    $0.accessibility.role == .tab && $0.accessibility.checked == true
                        && $0.value == "t11"
                })
        }
        for hit in list.hits { #expect(frame.contains(hit.rect)) }
    }
    @Test func paneDefaultRevealAndExplicitManualScrollAreIndependent() {
        var pane = Pane(id: "main")
        for i in 0..<18 { pane.open("n\(i)") }
        let body = Rect(10, 60, 450, 280)
        let automatic = PaneTabsLayout(pane: pane, content: body)
        #expect(automatic.scroll > 0 && automatic.viewport.contains(automatic.tabRect(17)))
        let manual = PaneTabsLayout(pane: pane, content: body, scroll: 0)
        #expect(
            manual.scroll == 0 && manual.tabRect(17).x > manual.viewport.x + manual.viewport.width)
        pane.tabPlacement = .vertical
        let vertical = PaneTabsLayout(pane: pane, content: body)
        #expect(vertical.viewport.contains(vertical.tabRect(17)))
        #expect(vertical.tabs.overflow.height > 0)
    }
    @Test func movingUnderlineDoesNotMoveTabActionsOrSelectionMetadata() throws {
        let tabs = UILibrary.demoTabs,
            layout = UITabStripLayout(in: Rect(20, 30, 500, 36), count: 3, preferredExtent: 114)
        var list = DisplayList(width: 600, height: 150)
        UITabs.draw(tabs, selectedID: "tab.2", layout: layout, selectionPosition: 52.5,
            selectAction: .tabSelect, closeAction: .tabClose, overflowAction: .tabList, into: &list)
        let selected = try #require(list.hits.first { $0.value == "tab.2" })
        #expect(selected.accessibility.checked == true && selected.rect.x == 248)
        #expect(
            list.commands.contains {
                if case .rounded(let r, _, let ink) = $0 {
                    return r.height == 2 && r.x == 80.5 && ink.role == .text
                }
                return false
            })
        let copy = try JSONDecoder().decode(DisplayList.self, from: JSONEncoder().encode(list))
        #expect(copy.hits.first { $0.value == "tab.2" }?.accessibility.role == .tab)
    }
    @Test func scrolledCloseTargetsAreUsableAndDoNotCoverOverflow() {
        let tabs = (0..<12).map { UITab("t\($0)", "Document \($0)") }
        for scroll in [0.0, 139, 159, 321] {
            let layout = UITabStripLayout(
                in: Rect(10, 10, 350, 30), count: tabs.count, scroll: scroll)
            var list = DisplayList(width: 400, height: 100)
            UITabs.draw(tabs, selectedID: "t2", layout: layout,
                selectAction: .tabSelect, closeAction: .tabClose, overflowAction: .tabList, overflowValue: "menu", into: &list)
            for hit in list.hits where hit.action == .tabClose {
                #expect(
                    hit.rect.width >= 18 && hit.rect.height >= 18
                        && layout.viewport.contains(hit.rect))
                #expect(hit.rect.clipped(to: layout.overflow).width == 0)
            }
        }
    }
    @Test func shortNavigationKeepsTheSelectedFilterAndSettingsAccessible() throws {
        let rect = Rect(20, 40, 180, 160),
            initial = WorkspaceNavigation.Layout(in: Rect(20, 40, 180, 160))
        let scroll = initial.list.revealing(WorkspaceNavigation.index(of: .files))
        let layout = WorkspaceNavigation.Layout(in: rect, scroll: scroll)
        var list = DisplayList(width: 240, height: 250)
        WorkspaceNavigation.draw(selected: .files, in: rect, scroll: scroll, into: &list)
        let selected = try #require(
            list.hits.first { $0.action == .nav && $0.accessibility.checked == true })
        #expect(selected.accessibility.label == "Artifacts" && selected.accessibility.role == .radio)
        #expect(layout.body.contains(selected.rect))
        let settings = try #require(list.hits.first { $0.action == .settings })
        #expect(settings.rect == layout.settings)
        #expect(settings.rect.clipped(to: layout.body).height == 0)
        #expect(
            list.commands.contains {
                if case .rounded(let rect, _, let ink) = $0 {
                    return rect.width == 2 && ink.role == .muted
                }
                return false
            })
        #expect(WorkspaceNavigation.moved(from: .all, by: -10) == .all)
        #expect(WorkspaceNavigation.moved(from: .all, by: Int.max) == .files)
    }
    @Test func inheritedTabAndNavigationChromeDoesNotAddPaneTintLayers() {
        let tabs = UILibrary.demoTabs
        var list = DisplayList(width: 500, height: 500)
        UITabs.draw(
            tabs, selectedID: "tab.1",
            layout: UITabStripLayout(
                in: Rect(0, 0, 180, 250), count: 3, vertical: true, preferredExtent: 30),
            selectAction: .tabSelect, closeAction: .tabClose, overflowAction: .tabList, into: &list)
        WorkspaceNavigation.draw(selected: .all, in: Rect(200, 0, 220, 400), into: &list)
        #expect(
            !list.commands.contains { command in
                if case .fill(_, let ink) = command {
                    return ink.role == .panel || ink.role == .background
                }
                if case .rounded(_, _, let ink) = command {
                    return ink.role == .panel || ink.role == .background
                }
                return false
            })
    }
}
