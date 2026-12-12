import Foundation
import Testing
import StingProtocol
import StingRender

struct OpenViewsComponentTests {
    private func fixture(count: Int = 30) -> (CanvasState, WorkspaceIndex) {
        var pane = Pane(id: "files")
        let nodes = (0..<count).map {
            ResourceNode(
                id: "n\($0)", title: $0 == 2 ? "Café launch review" : "Document \($0)",
                content: .note(body: ""))
        }
        for node in nodes { pane.open(node.id) }
        var browser = Pane(id: "browser", content: .tree)
        browser.navigationMode = .openViews
        var state = CanvasState()
        state.sidebar = false
        state.panes = .split(.horizontal, 0.4, .leaf(browser), .leaf(pane))
        state.activePane = "browser"
        return (state, WorkspaceIndex(.init(nodes: nodes)))
    }
    @Test func filteringKeepsPaneGroupsAndExactTabIdentities() {
        var (state, index) = fixture()
        state.openViewsQuery = "review cafe"
        let projection = OpenViewsProjection(state: state, index: index)
        #expect(projection.tabs.count == 1)
        #expect(projection.tabs.first?.title == "Café launch review")
        #expect(projection.tabs.first?.target?.paneID == "files")
        #expect(projection.entries.first?.title == "Pane 2 · 1 view")
        state.openViewsQuery = "pane 2 document"
        #expect(OpenViewsProjection(state: state, index: index).tabs.count == 29)
        state.openViewsQuery = "no matching view"
        #expect(OpenViewsProjection(state: state, index: index).entries.isEmpty)
    }
    @Test func projectionCacheIgnoresContentScrollingButTracksListChanges() {
        var (state, _) = fixture()
        let key = OpenViewsProjection.Key(state: state, revision: 1)
        state.panes = state.panes.updating("files") {
            $0.saveScroll(450)
            $0.activeTabID = $0.tabs.first?.id
        }
        #expect(key == OpenViewsProjection.Key(state: state, revision: 1))
        #expect(key != OpenViewsProjection.Key(state: state, revision: 2))
        state.openViewsQuery = "cafe"
        #expect(key != OpenViewsProjection.Key(state: state, revision: 1))
        state.openViewsQuery = ""
        state.panes = state.panes.updating("files") { $0.closeTab($0.tabs.last!.id) }
        #expect(key != OpenViewsProjection.Key(state: state, revision: 1))
    }
    @Test func cursorMovementDoesNotMutateActivationAndClampsAtBothEnds() {
        let (state, index) = fixture()
        let projection = OpenViewsProjection(state: state, index: index)
        let active = state.panes.leaves.map(\.activeTabID)
        let first = projection.moved(from: nil, by: 1)
        #expect(first == projection.tabs.first?.id)
        #expect(projection.moved(from: nil, by: -1) == projection.tabs.last?.id)
        #expect(projection.moved(from: first, by: -1000) == first)
        #expect(projection.moved(from: first, by: Int.max) == projection.tabs.last?.id)
        #expect(state.panes.leaves.map(\.activeTabID) == active)
        #expect(index.node("n2")?.title == "Café launch review")
    }
    @Test func keyboardRevealAndVirtualRangesIncludeTheLastFilteredRow() throws {
        let (state, index) = fixture(count: 100)
        let projection = OpenViewsProjection(state: state, index: index),
            body = Rect(20, 90, 300, 135)
        let last = try #require(projection.tabs.last)
        let scroll = projection.revealing(last.id, scroll: 0, in: body)
        #expect(scroll > 0)
        let visible = projection.visibleIndices(scroll: scroll, height: body.height)
        let lastIndex = try #require(projection.byID[last.id])
        #expect(visible.count <= 6 && visible.contains(lastIndex))
        #expect(
            projection.clampedScroll(.greatestFiniteMagnitude, in: body) == projection.height
                - body.height)
        #expect(projection.visibleIndices(scroll: 0, height: 0).isEmpty)
    }
    @Test(arguments: [160.0, 280, 600])
    func headerAndAnimatedRowsHaveSeparateClippedTargets(width: Double) throws {
        var (state, index) = fixture()
        state.openViewsProjection = OpenViewsProjection(state: state, index: index)
        let projection = try #require(state.openViewsProjection)
        let viewport = Rect(20, 50, width, 240),
            geometry = OpenViewsLayout(in: Rect(20, 50, width, 240))
        state.openViewsCursor = projection.tabs.first?.id
        state.openViewsRowPositions[projection.tabs.first!.id] = 75.5
        var list = DisplayList(width: 800, height: 350)
        OpenViewsLayout.draw(
            state: state, index: index, paneID: "browser", in: viewport, scroll: 12, into: &list)
        #expect(
            list.commands.contains {
                if case .roundedStroke(_, _, 1.5, let ink) = $0 { return ink.role == .accent }
                return false
            })
        for hit in list.hits {
            #expect(hit.rect == hit.rect.clipped(to: viewport))
            if [.tabSelect, .tabClose, .focusPane].contains(hit.action) {
                #expect(hit.rect == hit.rect.clipped(to: geometry.body))
            }
        }
        let search = try #require(list.hits.first { $0.action == .openViewsSearch })
        #expect(search.rect.y + search.rect.height <= geometry.body.y)
        var depth = 0
        for command in list.commands {
            switch command {
            case .clip, .clipRounded: depth += 1
            case .unclip: depth -= 1
            default: break
            }
            #expect(depth >= 0)
        }
        #expect(depth == 0)
    }
    @Test func nativeSearchChromeIsPointerAccessibleWithoutDuplicatingItsNativeAXControl() throws {
        var (state, index) = fixture()
        state.nativeOpenViewsSearch = ["browser"]
        var list = DisplayList(width: 500, height: 300)
        OpenViewsLayout.draw(
            state: state, index: index, paneID: "browser", in: Rect(0, 0, 500, 300), scroll: 0,
            into: &list)
        let hit = try #require(list.hits.first { $0.action == .openViewsSearch })
        #expect(hit.accessibility.hidden == true)
        #expect(list.hit(x: hit.rect.x + 3, y: hit.rect.y + 3)?.action == .openViewsSearch)
        let copy = try JSONDecoder().decode(DisplayList.self, from: JSONEncoder().encode(list))
        #expect(copy.hits.first?.accessibility.hidden == true)
    }
    @Test func noMatchesOffersAWorkingClearTarget() throws {
        var (state, index) = fixture()
        state.openViewsQuery = "not an open view"
        var list = DisplayList(width: 500, height: 360)
        OpenViewsLayout.draw(
            state: state, index: index, paneID: "browser", in: Rect(0, 0, 500, 360), scroll: 10_000,
            into: &list)
        #expect(!list.hits.contains { $0.action == .tabSelect })
        let action = try #require(list.hits.last { $0.action == .openViewsClear })
        #expect(list.hit(x: action.rect.x + 5, y: action.rect.y + 5)?.action == .openViewsClear)
    }
    @Test func emptyAndUnavailableResourcePanesExplainHowToContinue() throws {
        for resource in [nil, "removed"] as [String?] {
            var state = CanvasState()
            state.sidebar = false
            state.panes = .leaf(Pane(id: "main", resourceID: resource))
            let list = WorkspaceLayout().draw(
                snapshot: .init(), state: state, width: 600, height: 400, frames: [:])
            let browse = try #require(list.hits.first { $0.action == .browseResources })
            #expect(browse.value == "main" && browse.accessibility.label == "Browse resources")
            #expect(
                list.hit(x: browse.rect.x + 4, y: browse.rect.y + 4)?.action == .browseResources)
            #expect(
                list.hits.contains {
                    $0.action == .feedbackStatus
                        && $0.value.contains(
                            resource == nil ? "Open a resource" : "Resource unavailable")
                })
        }
    }
    @Test func fractionalPaneCoordinatesRetainTheirVisibleRecoveryButton() throws {
        var state = CanvasState()
        state.sidebar = false
        state.panes = .split(
            .horizontal, 0.35, .leaf(Pane(id: "existing", resourceID: "n0")),
            .split(
                .horizontal, 0.5, .leaf(Pane(id: "empty")), .leaf(Pane(id: "tree", content: .tree)))
        )
        let list = WorkspaceLayout().draw(
            snapshot: .init(nodes: [
                ResourceNode(id: "n0", title: "Existing", content: .note(body: ""))
            ]), state: state, width: 1100, height: 720, frames: [:])
        let action = try #require(
            list.hits.first { $0.action == .browseResources && $0.value == "empty" })
        #expect(list.hit(x: action.rect.x + 5, y: action.rect.y + 5)?.value == "empty")
        let rect = Rect(389.3, 88, 349.85, 584)
        #expect(rect.contains(Rect(498.225, 300, 132, 32)))
        #expect(!rect.contains(Rect(498.225, 300, 300, 32)))
    }
}
