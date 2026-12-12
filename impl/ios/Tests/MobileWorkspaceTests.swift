import Foundation
import StingLink
import Testing
import StingProtocol
import StingRender

@Suite struct MobileWorkspaceTests {
    @Test func nativeEditorOmitsOnlyItsPlaceholderAndPreservesMatchingContent() {
        let title = "Ask about your workspace project"
        let snapshot = WorkspaceSnapshot(nodes: [
            ResourceNode(id: "project", title: title, content: .folder)
        ])
        var state = MobileWorkspaceState()
        state.selectedID = "project"
        func text(in frame: MobileWorkspaceFrame) -> [String] {
            frame.displayList.commands.compactMap {
                if case .text(_, let value, _, _, _) = $0 { return value }
                return nil
            }
        }
        let preview = MobileWorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 440, height: 956)
        let native = MobileWorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 440, height: 956, nativeEditor: true)
        #expect(text(in: preview).contains(MobileWorkspaceLayout.composerPlaceholder))
        #expect(!text(in: native).contains(MobileWorkspaceLayout.composerPlaceholder))
        #expect(text(in: native).contains(title))
        #expect(native.input == preview.input)
        #expect(native.displayList.hits.count == preview.displayList.hits.count)
    }

    @Test func geometryAdaptsWithoutDeviceNames() {
        for (width, height) in [
            (320.0, 568.0), (402, 874), (440, 956), (956, 440), (744, 1133), (1024, 768),
        ] {
            for keyboard in [0.0, 300.0] {
                let g = MobileGeometry(
                    width: width, height: height,
                    insets: MobileInsets(top: 62, left: 0, bottom: 34, right: 0), keyboard: keyboard
                )
                #expect(g.content.height >= 0)
                #expect(g.composer.y >= g.header.y + g.header.height)
                #expect(g.tabs.y + g.tabs.height <= height - max(34, keyboard))
                #expect(g.isWide == (width >= 700))
                if g.isWide {
                    #expect(g.master.x + g.master.width < g.detail.x)
                    #expect(g.detail.x + g.detail.width <= width)
                }
            }
        }
    }
    @Test func touchRegionsStayInsideUsableScreen() throws {
        for (width, height) in [(402.0, 874.0), (440, 956), (744, 1133), (956, 440)] {
            for selected in [nil, "mac", "chat"] as [String?] {
                var state = MobileWorkspaceState()
                state.selectedID = selected
                for scale in [1.0, 1.6] {
                    let frame = MobileWorkspaceLayout().draw(
                        snapshot: MobilePreviewData.snapshot, state: state, width: width,
                        height: height,
                        insets: MobileInsets(top: 62, bottom: 34), textScale: scale)
                    let safe = frame.geometry.safe
                    for hit in frame.displayList.hits {
                        #expect(hit.rect.width > 0 && hit.rect.height > 0)
                        #expect(hit.rect.x >= safe.x && hit.rect.y >= safe.y)
                        #expect(hit.rect.x + hit.rect.width <= safe.x + safe.width + 0.001)
                        #expect(
                            hit.rect.y + hit.rect.height
                                <= (frame.tray == nil ? safe.y + safe.height : height - 12) + 0.001)
                        // Fixed controls remain at least 44 points; scrolled rows may be partially visible.
                        if [.nav, .settings, .send, .close].contains(hit.action) {
                            #expect(hit.rect.width >= 44 && hit.rect.height >= 44)
                        }
                    }
                    #expect(frame.input.width > 0)
                    #expect(frame.detailScrollLimit >= 0 && frame.masterScrollLimit >= 0)
                }
            }
        }
    }
    @Test func navigationPreservesExplicitResourceIdentity() {
        var state = MobileWorkspaceState()
        state.activate(HitRegion(Rect(0, 0, 44, 44), .select, "mac"))
        #expect(state.selectedID == "mac")
        state.activate(HitRegion(Rect(0, 0, 44, 44), .expand, "mac"))
        #expect(!state.expanded.contains("mac"))
        state.activate(HitRegion(Rect(0, 0, 44, 44), .close))
        #expect(state.selectedID == nil)
        state.scrollOffset = 50
        state.activate(HitRegion(Rect(0, 0, 44, 44), .nav, "conversations"))
        #expect(state.section == .conversations && state.scrollOffset == 0)
        state.activate(HitRegion(Rect(0, 0, 44, 44), .nav, "invalid"))
        #expect(state.section == .conversations)
    }
    @Test func fixtureIsValidAndScrollIsClampedAfterResize() throws {
        let snapshot = MobilePreviewData.snapshot
        try snapshot.validate()
        #expect(snapshot.nodes.allSatisfy { $0.isDemo })
        var state = MobileWorkspaceState()
        state.selectedID = "chat"
        state.detailScrollOffset = 100_000
        let a = MobileWorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 402, height: 874)
        state.detailScrollOffset = a.detailScrollLimit
        let b = MobileWorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 402, height: 874)
        #expect(a.displayList.commands.count == b.displayList.commands.count)
        #expect(a.detailScrollLimit == b.detailScrollLimit)
    }
}

