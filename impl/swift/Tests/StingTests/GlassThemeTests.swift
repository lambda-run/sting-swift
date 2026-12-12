import Foundation
import Testing
import StingProtocol
import StingRender

struct GlassThemeTests {
    @Test(arguments: [true, false])
    func folderMotionPreservesGlass(expanding: Bool) throws {
        let folder = ResourceNode(id: "folder", title: "Folder", content: .folder)
        let child = ResourceNode(id: "child", parentID: folder.id, title: "Child", content: .folder)
        let sibling = ResourceNode(id: "next", title: "Next", content: .folder)
        var state = CanvasState()
        state.sidebar = false
        state.glass = true
        state.panes = .leaf(Pane(id: "tree", content: .tree))
        if expanding { state.expanded.insert(folder.id) }
        state.treeRowPositions[sibling.id] = WorkspaceStyle.rowHeight * 1.5
        let list = WorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(nodes: [folder, child, sibling]), state: state,
            width: 800, height: 400, frames: [:])
        #expect(!list.commands.contains {
            if case .fill(_, let ink) = $0 { return ink.role == .opaquePanel }
            return false
        })
        let rows = list.hits.filter { $0.action == .select }
        let siblingHit = try #require(rows.first { $0.value == sibling.id })
        if expanding {
            let childHit = try #require(rows.first { $0.value == child.id })
            #expect(childHit.rect.height == WorkspaceStyle.rowHeight / 2)
            #expect(childHit.rect.y + childHit.rect.height == siblingHit.rect.y)
        } else {
            #expect(!rows.contains { $0.value == child.id })
        }
    }

    @Test func sidebarDockingPreservesWorkspaceWidthAndTargetsTheSharedEdge() throws {
        var appearance = Appearance()
        appearance.sidebarPlacement = .right
        let restored = try JSONDecoder().decode(
            Appearance.self, from: JSONEncoder().encode(appearance))
        #expect(restored.sidebarPlacement == .right)
        #expect(
            try JSONDecoder().decode(Appearance.self, from: Data("{}".utf8)).sidebarPlacement
                == .left)

        let layout = WorkspaceLayout()
        let left = layout.workspaceRect(width: 1000, height: 600, sidebarWidth: 220, paneGap: 16)
        let right = layout.workspaceRect(
            width: 1000, height: 600, sidebarWidth: 220, paneGap: 16, sidebarPlacement: .right)
        #expect(left.width == right.width && right.x == 0)
        let sidebar = layout.sidebarRect(
            width: 1000, height: 600, sidebarWidth: 220, paneGap: 16, placement: .right)
        #expect(sidebar.x == 780 && sidebar.width == 204)
        let tree = PaneTree.split(.vertical, 0.5, .leaf(Pane(id: "a")), .leaf(Pane(id: "b")))
        let dividers = tree.dividers(in: right)
        let junction = try #require(
            PaneJunction.all(in: right, sidebar: true, dividers: dividers, sidebarPlacement: .right)
                .first)
        #expect(junction.sidebar && junction.x == 780)
        let center = junction.centerX(paneGap: 16, sidebarPlacement: .right)
        #expect(center == 772)
        #expect(
            PaneHandles.target(
                x: center, y: junction.y, workspace: right, sidebar: true, dividers: dividers,
                headers: [], paneGap: 16, sidebarPlacement: .right) == .junction(junction))
        #expect(
            PaneHandles.target(
                x: 772, y: 100, workspace: right, sidebar: true, dividers: dividers, headers: [],
                paneGap: 16, sidebarPlacement: .right) == .sidebar)
    }

    @Test func glassIsIndependentOfPaletteAndCornerPreference() {
        var value = Appearance()
        value.selectTheme(.gruvbox)
        value.rounded = false
        value.toggleGlass()
        #expect(value.theme == .gruvbox && value.glass && !value.rounded)
        value.selectTheme(.paper)
        #expect(value.theme == .paper && value.glass)
        value.toggleGlass()
        #expect(value.theme == .paper && !value.glass)
        #expect(value.blursBackground)
        value.glassBlur = false
        let restored = try? JSONDecoder().decode(Appearance.self, from: JSONEncoder().encode(value))
        #expect(restored?.blursBackground == false)
    }
    @Test func oldGlassPaletteMigratesWithoutLosingTranslucency() throws {
        let data = Data(
            #"{"theme":"glass","previousTheme":"mirage","glass":true,"rounded":false}"#.utf8)
        var value = try JSONDecoder().decode(Appearance.self, from: data)
        value.migrateLegacyGlass()
        #expect(value.theme == .mirage && value.glass && !value.rounded)
        value.glassBlur = true
        let restored = try JSONDecoder().decode(Appearance.self, from: JSONEncoder().encode(value))
        #expect(restored.theme == .mirage && restored.glass && restored.blursBackground)
    }
    @Test(arguments: [ColorTheme.sting, .light, .paper])
    func glassKeepsOpaqueReadableForegroundAndSolidAccessibilityFallback(theme: ColorTheme) {
        var value = Appearance()
        value.selectTheme(theme)
        value.glass = true
        #expect(value.resolve(.text, reduceTransparency: false).a == 1)
        #expect(value.resolve(.muted, reduceTransparency: false).a == 1)
        #expect(value.resolve(.panel, reduceTransparency: true).a == 1)
        #expect(value.resolve(.background, reduceTransparency: true).a == 1)
        let background = value.resolve(.background, reduceTransparency: false)
        let panel = value.resolve(.panel, reduceTransparency: false)
        let composite = 1 - (1 - background.a) * (1 - panel.a)
        #expect(background.a == value.surfaceOpacity && panel.a == value.surfaceOpacity)
        #expect(abs(composite - (1 - pow(1 - value.surfaceOpacity, 2))) < 0.0001)
        func luminance(_ ink: Ink) -> Double {
            func linear(_ v: Double) -> Double {
                v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(ink.r) + 0.7152 * linear(ink.g) + 0.0722 * linear(ink.b)
        }
        let solid = value.resolve(.panel, reduceTransparency: true)
        func contrast(_ ink: Ink) -> Double {
            let a = luminance(solid), b = luminance(value.resolve(ink, reduceTransparency: false))
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
        #expect(contrast(.text) > 10)
        #expect(contrast(.muted) > 4.5)
    }
    @Test func opacityIsAdjustablePersistedAndBoundedWithoutChangingPalette() throws {
        var value = Appearance()
        value.glass = true
        value.selectTheme(.paper)
        value.adjustGlassOpacity(by: 0.05)
        #expect(abs(value.surfaceOpacity - (Appearance.defaultGlassOpacity + 0.05)) < 0.0001)
        let restored = try JSONDecoder().decode(Appearance.self, from: JSONEncoder().encode(value))
        #expect(restored.surfaceOpacity == value.surfaceOpacity && restored.theme == .paper)
        value.adjustGlassOpacity(by: 10)
        #expect(value.surfaceOpacity == 0.95)
        value.adjustGlassOpacity(by: -10)
        #expect(value.surfaceOpacity == GlassMaterial.opacityRange.lowerBound)
        value.glassOpacity = .nan
        #expect(value.surfaceOpacity == Appearance.defaultGlassOpacity)
        #expect(value.resolve(.text, reduceTransparency: false).a == 1)
        #expect(value.resolve(.panel, reduceTransparency: true).a == 1)
        let legacy = try JSONDecoder().decode(
            Appearance.self, from: Data(#"{"theme":"paper","glass":true,"rounded":true}"#.utf8))
        #expect(legacy.surfaceOpacity == Appearance.defaultGlassOpacity)
    }
    @Test func glassPaneRimsKeepExistingPaneHitGeometry() {
        let node = ResourceNode(id: "workspace", title: "Workspace", content: .workspace)
        var state = CanvasState()
        state.glass = true
        let frames = state.panes.frames(
            in: WorkspaceLayout().workspaceRect(width: 1200, height: 800))
        let list = WorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(nodes: [node]), state: state, width: 1200, height: 800,
            frames: frames)
        let borders = list.commands.filter {
            if case .roundedStroke(_, _, 0.75, _) = $0 { return true }
            return false
        }
        #expect(borders.count == state.panes.leaves.count + 2)
        let hits = list.hits.filter { $0.action == .focusPane }
        #expect(hits.count == state.panes.leaves.count)
        for hit in hits { #expect(hit.rect == frames[hit.value]) }
        #expect(CommandRegistry.catalog.contains { $0.id == .themeGlass })
    }
    @Test func sliderDragMatchesRenderedThumbAndSurvivesRestart() throws {
        let control = GlassSlider(.opacity, width: 440)
        for x in [-500.0, 32, 149, 220, 408, 900] {
            var value = Appearance()
            value.glass = true
            value.setGlassOpacity(control.value(at: x))
            let restored = try JSONDecoder().decode(
                Appearance.self, from: JSONEncoder().encode(value))
            let expectedX = min(408, max(32, x))
            #expect(abs(control.thumbX(for: restored.surfaceOpacity) - expectedX) < 0.001)
            #expect(restored.resolve(.text, reduceTransparency: false).a == 1)
            var frame = DisplayList(width: 440, height: 256)
            GlassControls.draw(restored, into: &frame)
            #expect(frame.hit(x: expectedX, y: 115)?.action == .opacity)
        }
        #expect(CommandID.glassOpacity.isAppearanceCommand)
        #expect(CommandRegistry.catalog.filter { $0.id == .glassOpacity }.count == 1)
    }
    @Test func thumbGrabPreservesOffsetAndCannotSwitchSlidersMidDrag() {
        let slider = GlassSlider(.opacity, width: 440)
        let initial = 0.28, thumb = slider.thumbX(for: initial)
        var drag = GlassSliderDrag()
        #expect(drag.value(at: 220, width: 440) == nil)
        drag.begin(slider, x: thumb + 7, value: initial)
        #expect(abs(drag.value(at: thumb + 7, width: 440)! - initial) < 0.0001)
        #expect(drag.control == .opacity)
        #expect(drag.value(at: -500, width: 440) == GlassMaterial.opacityRange.lowerBound)
        #expect(drag.value(at: 900, width: 440) == GlassMaterial.opacityRange.upperBound)
        drag.end()
        #expect(drag.value(at: 220, width: 440) == nil)
    }
    @Test func blurAmountPersistsIndependentlyAndOldToggleStillWorks() throws {
        var appearance = Appearance()
        appearance.setGlassOpacity(0.19)
        appearance.setGlassBlurAmount(0.42)
        var restored = try JSONDecoder().decode(
            Appearance.self, from: JSONEncoder().encode(appearance))
        #expect(restored.blurAmount == 0.42 && restored.surfaceOpacity == 0.19)
        restored.toggleGlassBlur()
        #expect(restored.blurAmount == 0)
        restored.toggleGlassBlur()
        #expect(restored.blurAmount == 0.42)
        restored.setGlassBlurAmount(0)
        restored.toggleGlassBlur()
        #expect(restored.blurAmount == GlassMaterial.defaultBlur)
        let legacy = try JSONDecoder().decode(
            Appearance.self,
            from: Data(#"{"glass":true,"glassBlur":false,"rounded":true,"theme":"sting"}"#.utf8))
        #expect(legacy.blurAmount == 0)
        var frame = DisplayList(width: 440, height: 340)
        GlassControls.draw(restored, into: &frame)
        #expect(frame.hit(x: 220, y: 115)?.action == .opacity)
        #expect(frame.hit(x: 220, y: 217)?.action == .blur)
    }
    @Test func windowRoundingAndPaneShapeAreIndependentAndPersisted() throws {
        var value = Appearance()
        value.rounded = false
        value.roundedPanes = true
        value.paneGap = 20
        let copy = try JSONDecoder().decode(Appearance.self, from: JSONEncoder().encode(value))
        #expect(!copy.rounded && copy.roundedPanes && copy.paneGap == 20)
        var state = CanvasState()
        state.roundedPanes = false
        state.paneGap = 20
        let list = WorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(nodes: []), state: state, width: 1000, height: 600,
            frames: [:])
        let radii = list.commands.compactMap { command -> Double? in
            if case .clipRounded(_, let radius) = command { return radius }
            return nil
        }
        #expect(!radii.isEmpty && radii.allSatisfy { $0 == 0 })
        #expect(WorkspaceStyle.content(Rect(0, 0, 200, 200), gap: 20).x == 10)
        #expect(
            WorkspaceLayout().workspaceRect(width: 1000, height: 600, sidebarWidth: 260).x == 260)
        #expect(CommandID.styleRoundedPanes.isAppearanceCommand)
    }
    @Test func gaussianRadiusAndTintAreIndependent() {
        var value = Appearance()
        value.setGlassBlurAmount(0.25)
        value.setGlassOpacity(0.75)
        #expect(value.blurRadius == 10 && value.surfaceOpacity == 0.75)
        value.setGlassOpacity(0.2)
        #expect(value.blurRadius == 10)
        value.setGlassBlurAmount(1)
        #expect(value.blurRadius == 40 && value.surfaceOpacity == 0.2)
    }
    @Test func paneMovesPreserveIDsContentAndLayoutShape() {
        let a = Pane(id: "tree", content: .tree), b = Pane(id: "file", resourceID: "file"),
            c = Pane(id: "inspector", content: .inspector)
        let panes = PaneTree.split(
            .horizontal, 0.7, .split(.vertical, 0.5, .leaf(a), .leaf(b)), .leaf(c))
        let rect = Rect(0, 0, 1000, 600)
        let moved = panes.moving("tree", toward: .down, in: rect)
        #expect(moved.leaves == [b, a, c])
        #expect(Set(moved.leaves.map(\.id)) == Set(panes.leaves.map(\.id)))
        #expect(moved.moving("tree", toward: .up, in: rect) == panes)
        #expect(panes.swapping("tree", with: "inspector").leaves == [c, b, a])
    }

    @Test func spacingMatchesAtInnerAndOuterPaneEdges() {
        let workspace = Rect(100, 40, 900, 600)
        let tree = PaneTree.split(.horizontal, 0.7, .leaf(Pane(id: "a")), .leaf(Pane(id: "b")))
        let frames = tree.frames(in: workspace)
        let a = WorkspaceStyle.surface(frames["a"]!, gap: 16, workspace: workspace)
        let b = WorkspaceStyle.surface(frames["b"]!, gap: 16, workspace: workspace)
        #expect(abs(a.x - workspace.x - 16) < 0.001)
        #expect(abs(b.x - a.x - a.width - 16) < 0.001)
        #expect(abs(workspace.x + workspace.width - b.x - b.width - 16) < 0.001)
        #expect(a.y - workspace.y == 16 && b.y - workspace.y == 16)
    }

    @Test func handlesHaveOneOwnerAtSplitJunctions() {
        let workspace = Rect(192, 40, 900, 600)
        let panes = PaneTree.split(
            .horizontal, 0.7,
            .split(.vertical, 0.5, .leaf(Pane(id: "a")), .leaf(Pane(id: "b"))), .leaf(Pane(id: "c"))
        )
        let dividers = panes.dividers(in: workspace)
        #expect(dividers.count == 2)
        let intersection = dividers[0].hitRect
        let y = dividers[1].hitRect.y + 5
        let handle = PaneHandles.target(
            x: intersection.x + 5, y: y, workspace: workspace, sidebar: true, dividers: dividers,
            headers: [])
        #expect(handle != nil)
        var list = DisplayList(width: 1200, height: 700)
        PaneHandles.draw(
            handle!, x: intersection.x + 5, y: y, workspace: workspace, dividers: dividers,
            headers: [], into: &list)
        #expect(list.commands.count == 2)
        #expect(
            list.commands.allSatisfy {
                if case .line = $0 { return true }
                return false
            })
        if case .junction(let junction) = PaneHandles.target(
            x: workspace.x, y: y, workspace: workspace, sidebar: true, dividers: dividers,
            headers: [])
        {
            #expect(junction.sidebar && junction.paths == [[false]])
        } else {
            Issue.record("Expected shared sidebar/split junction")
        }
        #expect(
            PaneHandles.target(
                x: 400, y: 100, workspace: workspace, sidebar: true, dividers: dividers, headers: []
            ) == nil)
    }

    @Test func junctionDragMovesAllTouchingSplitsWithoutPointerJump() throws {
        let leaf = PaneTree.leaf(Pane(id: "a"))
        let tree = PaneTree.split(
            .horizontal, 0.5, .split(.vertical, 0.5, leaf, leaf), .split(.vertical, 0.5, leaf, leaf)
        )
        let rect = Rect(200, 40, 1000, 800)
        let center = try #require(
            PaneJunction.all(in: rect, sidebar: true, dividers: tree.dividers(in: rect)).first {
                !$0.sidebar
            })
        #expect(center.paths.count == 3)
        let drag = PaneJunctionDrag(tree: tree, junction: center, x: center.x + 3, y: center.y - 2)
        #expect(drag.tree(atX: center.x + 3, y: center.y - 2, in: rect) == tree)
        let moved = drag.tree(atX: center.x + 103, y: center.y + 48, in: rect)
        let dividers = moved.dividers(in: rect)
        #expect(abs(dividers[0].hitRect.x + 5 - center.x - 100) < 0.001)
        #expect(
            dividers.filter { $0.axis == .vertical }.allSatisfy {
                abs($0.hitRect.y + 5 - center.y - 50) < 0.001
            })
        #expect(
            PaneJunction.all(in: rect, sidebar: false, dividers: dividers).filter { !$0.sidebar }
                .count == 1)
    }

    @Test(arguments: [0.08, 0.28, 0.5, 0.95])
    func nestedSurfacesAccumulateTheSharedTint(opacity: Double) {
        var appearance = Appearance()
        appearance.glass = true
        appearance.setGlassOpacity(opacity)
        var accumulated = 0.0
        for (index, ink) in [Ink.background, .panel, .panel, .panel].enumerated() {
            let tint = appearance.resolve(ink, reduceTransparency: false)
            #expect(tint.a == opacity)
            accumulated = tint.a + accumulated * (1 - tint.a)
            #expect(abs(accumulated - (1 - pow(1 - opacity, Double(index + 1)))) < 0.00001)
            #expect(appearance.resolve(ink, reduceTransparency: true).a == 1)
        }
        var window = DisplayList(width: 200, height: 100)
        WorkspaceSurface.window(Rect(0, 0, 200, 100), into: &window)
        #expect(window.commands.count == 1)
        guard case .fill(_, let ink) = window.commands.first else {
            Issue.record("A standalone window must paint one semantic tint")
            return
        }
        #expect(appearance.resolve(ink, reduceTransparency: false).a == opacity)
        var faded = Ink.panel
        faded.a = 0.4
        #expect(
            abs(appearance.resolve(faded, reduceTransparency: false).a - opacity * 0.4) < 0.00001)
    }

    @Test func sidebarFooterAndPopupsUseOneTintPerSurface() {
        var appearance = Appearance()
        appearance.glass = true
        appearance.setGlassOpacity(0.5)
        let base = appearance.resolve(.background, reduceTransparency: false).a
        let panel = appearance.resolve(.panel, reduceTransparency: false).a
        let single = base + panel * (1 - base)
        let popupOverPane = single + panel * (1 - single)
        #expect(abs(base - 0.5) < 0.00001)
        #expect(abs(single - 0.75) < 0.00001)
        #expect(abs(popupOverPane - 0.875) < 0.00001)
        let state = CanvasState()
        let list = WorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(nodes: []), state: state, width: 1200, height: 700,
            frames: [:])
        let surfaces = list.commands.compactMap { command -> Rect? in
            if case .rounded(let rect, _, let ink) = command, ink.role == .panel { return rect }
            return nil
        }
        #expect(surfaces.count == state.panes.leaves.count + 2)
        for (index, rect) in surfaces.enumerated() {
            for other in surfaces.dropFirst(index + 1) {
                #expect(
                    rect.x + rect.width <= other.x || other.x + other.width <= rect.x
                        || rect.y + rect.height <= other.y || other.y + other.height <= rect.y)
            }
        }
    }

}
