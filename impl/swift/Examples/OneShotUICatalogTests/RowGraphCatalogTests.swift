import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct RowGraphCatalogTests {
    func prepare(_ state: inout UILibraryRowGraphsState, width: Double, at now: Double = 1) {
        let body = Rect(30, 100, width - 60, 1600), viewport = Rect(0, 0, width, 1600)
        state.prepare(
            in: body, viewport: viewport, viewportWidth: width, at: now, visible: true,
            reducedMotion: true)
    }
    @Test func pureMeasurementsNeverAdvanceClocksOrProbeVisibilityAtDummyOrigin() {
        var state = UILibraryRowGraphsState()
        let modelClock = state.git?.model.lastTime
        let narrow = state.measure(width: 330, viewportWidth: 390),
            wide = state.measure(width: 1220, viewportWidth: 1280)
        #expect(narrow > wide && state.lastTime == 0 && state.git?.model.lastTime == modelClock)
        #expect(state.geometry == nil && state.git?.layout == nil && !state.visible)
    }
    @Test func fiveTabsMountActualSeparateOwnersWithSourceOrderAndResponsiveBounds() throws {
        #expect(
            UILibraryRowGraphsState.Tab.allCases.map(\.rawValue) == [
                "git", "chat", "ast", "agent", "deps",
            ])
        for width in [390.0, 1280] {
            var state = UILibraryRowGraphsState()
            var now = 1.0
            for tab in UILibraryRowGraphsState.Tab.allCases {
                state.select(tab, at: now)
                prepare(&state, width: width, at: now)
                let g = try #require(state.geometry)
                #expect(
                    g.body.x == 30 && g.graph.width > 0 && g.graph.x >= 30
                        && g.graph.x + g.graph.width <= width - 30)
                #expect(g.content.y + g.content.height <= g.body.y + state.contentHeight)
                var list = DisplayList(width: width, height: 1800)
                state.draw(into: &list)
                #expect(
                    list.commands.count < 5000
                        && list.hits.contains { $0.accessibilityRole == .row })
                let candidates = state.navigationCandidates(hits: list.hits)
                #expect(
                    candidates.filter {
                        $0.accessibilityRole == .button && $0.value.contains(".row.")
                    }.count == 1)
                #expect(
                    list.hits.filter { $0.value.contains(".row.") }.allSatisfy {
                        $0.accessibilityRole == .row
                    })
                switch tab {
                case .git: #expect(state.git != nil && state.chat == nil && state.ast == nil)
                case .chat: #expect(state.chat?.messages.count == 13 && state.git == nil)
                case .ast: #expect(state.ast?.root.kind == "Program" && state.chat == nil)
                case .agent: #expect(state.agent?.layout.rows.count == 12 && state.ast == nil)
                case .deps:
                    #expect(state.dependencies?.layout.rows.count == 12 && state.agent == nil)
                }
                now += 1
            }
        }
    }
    @Test func astStackedCodeFollowsListAndTokensUseActualMeasuredPageCoordinates() throws {
        var state = UILibraryRowGraphsState()
        state.select(.ast, at: 1)
        prepare(&state, width: 390)
        let narrow = try #require(state.geometry), token = try #require(state.codeTokens.first)
        #expect(narrow.code.y >= narrow.graph.y + narrow.graph.height + 12)
        #expect(token.rect.x >= narrow.code.x + 16 && token.rect.y == narrow.code.y + 40)
        let pointer = "graphs.ast.code.0", active = state.ast?.graph.active
        state.hover(pointer)
        #expect(state.ast?.graph.active == active && state.ast?.mark?.wavy == true)
        let clicked = state.activate(pointer, at: 2)
        #expect(clicked && state.ast?.selected != nil)
        prepare(&state, width: 1280, at: 2)
        let wide = try #require(state.geometry)
        #expect(wide.graph.y == wide.code.y && wide.code.x >= wide.graph.x + wide.graph.width + 12)
        #expect(state.contentHeight < narrow.height)
    }
    @Test func detailsOverlayEscapesNarrowCardButWideDetailsStayBesideTheSameGraph() throws {
        var state = UILibraryRowGraphsState()
        prepare(&state, width: 390)
        let initial = try #require(state.geometry),
            row = try #require(state.git?.model.graph.layout.rows.first)
        let clicked = state.activate("graphs.git.row." + row.node.hash, at: 2)
        #expect(clicked)
        let viewport = Rect(0, 50, 390, 850)
        state.prepare(
            in: initial.body, viewport: viewport, viewportWidth: 390, at: 2, visible: true,
            reducedMotion: true)
        let sheet = try #require(state.detailsSheet(in: viewport))
        #expect(sheet.x == 0 && sheet.width == 390 && sheet.x < initial.body.x)
        var list = DisplayList(width: 390, height: 900)
        state.drawOverlays(viewport: viewport, into: &list)
        #expect(list.hits.contains { $0.value == "graphs.git.close" && $0.rect.width == 390 })
        let interior = list.hits.last { $0.rect.contains(sheet.x + sheet.width - 2, sheet.y + 42) }
        #expect(interior?.value == "graphs.git.sheet" && interior?.accessibilityHidden == true)
        prepare(&state, width: 1280, at: 3)
        #expect(state.detailsSheet(in: Rect(0, 0, 1280, 1000)) == nil)
        let detail = try #require(state.git?.layout?.details)
        #expect(detail.width > 0 && detail.height == 480)
    }
    @Test func sourceFakeProviderUsesFiniteDeadlineAndUnmountCancelsItsOldGeneration() throws {
        var state = UILibraryRowGraphsState()
        prepare(&state, width: 1280)
        let row = try #require(
            state.git?.model.graph.layout.rows.first { !$0.node.subject.hasPrefix("Merge") })
        _ = state.activate("graphs.git.row." + row.node.hash, at: 2)
        #expect(state.nextDeadline == 2.26 && state.git?.model.request != nil)
        prepare(&state, width: 1280, at: 2.3)
        #expect(state.git?.model.request == nil)
        if case .loaded? = state.git?.model.loadState {
        } else {
            Issue.record("Expected deterministic fake response")
        }
        _ = state.activate("graphs.git.row." + row.node.hash, at: 3)
        state.select(.chat, at: 3.1)
        #expect(state.git == nil && state.nextDeadline == nil)
        state.select(.git, at: 4)
        #expect(state.git?.model.selectedHash == nil && state.git?.model.query == "")
    }
    @Test func chatForkReflowsActualMarkdownRowsAndLongModeRemainsVirtual() throws {
        var state = UILibraryRowGraphsState()
        state.select(.chat, at: 1)
        prepare(&state, width: 390)
        let before = try #require(state.chat?.messages.count), g = try #require(state.geometry)
        _ = state.chat?.editGraph({ $0.scrollToID("u2b") }, at: 1)
        prepare(&state, width: 390)
        let forked = state.activate("graphs.chat.u2b.fork", at: 2)
        #expect(forked && state.chat?.messages.count == before + 2)
        prepare(&state, width: 390, at: 2)
        #expect(state.chat?.graph.automaticRows == true)
        #expect(state.geometry?.graph.y == g.graph.y)
        state.setBig(true, at: 3)
        prepare(&state, width: 390, at: 3)
        #expect(
            (state.chat?.messages.count ?? 0) >= 2000
                && (state.chat?.graph.renderedIndices().count ?? 100) < 20)
        var list = DisplayList(width: 390, height: 1800)
        state.draw(into: &list)
        #expect(list.commands.count < 6000 && list.hits.count < 200)
        #expect(state.chat?.graph.scrollOffset == state.chat?.graph.maximumScroll)
    }
    @Test func rowFocusRevealUsesTrueRectAndGitCopyRemainsPointerOnlyForTabPipeline() throws {
        var state = UILibraryRowGraphsState()
        prepare(&state, width: 1280)
        _ = state.git?.model.scroll(by: 5000)
        prepare(&state, width: 1280)
        let id = "graphs.git.row." + (state.git?.model.graph.activeID ?? "")
        var list = DisplayList(width: 1280, height: 1800)
        state.draw(into: &list)
        let original = try #require(list.hits.first { $0.value == id })
        #expect(original.accessibilityOnly == true)
        let candidates = state.navigationCandidates(hits: list.hits)
        #expect(
            candidates.contains {
                $0.value == id && $0.accessibilityRole == .button && $0.accessibilityOnly == false
            })
        #expect(!candidates.contains { $0.value.hasPrefix("graphs.git.copy.") })
        state.focusNavigationTarget(id, at: 2)
        let revealed = try #require(state.navigationRect(for: id))
        #expect(revealed.y == (state.geometry?.graph.y ?? -1) + 32)
        #expect(state.git?.model.graph.scrollOffset == 0)
    }
    @Test func mergeUserFooterAt236PointsKeepsActualEditTargetInsideMeasuredRow() throws {
        var state = UILibraryRowGraphsState()
        state.select(.chat, at: 1)
        let gutter = try #require(state.chat?.graph.gutterWidth), width = 236 + gutter,
            body = Rect(30, 100, width, 1800), viewport = Rect(0, 0, width + 60, 2000)
        state.prepare(
            in: body, viewport: viewport, viewportWidth: viewport.width, at: 1, visible: true,
            reducedMotion: true)
        _ = state.chat?.editGraph({ $0.scrollToID("u5", align: .start) }, at: 1)
        state.prepare(
            in: body, viewport: viewport, viewportWidth: viewport.width, at: 1, visible: true,
            reducedMotion: true)
        let graph = try #require(state.chat?.graph), geometry = try #require(state.geometry),
            index = try #require(graph.layout.index["u5"]),
            row = try #require(graph.rowRect(index, in: geometry.graph))
        #expect(row.width - graph.gutterWidth == 236)
        var list = DisplayList(width: viewport.width, height: viewport.height)
        state.draw(into: &list)
        let edit = try #require(list.hits.first { $0.value == "graphs.chat.u5.fork" })
        #expect(
            edit.rect.height == 24 && edit.rect.y >= row.y
                && edit.rect.y + edit.rect.height <= row.y + row.height)
        #expect(
            UILibraryRowGraphsState.chatFooterLayout(
                contentWidth: 236, role: "user", parentCount: 2, siblingCount: 1
            ).actionsOffset == 0)
        #expect(
            UILibraryRowGraphsState.chatFooterLayout(
                contentWidth: 236, role: "assistant", parentCount: 2, siblingCount: 1
            ).actionsOffset == 28)
    }
    @Test func coarseAgentSpinnerWakesOnlyWhenInnerAndPageViewportsContainActiveRow() throws {
        var state = UILibraryRowGraphsState()
        state.select(.agent, at: 1)
        let body = Rect(30, 100, 900, 1200), viewport = Rect(0, 0, 960, 1600)
        state.prepare(
            in: body, viewport: viewport, viewportWidth: 960, coarse: true, at: 2, visible: true,
            reducedMotion: false)
        #expect(!state.agentActivityIsVisible && !state.isAnimating)
        _ = state.agent?.scroll(by: 200)
        #expect(state.agentActivityIsVisible && state.isAnimating)
        let graph = try #require(state.geometry?.graph)
        state.prepare(
            in: body, viewport: Rect(0, 0, 960, max(0, graph.y - 1)), viewportWidth: 960,
            coarse: true, at: 3, visible: true, reducedMotion: false)
        #expect(!state.agentActivityIsVisible && !state.isAnimating)
        state.prepare(
            in: body, viewport: viewport, viewportWidth: 960, coarse: true, at: 4, visible: true,
            reducedMotion: true)
        #expect(!state.agentActivityIsVisible && !state.isAnimating)
    }
    @Test func gitSizeSwitchResetsPushesButKeepsMountedSearchAndFilters() throws {
        var state = UILibraryRowGraphsState()
        prepare(&state, width: 1280)
        state.push(at: 2)
        state.push(at: 3)
        state.setSearch("ui")
        state.setBranches(["main"], at: 3)
        state.git?.model.setFilters(firstParent: true, hideMerged: false, at: 3)
        #expect(state.pushes == 2 && state.git?.model.now == UIGitSample.now + 840000)
        state.setBig(true, at: 4)
        #expect(state.pushes == 0 && state.gitBig && state.git?.model.now == UIGitSample.now)
        #expect(
            state.git?.model.query == "ui" && state.git?.model.filter.branches == ["main"]
                && state.git?.model.filter.firstParent == true)
        let count = try #require(state.git?.model.commits.count)
        #expect((49990...50010).contains(count))
        state.setBig(false, at: 5)
        #expect(
            state.pushes == 0 && state.git?.model.query == "ui"
                && state.git?.model.filter.branches == ["main"])
    }
}