extension MobileWorkspaceTests {
    @Test func blockedLocalNetworkOffersSettingsInsteadOfAnotherPairing() {
        var state = MobileWorkspaceState()
        state.requiresLocalNetworkAccess = true
        let frame = MobileWorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(), state: state, width: 440, height: 956)
        #expect(
            frame.displayList.hits.contains {
                $0.accessibility.label == "Open Settings to allow Local Network"
            })
    }
}

extension MobileWorkspaceTests {
    @Test func overviewSwitchesBetweenLiveMapAndListAndExpandsTray() {
        var state = MobileWorkspaceState()
        let layout = MobileWorkspaceLayout()
        let map = layout.draw(
            snapshot: MobilePreviewData.snapshot, state: state, width: 402, height: 874,
            insets: MobileInsets(top: 62, bottom: 34))
        #expect(map.tray != nil)
        #expect(
            !map.backgroundDisplayList!.hits.contains {
                $0.action == .select && $0.value == "agent"
            })
        state.activate(HitRegion(Rect(0, 0, 44, 44), .nav, "overview-list"))
        #expect(state.overviewList)
        let list = layout.draw(
            snapshot: MobilePreviewData.snapshot, state: state, width: 402, height: 874)
        #expect(
            list.backgroundDisplayList!.hits.contains {
                $0.action == .select && $0.value == "agent"
            })
        state.activate(HitRegion(Rect(0, 0, 44, 44), .nav, "overview-tray"))
        #expect(state.trayExpanded)
        let expanded = layout.draw(
            snapshot: MobilePreviewData.snapshot, state: state, width: 402, height: 874)
        #expect(expanded.tray!.height > list.tray!.height)
        #expect(expanded.displayList.hits.contains { $0.action == .select && $0.value == "chat" })
    }

    @Test func overviewComposerAvoidsKeyboardAndUsesNoInventedAgents() {
        let frame = MobileWorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(), state: MobileWorkspaceState(),
            width: 402, height: 874, insets: MobileInsets(top: 62, bottom: 34), keyboard: 350,
            nativeEditor: true)
        #expect(frame.input.y + frame.input.height <= 874 - 350)
        #expect(!frame.displayList.hits.contains { $0.action == .select })
        #expect(frame.displayList.hits.contains { $0.action == .settings })
    }
}

extension MobileWorkspaceTests {
    @Test func trayMinimizesWithoutHidingTheComposer() {
        var state = MobileWorkspaceState()
        let layout = MobileWorkspaceLayout()
        let compact = layout.draw(
            snapshot: MobilePreviewData.snapshot, state: state, width: 440, height: 956)
        state.activate(HitRegion(Rect(0, 0, 44, 44), .nav, "overview-minimize"))
        let minimized = layout.draw(
            snapshot: MobilePreviewData.snapshot, state: state, width: 440, height: 956)
        #expect(state.trayDetent == .minimized)
        #expect(minimized.tray!.height < compact.tray!.height)
        #expect(minimized.input.height == compact.input.height)
        #expect(minimized.displayList.hits.contains { $0.action == .microphoneRequest })
        #expect(!minimized.displayList.hits.contains { $0.action == .new })
        state.moveTray(up: true)
        #expect(state.trayDetent == .compact)
        state.moveTray(up: true)
        #expect(state.trayDetent == .expanded)
        state.moveTray(up: false)
        state.moveTray(up: false)
        #expect(state.trayDetent == .minimized)
        state.moveTray(up: false)
        #expect(state.trayDetent == .minimized)
    }

