import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct RowGraphCatalogTests {
    @Test func networkStressStepsDoubleAndKeepNodesInteractive() throws {
        let sizes = UILibraryNetworkStress.sizes
        #expect(sizes.first == 10)
        #expect(sizes.last == 1_000_000)
        for (size, next) in zip(sizes, sizes.dropFirst()) {
            #expect(next == min(1_000_000, size * 2))
        }
        let body = Rect(20, 50, 730, 480)
        var graph = UILibraryNetworkStress(count: 10)
        graph.select(3, revealIn: body)
        let anchor = graph.point(for: 3, in: body)
        graph.resize(to: 1_000_000)
        #expect(graph.point(for: 3, in: body).x == anchor.x)
        #expect(graph.point(for: 3, in: body).y == anchor.y)
        graph.zoom(by: 2, x: anchor.x, y: anchor.y, in: body)
        #expect(graph.hit(x: anchor.x, y: anchor.y, in: body) == 3)
        graph.pan(dx: 2_000_000, dy: -2_000_000, in: body)
        #expect(graph.hit(x: anchor.x, y: anchor.y, in: body) == nil)
        var blank = DisplayList(width: 800, height: 550)
        graph.draw(id: "stress", in: body, into: &blank)
        #expect(blank.commands.count == 5)
        graph.fit()
        var overview = DisplayList(width: 800, height: 550)
        graph.draw(id: "stress", in: body, into: &overview)
        #expect((6..<6_000).contains(overview.commands.count))
        graph.select(999_999, revealIn: body)
        let last = graph.point(for: 999_999, in: body)
        #expect(graph.hit(x: last.x, y: last.y, in: body) == 999_999)
        graph.resize(to: 10)
        #expect(graph.selected == nil)
    }

    @Test func draggingOneNodePullsItsNeighborsAndKeepsTheGrabPinnedAcrossPhysicsTicks() {
        let body = Rect(20, 50, 740, 520)
        var graph = UILibraryNetworkStress(count: 10)
        graph.advance(in: body, at: 0)
        var undisturbed = graph
        let source = graph.point(for: 0, in: body)
        let began = graph.beginNodeDrag(x: source.x, y: source.y, in: body)
        #expect(began)
        graph.dragNode(x: source.x + 43, y: source.y - 14, in: body)
        for frame in 1...30 {
            graph.advance(in: body, at: Double(frame) / 60)
            undisturbed.advance(in: body, at: Double(frame) / 60)
        }
        let pinned = graph.point(for: 0, in: body)
        let neighbor = graph.point(for: 1, in: body)
        let baseline = undisturbed.point(for: 1, in: body)
        #expect(abs(pinned.x - source.x - 43) < 0.1)
        #expect(abs(pinned.y - source.y + 14) < 0.1)
        #expect(hypot(neighbor.x - baseline.x, neighbor.y - baseline.y) > 3)
        graph.endNodeDrag()
        graph.advance(in: body, at: 31.0 / 60)
        #expect(graph.isDraggingNode == false)
        #expect(graph.point(for: 0, in: body).x != pinned.x)
        #expect(graph.physicsBodyCount == 10)
    }

    @Test func metalTopologyIncludesEveryNodeAndTheSameBridgesAtEveryZoom() throws {
        let body = Rect(20, 50, 760, 500)
        var graph = UILibraryNetworkStress(count: 1057)
        let overview = try graph.metalTopology()
        graph.select(1056, revealIn: body)
        graph.zoom(by: 20, x: body.x + body.width / 2, y: body.y + body.height / 2, in: body)
        let detail = try graph.metalTopology()
        #expect(overview.homes == detail.homes && overview.offsets == detail.offsets)
        #expect(detail.homes.count == graph.count && detail.offsets.count == graph.count + 1)
        #expect(detail.links.count == graph.linkCount * 2)
        #expect(zip(detail.offsets, detail.offsets.dropFirst()).allSatisfy { $0.0 < $0.1 })
        for (node, minimumGap) in [(0, 1024), (1024, 32)] {
            let links = detail.links[Int(detail.offsets[node])..<Int(detail.offsets[node + 1])]
            #expect(links.contains { abs(Int($0.node) - node) >= minimumGap })
        }
        #expect(zip(overview.links, detail.links).allSatisfy { $0.0.node == $0.1.node && $0.0.restLength == $0.1.restLength })
    }

    @Test func draggingAGroupAtMaximumZoomMovesItsMembersTogether() {
        let body = Rect(20, 50, 760, 500)
        var graph = UILibraryNetworkStress(count: 160)
        graph.select(0, revealIn: body)
        graph.zoom(by: 20, x: body.x + body.width / 2, y: body.y + (body.height - 22) / 2, in: body)
        let first = graph.point(for: 0, in: body)
        let other = graph.point(for: 1, in: body)
        let differentGroup = graph.point(for: 32, in: body)
        let began = graph.beginNodeDrag(x: first.x, y: first.y, in: body, group: true)
        #expect(began)
        graph.dragNode(x: first.x + 30, y: first.y + 15, in: body)
        let moved = graph.point(for: 1, in: body)
        let unmoved = graph.point(for: 32, in: body)
        #expect(abs(moved.x - other.x - 30) < 0.001 && abs(moved.y - other.y - 15) < 0.001)
        #expect(unmoved.x == differentGroup.x && unmoved.y == differentGroup.y)
        #expect(graph.metalDrag?.isGroup == true && graph.metalDrag?.pinned == true)
        graph.endNodeDrag()
        #expect(graph.metalDrag?.pinned == false)
    }

    @Test(arguments: [UILibraryNetworkDrag.Target.community(0), .neighborhood(0)])
    func draggingAnAggregateMovesItsMembersWithoutModifiers(_ target: UILibraryNetworkDrag.Target) {
        let body = Rect(20, 50, 760, 500)
        let isCommunity = target == .community(0)
        let lastMember = isCommunity ? 1023 : 31
        var graph = UILibraryNetworkStress(count: 1800)
        graph.select(0, revealIn: body)
        let center = graph.point(for: 0, in: body)
        graph.zoom(by: isCommunity ? 0.01 : 0.10, x: center.x, y: center.y, in: body)
        let original = graph.point(for: lastMember, in: body)
        let neighbor = graph.point(for: lastMember + 1, in: body)

        let blank = graph.beginNodeDrag(x: body.x + 2, y: body.y + 2, in: body)
        let began = graph.beginNodeDrag(x: center.x, y: center.y, in: body)
        #expect(!blank)
        #expect(began)
        graph.dragNode(x: center.x + 120, y: center.y - 55, in: body)
        #expect(graph.metalDrag?.target == target)
        let moved = graph.point(for: lastMember, in: body)
        let untouched = graph.point(for: lastMember + 1, in: body)
        #expect(abs(moved.x - original.x - 120) < 0.001)
        #expect(abs(moved.y - original.y + 55) < 0.001)
        #expect(untouched.x == neighbor.x && untouched.y == neighbor.y)

        graph.endNodeDrag()
        #expect(graph.metalDrag?.pinned == false)
        graph.inspect(x: center.x + 120, y: center.y - 55, in: body)
        let recentered = graph.point(for: 0, in: body)
        #expect(abs(recentered.x - center.x) < 0.001 && abs(recentered.y - center.y) < 0.001)
        #expect(graph.hit(x: body.x + body.width / 2, y: center.y, in: body) == (isCommunity ? nil : 0))
    }

    @Test func smallStressGraphsRenderNodesWithVariedSizesAndConnections() {
        let body = Rect(16, 82, 1000, 620)
        var graph = UILibraryNetworkStress(count: 160, seed: 190)
        graph.advance(in: body, at: 0)
        var frame = DisplayList(width: 1032, height: 742)
        graph.draw(id: "stress", in: body, into: &frame)
        let marks = frame.commands.flatMap { command -> [UIBatchMark] in
            if case .marks(let marks, .circle, _) = command { return marks }
            return []
        }
        #expect(marks.count == 160)
        #expect(Set(marks.map { Int($0.size.rounded()) }).count > 4)
        #expect(graph.linkCount > 159)
        #expect(graph.physicsBodyCount == 165)

        let node = graph.point(for: 0, in: body)
        graph.inspect(x: node.x, y: node.y, in: body)
        #expect(graph.selected == 0)
        var selected = DisplayList(width: 1032, height: 742)
        graph.draw(id: "stress", in: body, into: &selected)
        let highlightedLinks = selected.commands.filter {
            if case .line(_, _, _, _, _, let ink) = $0, ink.role == .text { return true }
            return false
        }
        #expect(highlightedLinks.count > 1)
    }

    @Test func overviewShowsConnectedCommunitiesAndBoundedPhysicsAtOneMillionNodes() {
        let body = Rect(16, 82, 1080, 710)
        var graph = UILibraryNetworkStress(count: 1_000_000)
        graph.advance(in: body, at: 0)
        var frame = DisplayList(width: 1112, height: 832)
        graph.draw(id: "stress", in: body, into: &frame)
        let circles = frame.commands.reduce(into: 0) { count, command in
            if case .marks(let marks, .circle, _) = command { count += marks.count }
        }
        let bridges = frame.commands.filter { if case .line = $0 { return true }; return false }
        #expect(circles > 900)
        #expect(bridges.count > 900 && bridges.count < 1_500)
        #expect(graph.physicsBodyCount == 977)
        #expect(frame.hits.contains { $0.accessibility.label == "Network stress canvas, Communities" })

        graph.select(450_000, revealIn: body)
        graph.advance(in: body, at: 1.0 / 60)
        let selectedNode = graph.point(for: 450_000, in: body)
        #expect(graph.hit(x: selectedNode.x, y: selectedNode.y, in: body) == 450_000)
        #expect((978...4_100).contains(graph.physicsBodyCount))
    }

    @Test func stressToolbarTextFitsButtonsAtMinimumCatalogWidth() {
        var state = UILibraryState()
        state.networkStress = .init(count: 160)
        for poppedOut in [false, true] {
            let width = poppedOut ? 388.0 : 324.0
            let toolbar = Rect(16, 326, width, 32)
            var frame = DisplayList(width: 420, height: 400)
            UILibrary.drawNetworkControls(state, in: toolbar, poppedOut: poppedOut, into: &frame)
            for command in frame.commands {
                if case .centerText(let frame, let title, let size, _, _) = command {
                    let lines = TextTypography.chunks(title, width: frame.width, size: size, mono: false)
                    #expect(lines.count == 1)
                    #expect(frame.y + frame.height <= 400)
                    #expect(frame.x + frame.width <= toolbar.x + toolbar.width)
                }
            }
        }
    }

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
                        && list.hits.contains { $0.accessibility.role == .row })
                let candidates = state.navigationCandidates(hits: list.hits)
                #expect(
                    candidates.filter {
                        $0.accessibility.role == .button && $0.value.contains(".row.")
                    }.count == 1)
                #expect(
                    list.hits.filter { $0.value.contains(".row.") }.allSatisfy {
                        $0.accessibility.role == .row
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
        #expect(interior?.value == "graphs.git.sheet" && interior?.accessibility.hidden == true)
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
        #expect(original.accessibility.only == true)
        let candidates = state.navigationCandidates(hits: list.hits)
        #expect(
            candidates.contains {
                $0.value == id && $0.accessibility.role == .button && $0.accessibility.only == false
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
