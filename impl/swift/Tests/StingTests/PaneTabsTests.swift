import Foundation
import Testing
import StingProtocol
import StingRender

struct PaneTabsTests {
    @Test func hidingAndRestoringMixedUtilityTabsKeepsIndependentScrollPositions() {
        for content in [PaneContent.inspector, .navigation] {
            var pane = Pane(
                id: "mixed", tab: PaneTab(id: "resource", resourceID: "file", scroll: 80))
            let utility = PaneTab(id: "utility", resourceID: nil, scroll: 220, content: content)
            pane.tabs.append(utility)
            pane.activeTabID = utility.id
            var state = CanvasState()
            state.panes = .leaf(pane)
            state.paneScroll[pane.id] = 250
            if content == .inspector {
                state.setInspectorVisible(false)
            } else {
                state.setNavigationVisible(false)
            }
            #expect(state.panes.leaves.first?.activeTabID == "resource")
            #expect(state.paneScroll[pane.id] == 80)
            state.paneScroll[pane.id] = 90
            if content == .inspector {
                state.setInspectorVisible(true)
            } else {
                state.setNavigationVisible(true)
            }
            #expect(state.panes.leaves.first?.activeTabID == "utility")
            #expect(state.paneScroll[pane.id] == 250)
            #expect(
                state.panes.leaves.first?.tabs.first(where: { $0.id == "resource" })?.scroll == 90)
            // Synchronizing an already-visible utility must not reset its live offset.
            state.paneScroll[pane.id] = 270
            if content == .inspector {
                state.setInspectorVisible(true)
            } else {
                state.setNavigationVisible(true)
            }
            #expect(state.paneScroll[pane.id] == 270)
            if content == .inspector {
                state.setInspectorVisible(false)
            } else {
                state.setNavigationVisible(false)
            }
            #expect(state.paneScroll[pane.id] == 90)
        }
    }

    @Test func transferringBackgroundAndActiveTabsKeepsEachScrollPosition() throws {
        let active = PaneTab(id: "active", resourceID: "a", scroll: 20)
        let background = PaneTab(id: "background", resourceID: "b", scroll: 80)
        var source = Pane(id: "source", tab: active)
        source.tabs.append(background)
        for moved in [active, background] {
            var state = CanvasState()
            state.panes = .split(.horizontal, 0.5, .leaf(source), .leaf(Pane(id: "target")))
            state.paneScroll["source"] = 600  // A's latest position has not yet been persisted.
            let transfer = state.prepareTabTransfer(PaneControlTarget("source", moved.id))
            let prepared = try #require(transfer)
            #expect(prepared.scroll == (moved.id == active.id ? 600 : 80))
            state.panes = state.panes.movingTab(moved.id, from: "source", to: "target")
            state.restoreActiveTabScroll(in: "source")
            state.restoreActiveTabScroll(in: "target")
            #expect(state.paneScroll["source"] == (moved.id == active.id ? 80 : 600))
            #expect(state.paneScroll["target"] == prepared.scroll)
            #expect(
                state.panes.leaves.flatMap(\.tabs).first(where: { $0.id == active.id })?.scroll
                    == 600)
            #expect(
                state.panes.leaves.flatMap(\.tabs).first(where: { $0.id == background.id })?.scroll
                    == 80)
            try PaneLayoutMemory(state: state).validate()
        }
    }

    @Test func tabCanSplitItsOwnPaneOrAnotherPaneOnEveryEdge() throws {
        var source = Pane(id: "source", resourceID: "one")
        source.open("two", preview: true)
        source.saveScroll(80)
        let tab = try #require(source.activeTab)
        for edge in [PaneDropPosition.left, .right, .top, .bottom] {
            for target in ["source", "other"] {
                let tree = PaneTree.split(.horizontal, 0.5, .leaf(source), .leaf(Pane(id: "other")))
                let result = tree.inserting(Pane(id: "new"), beside: target, at: edge)
                    .movingTab(tab.id, from: source.id, to: "new")
                #expect(result.leaves.count == 3)
                let moved = try #require(result.leaves.first { $0.id == "new" }?.activeTab)
                #expect(moved.id == tab.id && moved.scroll == 80 && !moved.isPreview)
                #expect(result.leaves.first { $0.id == source.id }?.resourceID == "one")
                let frames = result.frames(in: Rect(0, 0, 1000, 800))
                let newFrame = try #require(frames["new"]),
                    targetFrame = try #require(frames[target])
                switch edge {
                case .left: #expect(newFrame.x < targetFrame.x)
                case .right: #expect(newFrame.x > targetFrame.x)
                case .top: #expect(newFrame.y < targetFrame.y)
                case .bottom: #expect(newFrame.y > targetFrame.y)
                case .center: break
                }
                var state = CanvasState()
                state.panes = result
                state.activePane = "new"
                try PaneLayoutMemory(state: state).validate()
            }
        }
    }

    @Test func returningToChatsReusesBackgroundTabsAndTheLastContentPane() throws {
        let threads = ["thread-a", "thread-b", "thread-c"]
        let index = WorkspaceIndex(
            .init(
                nodes: threads.map {
                    ResourceNode(id: $0, title: $0, content: .conversation)
                }))
        let navigator = Pane(id: "tree", content: .tree)
        var chat = Pane(id: "chat")
        chat.open("thread-a")
        chat.saveScroll(125)
        chat.open("thread-b")
        let tabIDs = chat.tabs.map(\.id)
        var tree = PaneTree.split(.vertical, 0.4, .leaf(navigator), .leaf(chat))
        for resource in threads + threads.prefix(2) {
            let plan = ResourceOpenPlan.resolve(
                in: tree, resourceID: resource,
                active: "tree", last: "chat", preview: false, index: index)
            try #require(plan == .reuse(chat.id))
            tree = tree.opening(chat.id, resource: resource)
            #expect(tree.leaves.count == 2)
        }
        let result = try #require(tree.leaves.first(where: { $0.id == "chat" }))
        #expect(result.tabs.count == 3)
        #expect(Array(result.tabs.prefix(2).map(\.id)) == tabIDs)
        #expect(result.tabs.first?.scroll == 125)
    }

    @Test func indexedChatsPreferTheChatPaneAndRespectProtectedEditors() {
        let index = WorkspaceIndex(
            .init(nodes: [
                ResourceNode(id: "thread-a", title: "A", content: .conversation),
                ResourceNode(id: "thread-b", title: "B", content: .conversation),
                ResourceNode(id: "new-thread", title: "New", content: .conversation),
                ResourceNode(
                    id: "file", title: "File", content: .textFile(path: "/file.swift", body: "")),
            ]))
        var first = Pane(id: "first")
        first.open("thread-a")
        first.open("thread-b")
        let second = Pane(id: "second", resourceID: "file")
        let tree = PaneTree.split(.horizontal, 0.5, .leaf(first), .leaf(second))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "thread-a", active: "second",
                last: "second", preview: false, index: index) == .reuse("first"))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "new-thread", active: "tree",
                last: "second", preview: false, index: index) == .reuse("first"))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "new-thread", active: "tree",
                last: "second", preview: false) == .reuse("second"))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "thread-a", active: "first",
                last: "first", preview: false, excluding: ["first"], index: index)
                == .reuse("second"))
        #expect(
            ResourceOpenPlan.resolve(
                in: tree, resourceID: "thread-a", active: "first",
                last: "first", preview: false, excluding: ["first", "second"], index: index)
                == .unavailable)
    }

    @Test func previewReusesOneSlotAndExplicitOpenKeepsIt() {
        var pane = Pane(id: "main")
        pane.open("a", preview: true)
        pane.open("b", preview: true)
        #expect(pane.tabs.count == 1 && pane.resourceID == "b")
        pane.open("b")
        pane.open("c", preview: true)
        #expect(pane.tabs.count == 2)
        #expect(pane.tabs.first?.resourceID == "b" && pane.tabs.first?.isPreview == false)
        pane.open("b")
        #expect(pane.tabs.count == 2 && pane.resourceID == "b")
        pane.open("b", view: .hex)
        #expect(pane.tabs.count == 3 && pane.view == .hex)
    }

    @Test func oldPaneSnapshotsMigrateAndNewLayoutsRestoreAllTabs() throws {
        let old = Data(
            #"{"id":"main","resourceID":"a","view":"markdown","content":"resource"}"#.utf8)
        var pane = try JSONDecoder().decode(Pane.self, from: old)
        #expect(pane.tabs.count == 1 && pane.view == .markdown && pane.resourceID == "a")
        pane.saveScroll(82)
        pane.open("b")
        pane.tabPlacement = .vertical
        var canvas = CanvasState()
        canvas.panes = .leaf(pane)
        canvas.activePane = pane.id
        let memory = PaneLayoutMemory(state: canvas)
        let restored = try JSONDecoder().decode(
            PaneLayoutMemory.self, from: JSONEncoder().encode(memory))
        try restored.validate()
        #expect(restored.panes == memory.panes)
        #expect(restored.panes.leaves.first?.tabs.first?.scroll == 82)
        #expect(restored.panes.leaves.first?.tabPlacement == .vertical)
        #expect(restored.panes.leaves.first?.resourceID == "b")
    }

    @Test func tabMovesKeepIdentityAndClosingNeverChangesOtherViews() throws {
        var a = Pane(id: "a")
        a.open("one")
        a.open("two", preview: true)
        var b = Pane(id: "b")
        b.open("three")
        let movedID = try #require(a.activeTabID)
        let tree = PaneTree.split(.horizontal, 0.5, .leaf(a), .leaf(b))
        let moved = tree.movingTab(movedID, from: "a", to: "b", before: b.activeTabID)
        #expect(moved.leaves[0].tabs.map(\.resourceID) == ["one"])
        #expect(moved.leaves[1].tabs.map(\.resourceID) == ["two", "three"])
        #expect(moved.leaves[1].tabs[0].id == movedID && !moved.leaves[1].tabs[0].isPreview)
        let reordered = moved.movingTab(movedID, from: "b", to: "b")
        #expect(reordered.leaves[1].tabs.map(\.resourceID) == ["three", "two"])
        let closed = reordered.updating("b") { $0.closeTab(movedID) }
        #expect(closed.leaves.count == 2 && closed.leaves[1].resourceID == "three")
        #expect(closed.leaves[0].resourceID == "one")
    }

    @Test func layoutsShareTabsAndKeepControlsInsideTheirStrip() {
        var pane = Pane(id: "main")
        for i in 0..<12 { pane.open("r\(i)") }
        let snapshot = WorkspaceSnapshot(
            nodes: (0..<12).map {
                ResourceNode(id: "r\($0)", title: "Resource \($0)", content: .note(body: "Text"))
            })
        for placement in [TabPlacement.horizontal, .vertical] {
            pane.tabPlacement = placement
            let layout = PaneTabsLayout(pane: pane, content: Rect(10, 20, 450, 300))
            #expect(layout.content.width > 0 && layout.content.height > 0)
            #expect(layout.maximumScroll > 0)
            var list = DisplayList(width: 500, height: 400)
            layout.draw(pane: pane, index: WorkspaceIndex(snapshot), into: &list)
            for hit in list.hits {
                #expect(hit.rect == hit.rect.clipped(to: layout.strip))
                #expect(PaneControlTarget.decode(hit.value)?.paneID == "main")
            }
            let end = PaneTabsLayout(
                pane: pane, content: Rect(10, 20, 450, 300), scroll: layout.revealing(11))
            #expect(end.tabRect(11).clipped(to: end.strip).width > 0)
        }
    }

    @Test func navigatorsAreIndependentAndOpenViewsReferencesTheSameTabs() throws {
        var workspace = Pane(id: "tree", content: .tree)
        workspace.navigationMode = .tree
        var open = Pane(id: "open", content: .tree)
        open.navigationMode = .openViews
        var detail = Pane(id: "detail")
        detail.open("file")
        var canvas = CanvasState()
        canvas.sidebar = false
        canvas.panes = .split(
            .horizontal, 0.3, .leaf(workspace), .split(.horizontal, 0.4, .leaf(open), .leaf(detail))
        )
        let snapshot = WorkspaceSnapshot(nodes: [
            ResourceNode(id: "file", title: "Readme", content: .note(body: "hello"))
        ])
        let display = WorkspaceLayout().draw(
            snapshot: snapshot, state: canvas, width: 1400, height: 800, frames: [:])
        #expect(canvas.navigationMode(for: workspace) == .tree)
        #expect(canvas.navigationMode(for: open) == .openViews)
        let active = try #require(detail.activeTabID)
        let references = display.hits.filter {
            $0.action == .tabSelect && PaneControlTarget.decode($0.value)?.itemID == active
        }
        #expect(references.count == 2)  // The pane strip and Open views point at one tab.
        #expect(display.hits.contains { $0.action == .select && $0.value == "file" })
        #expect(workspace.tabs.count == 3 && open.tabs.count == 3)
        #expect(!display.hits.contains { $0.action == .paneNavigationMode })
        #expect(
            display.hits.contains {
                $0.action == .tabSelect && PaneControlTarget.decode($0.value)?.paneID == "tree"
            })
    }

    @Test func horizontalTabsShareHeaderWithoutTakingContentHeight() {
        var pane = Pane(id: "main", resourceID: "a")
        let body = Rect(10, 60, 600, 400)
        let horizontal = PaneTabsLayout(pane: pane, content: body)
        #expect(horizontal.content == body)
        #expect(horizontal.strip.y < body.y)
        #expect(horizontal.strip.y + horizontal.strip.height <= body.y)
        let header = PaneHeaderLayout(
            surface: Rect(10, 24, 600, 436),
            accessoryWidth: PaneHeaderLayout.accessoryWidth(for: pane, surfaceWidth: 600))
        #expect(horizontal.strip == header.tabs)
        #expect(header.grip.x + header.grip.width <= horizontal.strip.x)
        #expect(horizontal.strip.x + horizontal.strip.width <= header.accessoryTarget.x)
        pane.tabPlacement = .vertical
        let vertical = PaneTabsLayout(pane: pane, content: body)
        #expect(vertical.content.y == body.y && vertical.content.height == body.height)
        #expect(vertical.strip.x + vertical.strip.width == vertical.content.x)
    }

    @Test func legacyCollapsedLayoutsRestoreVisibleTabs() throws {
        for placement in [TabPlacement.horizontal, .vertical] {
            var pane = Pane(id: "main", resourceID: "a")
            pane.open("b")
            pane.tabPlacement = placement
            let tabs = pane.tabs, active = pane.activeTabID, body = Rect(10, 60, 600, 400)
            var legacy = try #require(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(pane)) as? [String: Any])
            legacy["tabsCollapsed"] = true
            let restored = try JSONDecoder().decode(
                Pane.self, from: JSONSerialization.data(withJSONObject: legacy))
            #expect(restored.tabPlacement == placement)
            #expect(restored.tabs == tabs && restored.activeTabID == active)
            #expect(PaneTabsLayout(pane: restored, content: body).strip.width > 0)
            let saved = try #require(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(restored)) as? [String: Any])
            #expect(saved["tabsCollapsed"] == nil)
        }
    }

    @Test func headersShowTabsWithoutCollapseControls() {
        for kind in [PaneContent.resource, .tree] {
            let pane = Pane(id: "pane", resourceID: kind == .resource ? "a" : nil, content: kind)
            var state = CanvasState()
            state.sidebar = false
            state.panes = .leaf(pane)
            let display = WorkspaceLayout().draw(
                snapshot: .init(), state: state, width: 800, height: 600, frames: [:])
            #expect(!display.hits.contains { $0.action.rawValue == "tabToggle" })
            #expect(display.hits.contains { $0.action == .tabSelect })
            #expect(display.hits.contains { $0.action == .tabPlacement })
            #expect(display.hits.contains { $0.action == .paneDrag })
        }
    }

    @Test func everyViewCanMoveIntoAnyPaneAndThenIntoANewWindow() throws {
        let source = Pane(id: "tools", content: .tree)
        var destination = Pane(id: "chat", resourceID: "conversation")
        destination.tabPlacement = .vertical
        var tree = PaneTree.split(.horizontal, 0.3, .leaf(source), .leaf(destination))
        let task = try #require(source.tabs.first(where: { $0.navigationMode == .tube }))
        tree = tree.movingTab(task.id, from: source.id, to: destination.id)
        #expect(tree.leaves[0].tabs.count == 2)
        #expect(tree.leaves[1].activeTab?.id == task.id)
        #expect(tree.leaves[1].content == .tree && tree.leaves[1].navigationMode == .tube)
        #expect(tree.leaves[1].tabs.contains { $0.resourceID == "conversation" })
        var secondWindow = CanvasState()
        secondWindow.panes = .leaf(Pane(id: "detached", tab: task))
        tree = tree.updating(destination.id) { $0.closeTab(task.id) }
        var firstWindow = CanvasState()
        firstWindow.panes = tree
        var settings = UserSettings()
        settings.paneLayout = PaneLayoutMemory(state: firstWindow)
        settings.paneWindows["other"] = PaneLayoutMemory(state: secondWindow)
        let restored = try JSONDecoder().decode(
            UserSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored.paneWindows["other"]?.panes.leaves.first?.activeTab == task)
        #expect(
            restored.paneLayout?.panes.leaves.flatMap(\.tabs).contains { $0.id == task.id } == false
        )
    }

    @Test func hidingAUtilityTabPreservesItsMixedPane() {
        var mixed = Pane(id: "mixed", resourceID: "file")
        let utility = PaneTab(resourceID: nil, content: .inspector)
        mixed.tabs.append(utility)
        mixed.activeTabID = utility.id
        var state = CanvasState()
        state.panes = .leaf(mixed)
        state.setInspectorVisible(false)
        #expect(state.panes.leaves.count == 1 && state.panes.leaves.first?.resourceID == "file")
        state.setInspectorVisible(true)
        #expect(state.panes.leaves.count == 1)
        #expect(state.panes.leaves.first?.tabs.count == 2)
        #expect(state.panes.leaves.first?.activeTabID == utility.id)
    }

    @Test func movingWholePanePreservesItsTabGroupAndOrientation() {
        var resource = Pane(id: "main")
        resource.open("a")
        resource.open("b")
        resource.tabPlacement = .vertical
        let tree = PaneTree.split(
            .horizontal, 0.3, .leaf(Pane(id: "tree", content: .tree)), .leaf(resource))
        let moved = tree.docking("main", beside: "tree", at: .left)
        #expect(moved.leaves.first == resource)
    }
}