    @Test func allMobileSurfacesResolveTheSelectedTheme() {
        for theme in ColorTheme.allCases where theme != .glass {
            for selected in [nil, "chat"] as [String?] {
                var state = MobileWorkspaceState()
                state.theme = theme
                state.selectedID = selected
                let frame = MobileWorkspaceLayout().draw(
                    snapshot: MobilePreviewData.snapshot, state: state, width: 440, height: 956)
                guard case .fill(_, let color) = frame.displayList.commands.first else {
                    Issue.record("Expected a themed background")
                    continue
                }
                #expect(color == theme.resolve(.background))
                if selected == nil {
                    #expect(
                        !frame.displayList.commands.contains {
                            if case .line = $0 { true } else { false }
                        })
                }
            }
        }
    }

    @Test func hostThemeMetadataIsBackwardCompatible() throws {
        let old = Data(#"{"name":"Mac","model":"Model","canSend":true}"#.utf8)
        let host = try JSONDecoder().decode(LinkHostInfo.self, from: old)
        #expect(host.theme == nil)
        let new = LinkHostInfo(name: "Mac", model: "Model", canSend: true, theme: "atomDark")
        #expect(
            try JSONDecoder().decode(LinkHostInfo.self, from: JSONEncoder().encode(new)).theme
                == "atomDark")
    }
}

extension MobileWorkspaceTests {
    @Test func traySurfaceAndCanvasStayStableBetweenRestingHeights() throws {
        let layout = MobileWorkspaceLayout()
        var state = MobileWorkspaceState()
        let compact = layout.draw(
            snapshot: MobilePreviewData.snapshot, state: state, width: 440, height: 956,
            insets: MobileInsets(top: 62, bottom: 34), nativeEditor: true)
        state.trayDetent = .minimized
        let minimized = layout.draw(
            snapshot: MobilePreviewData.snapshot, state: state, width: 440, height: 956,
            insets: MobileInsets(top: 62, bottom: 34), nativeEditor: true)
        let compactSurface = try #require(compact.trayDisplayList)
        let minimizedSurface = try #require(minimized.trayDisplayList)
        #expect(compactSurface.height == minimizedSurface.height)
        #expect(compact.trayInput == minimized.trayInput)
        #expect(compact.tray!.y != minimized.tray!.y)
        #expect(
            compact.backgroundDisplayList?.hits.map(\.rect)
                == minimized.backgroundDisplayList?.hits.map(\.rect))
        #expect(!minimizedSurface.hits.contains { $0.action == .new })
        #expect(!minimized.displayList.hits.contains { $0.action == .new })
    }

    @Test func trayTracksIntermediatePositionsAndProjectsReleaseVelocity() {
        let geometry = MobileTrayGeometry(safe: Rect(0, 62, 440, 860))
        let compact = geometry.top(for: .compact)
        #expect(geometry.constrainedTop(compact - 37) == compact - 37)
        #expect(geometry.destination(top: compact, velocity: 0) == .compact)
        #expect(geometry.destination(top: compact, velocity: -2000) == .expanded)
        #expect(geometry.destination(top: compact, velocity: 2000) == .minimized)
        #expect(geometry.constrainedTop(-1000) == geometry.top(for: .expanded))
        #expect(geometry.constrainedTop(10000) == geometry.top(for: .minimized))
        #expect(geometry.constrainedTop(.nan).isFinite)
    }

    @Test func statusAndButtonsFloatAboveTheScrollingCanvas() throws {
        var state = MobileWorkspaceState()
        state.overviewList = true
        let snapshot = WorkspaceSnapshot(
            nodes: MobilePreviewData.snapshot.nodes
                + (0..<12).map {
                    ResourceNode(
                        id: "extra-\($0)", title: "Agent \($0)",
                        content: .agent(provider: "Preview"), isDemo: true)
                })
        let layout = MobileWorkspaceLayout()
        let resting = layout.draw(
            snapshot: snapshot, state: state,
            width: 440, height: 956, insets: MobileInsets(top: 62, bottom: 34))
        state.scrollOffset = 500
        let scrolled = layout.draw(
            snapshot: snapshot, state: state,
            width: 440, height: 956, insets: MobileInsets(top: 62, bottom: 34))
        let background = try #require(scrolled.backgroundDisplayList)
        let chrome = try #require(scrolled.chromeDisplayList)
        let clips = background.commands.compactMap { command -> Rect? in
            if case .clip(let rect) = command { return rect }
            return nil
        }
        #expect(try #require(clips.dropFirst().first).y == 62)
        #expect(chrome.hits.count == 1)
        #expect(scrolled.stickyDisplayList?.hits.count == 1)
        #expect(chrome.hits.map(\.rect) == resting.chromeDisplayList?.hits.map(\.rect))
        #expect(!background.hits.contains { $0.action == .settings || $0.action == .connections })
        #expect(!chrome.commands.contains { if case .fill = $0 { true } else { false } })
        #expect(background.hits.contains { $0.action == .select && $0.rect.y < 62 + 153 })
        let status = try #require(chrome.hits.first { $0.action == .nav })
        #expect(
            scrolled.displayList.hit(x: status.rect.x + 20, y: status.rect.y + 20)?.action == .nav)
    }

    @Test func dropdownUsesTouchRowsStableActionsAndSelectedTheme() {
        let items: [MobileMenuItem] = [
            .init("title", "Theme", kind: .label),
            .init("sting", "Sting", kind: .radio(group: "theme", selected: true)),
            .init("light", "Light", kind: .radio(group: "theme", selected: false)),
            .init("disabled", "Unavailable", enabled: false),
        ]
        let viewport = Rect(0, 62, 402, 778)
        let menu = MobileDropdownLayout.draw(
            items: items, anchor: Rect(338, 70, 44, 44), viewport: viewport, theme: .light)
        #expect(menu.hits.map(\.value) == ["sting", "light"])
        #expect(
            menu.hits.allSatisfy {
                $0.rect.height >= 44 && $0.rect.x >= 8 && $0.rect.y >= 70
                    && $0.rect.x + $0.rect.width <= 394
            })
        #expect(menu.hits.first?.accessibility.checked == true)
        #expect(
            menu.commands.contains { command in
                if case .rounded(_, _, let ink) = command {
                    return ink == ColorTheme.light.resolve(.panel)
                }
                return false
            })
    }
}

