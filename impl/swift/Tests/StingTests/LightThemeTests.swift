import Foundation
import Testing
import StingProtocol
import StingRender

struct LightThemeTests {
    @Test(arguments: [ColorTheme.light, .paper])
    func lightPalettesAreOpaqueAndPersist(theme: ColorTheme) throws {
        var value = Appearance()
        value.selectTheme(theme)
        #expect(value.theme.isLight && !value.glass)
        for role in [Ink.background, .panel, .raised, .text] {
            #expect(value.resolve(role, reduceTransparency: false).a == 1)
        }
        let copy = try JSONDecoder().decode(Appearance.self, from: JSONEncoder().encode(value))
        #expect(copy == value)
        value.toggleGlass()
        value.toggleGlass()
        #expect(value.theme == theme)
        func luminance(_ ink: Ink) -> Double {
            func f(_ n: Double) -> Double {
                n < 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * f(ink.r) + 0.7152 * f(ink.g) + 0.0722 * f(ink.b)
        }
        let surface = luminance(theme.resolve(.panel))
        for ink in [Ink.text, .muted, .accent] {
            #expect((surface + 0.05) / (luminance(theme.resolve(ink)) + 0.05) > 4.5)
        }
    }
    @Test func contentClipsAreBalancedForEveryPane() throws {
        var state = CanvasState()
        state.glass = true
        let layout = WorkspaceLayout(),
            frames = state.panes.frames(in: layout.workspaceRect(width: 1200, height: 800))
        let list = layout.draw(
            snapshot: WorkspaceSnapshot(), state: state, width: 1200, height: 800, frames: frames)
        var depth = 0, rounded = 0
        for command in list.commands {
            switch command {
            case .clip: depth += 1
            case .clipRounded:
                depth += 1
                rounded += 1
            case .unclip:
                depth -= 1
                #expect(depth >= 0)
            default: break
            }
        }
        #expect(depth == 0 && rounded == state.panes.leaves.count + 1)
        let data = try JSONEncoder().encode(list)
        #expect(
            try JSONDecoder().decode(DisplayList.self, from: data).commands.count
                == list.commands.count)
    }
    @Test func embeddedControlsTakePriorityOverDragging() {
        var list = DisplayList(width: 1000, height: 500)
        WorkspaceChrome.draw(width: 1000, into: &list)
        #expect(list.hit(x: 22, y: 19)?.action == .windowClose)
        #expect(list.hit(x: 44, y: 19)?.action == .windowMinimize)
        #expect(list.hit(x: 66, y: 19)?.action == .windowZoom)
        #expect(list.hit(x: 400, y: 19)?.action == .windowDrag)
        let frame = WorkspaceLayout().workspaceRect(width: 1000, height: 500)
        #expect(frame.y >= WorkspaceChrome.height)
    }
    @Test func paneHeaderControlsStayInsideSurface() {
        let state = CanvasState(), layout = WorkspaceLayout()
        let workspace = layout.workspaceRect(width: 1200, height: 800)
        let frames = state.panes.frames(in: workspace)
        let list = layout.draw(
            snapshot: WorkspaceSnapshot(), state: state, width: 1200, height: 800, frames: frames)
        for hit in list.hits where hit.action == .closePane {
            let frame = WorkspaceStyle.surface(
                frames[hit.value]!, gap: state.paneGap, workspace: workspace,
                edgeInsets: state.surfaceInsets)
            #expect(frame.contains(hit.rect.x, hit.rect.y))
            #expect(frame.contains(hit.rect.x + hit.rect.width, hit.rect.y + hit.rect.height))
            #expect(hit.rect.y + hit.rect.height <= frame.y + WorkspaceStyle.paneHeaderHeight)
        }
        let solidDividers = list.commands.filter {
            if case .fill(let rect, _) = $0 { return rect.height == 1 }
            return false
        }
        #expect(solidDividers.isEmpty)
    }
}

extension LightThemeTests {
    @Test func inspectorOmitsMissingValuesAndImplementationIDs() {
        let node = ResourceNode(id: "internal-only-id", title: "Notes", content: .folder)
        var state = CanvasState()
        state.selectedID = node.id
        state.panes = .leaf(Pane(id: "inspect", content: .inspector))
        let list = WorkspaceLayout().draw(
            snapshot: WorkspaceSnapshot(nodes: [node]), state: state, width: 900, height: 600,
            frames: [:])
        let text = list.commands.compactMap { command -> String? in
            if case .text(_, let value, _, _, _) = command { return value }
            return nil
        }
        #expect(
            !text.contains("Tokens") && !text.contains("Source") && !text.contains("Resource ID"))
        #expect(!text.contains("internal-only-id"))
        #expect(text.contains("Notes"))
    }
    @Test func inputWarningUsesReadableActionButtons() throws {
        let list = VoiceOverlayLayout().draw(
            .inputProblem("No microphone audio received", "Check the input device and try again."))
        let action = try #require(list.hits.first { $0.action == .microphoneInput })
        #expect(action.rect.width >= 120 && action.rect.height == 36)
        #expect(list.width == 400 && list.height >= action.rect.y + action.rect.height + 12)
        let wrapped = VoiceOverlayLayout().draw(
            .inputProblem(
                "No microphone audio received",
                String(repeating: "Check the selected input device and try again. ", count: 5)))
        #expect(wrapped.height > list.height)
        #expect(
            wrapped.hits.allSatisfy {
                $0.rect.y >= 0 && $0.rect.y + $0.rect.height <= wrapped.height
            })
        #expect(
            list.commands.contains {
                if case .rounded = $0 { return true }
                return false
            })
    }
}