extension MobileWorkspaceTests {
    @Test func longDropdownCanReachItsFinalTouchRow() {
        let items = (0..<20).map { MobileMenuItem("action-\($0)", "Action \($0)") }
        let viewport = Rect(0, 62, 402, 240)
        let limit = MobileDropdownLayout.scrollLimit(items: items, viewport: viewport)
        #expect(limit > 0)
        let bottom = MobileDropdownLayout.draw(
            items: items, anchor: Rect(338, 70, 44, 44), viewport: viewport,
            theme: .sting, scrollOffset: limit)
        #expect(bottom.hits.contains { $0.value == "action-19" && $0.rect.height >= 44 })
        #expect(!bottom.hits.contains { $0.value == "action-0" })
    }
}

extension MobileWorkspaceTests {
    @Test func homeOmitsConnectionCardAndKeepsSettings() throws {
        var state = MobileWorkspaceState()
        state.isConnected = true
        let frame = MobileWorkspaceLayout().draw(
            snapshot: MobilePreviewData.snapshot, state: state, width: 440, height: 956)
        let chrome = try #require(frame.chromeDisplayList)
        #expect(chrome.hits.map(\.action) == [.nav])
        #expect(frame.trayDisplayList!.hits.contains { $0.action == .settings })
        #expect(!frame.displayList.hits.contains { $0.action == .connections })
    }
}

extension MobileWorkspaceTests {
    @Test func minimizedTrayUsesTheBottomInsetOnceAndKeepsTheEditorInside() throws {
        var state = MobileWorkspaceState()
        state.trayDetent = .minimized
        let frame = MobileWorkspaceLayout().draw(
            snapshot: MobilePreviewData.snapshot, state: state, width: 440, height: 956,
            insets: MobileInsets(top: 62, bottom: 34), nativeEditor: true)
        let tray = try #require(frame.tray)
        #expect(tray.y + tray.height == 944)
        #expect(frame.input.y >= tray.y)
        #expect(frame.input.y + frame.input.height <= tray.y + tray.height - 8)
        let keyboard = MobileWorkspaceLayout().draw(
            snapshot: MobilePreviewData.snapshot, state: state, width: 440, height: 956,
            insets: MobileInsets(top: 62, bottom: 34), keyboard: 350, nativeEditor: true)
        #expect(keyboard.tray!.y + keyboard.tray!.height == 956 - 350 - 12)
    }
}

extension MobileWorkspaceTests {
    @Test func everyScreenHasOneTrayWithMicrophoneAndProfileAndNoTabBar() {
        for section in MobileSection.allCases {
            for selected in [nil, "chat", "mac"] as [String?] {
                var state = MobileWorkspaceState()
                state.section = section
                state.selectedID = selected
                let frame = MobileWorkspaceLayout().draw(
                    snapshot: MobilePreviewData.snapshot, state: state, width: 440, height: 956)
                #expect(frame.tray != nil)
                let hits = frame.trayDisplayList!.hits
                #expect(hits.filter { $0.action == .microphoneRequest }.count == 1)
                #expect(hits.filter { $0.action == .settings }.count == 1)
                #expect(!hits.contains { $0.action == .send })
                #expect(
                    !frame.displayList.hits.contains {
                        $0.action == .nav && MobileSection(rawValue: $0.value) != nil
                    })
            }
        }
    }
    @Test func attentionContainsOnlyRequestedViewsPinnedResultsAndFailures() {
        var snapshot = MobilePreviewData.snapshot
        snapshot.nodes.append(
            ResourceNode(
                id: "failure", title: "Build failed", content: .process(command: "build"),
                status: .failed))
        snapshot.hostRequests = [
            HostRequest(
                operationID: "operation", kind: .present(resourceID: "notes", view: .markdown))
        ]
        let items = MobileAttention.items(in: snapshot)
        #expect(items.map(\.resourceID) == ["notes", "failure"])
        #expect(!items.contains { $0.resourceID == "agent" || $0.resourceID == "sting" })
    }
    @Test func trayExposesRecentChatsAsDirectSelections() throws {
        let frame = MobileWorkspaceLayout().draw(
            snapshot: MobilePreviewData.snapshot, state: MobileWorkspaceState(), width: 440,
            height: 956)
        let tray = try #require(frame.trayDisplayList)
        #expect(tray.hits.contains { $0.action == .select && $0.value == "chat" })
        #expect(!tray.hits.contains { $0.action == .select && $0.value == "agent" })
    }
}

extension MobileWorkspaceTests {
    @Test func attentionRowsStayBelowHeadingWhenScrolled() throws {
        let snapshot = WorkspaceSnapshot(
            nodes: (0..<30).map {
                ResourceNode(
                    id: "failed-\($0)", title: "Failure \($0)", content: .process(command: "test"),
                    status: .failed)
            })
        var state = MobileWorkspaceState()
        state.trayDetent = .minimized
        state.scrollOffset = 35
        let frame = MobileWorkspaceLayout().draw(
            snapshot: snapshot, state: state, width: 440, height: 956,
            insets: MobileInsets(top: 62, bottom: 34))
        let background = try #require(frame.backgroundDisplayList)
        var clips = DisplayClipStack(viewport: Rect(0, 0, 440, 956))
        let rowsTop = 62.0 + 84 + 48
        for command in background.commands {
            clips.consume(command)
            if case .text(let rect, let text, _, _, _) = command,
                text.hasPrefix("Failure") || text == "Needs your attention"
            {
                let visible = rect.clipped(to: clips.current)
                if visible.height > 0 { #expect(visible.y >= rowsTop) }
            }
        }
        let rows = background.hits.filter { $0.action == .select }
        #expect(!rows.isEmpty)
        #expect(rows.allSatisfy { $0.rect.y >= rowsTop && $0.rect.height <= 68 })
        #expect(frame.masterScrollLimit > 0)
    }

    @Test func trayHasThreeNonInteractivePlaceholdersAndCompactChats() throws {
        let frame = MobileWorkspaceLayout().draw(
            snapshot: MobilePreviewData.snapshot, state: MobileWorkspaceState(), width: 440,
            height: 956)
        let tray = try #require(frame.trayDisplayList)
        let placeholders = tray.commands.compactMap { command -> Rect? in
            if case .text(let rect, let text, _, _, _) = command, text == "Placeholder" {
                return rect
            }
            return nil
        }
        #expect(placeholders.count == 3)
        #expect(tray.hits.filter { $0.action == .select }.allSatisfy { $0.rect.height <= 52 })
        #expect(!tray.hits.contains { $0.action == .new })
        #expect(!tray.hits.contains { $0.accessibility.label?.contains("note") == true })
    }
}
