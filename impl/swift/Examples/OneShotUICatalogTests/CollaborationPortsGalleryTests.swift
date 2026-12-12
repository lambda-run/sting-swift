import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct CollaborationPortsGalleryTests {
    private func measured(_ width: Double) -> UILibraryState {
        var state = UILibraryState()
        let columns = UILibrary.columns(width: width)
        let column = max(
            0,
            (UILibrary.contentWidth(width) - UILibrary.inset * 2 - Double(columns - 1)
                * UILibrary.cardGap) / Double(columns) - 40)
        state.collaborationPorts.measure(
            .init(
                fullWidth: max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
                columnWidth: column,
                viewport: Rect(0, 0, width, 1100)))
        return state
    }
    @Test func newCardsFollowTheirMenuOrderAndUseSourceColumnSpans() throws {
        let section = try #require(UILibrary.navigationGroups.first { $0.id == "collaboration" })
        #expect(section.items.map(\.target) == [127, 128, 129])
        #expect(UILibrary.componentTitles[130] == "Notification centre")
        #expect(Set(UILibrary.componentOrder) == Set(0..<UILibrary.componentCount))
        for width in [390.0, 768, 1280] {
            let state = measured(width)
            UILibrary.withComponentHeights(state: state) {
                let full = UILibrary.contentWidth(width) - UILibrary.inset * 2
                for index in [127, 129] {
                    #expect(UILibrary.card(index, width: width).width == full)
                }
                if UILibrary.columns(width: width) > 1 {
                    for index in [128, 130] {
                        #expect(UILibrary.card(index, width: width).width < full)
                    }
                }
                let a = UILibrary.card(127, width: width), b = UILibrary.card(128, width: width),
                    c = UILibrary.card(129, width: width)
                #expect(
                    b.y >= a.y + a.height + UILibrary.cardGap
                        && c.y >= b.y + b.height + UILibrary.cardGap)
                for index in 127...130 {
                    #expect(
                        UILibrary.card(index, width: width).height
                            == state.collaborationPorts.heights[index])
                }
            }
        }
    }
    @Test func copiedOwnersKeepDraftsNotificationsAndHeightScopesIndependent() {
        var original = measured(1280)
        let viewport = Rect(0, UILibrary.contentTop - 8, 1280, 1000)
        let scroll = UILibrary.withComponentHeights(state: original) {
            UILibrary.navigationScrollTarget(130, width: 1280, height: 1100)
        }
        let bodies = UILibrary.withComponentHeights(state: original) {
            UILibrary.collaborationBodies(width: 1280, scroll: scroll)
        }
        original.collaborationPorts.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        var changed = original
        changed.collaborationPorts.comments.input("A reply", thread: "t0")
        changed.collaborationPorts.inbox.setDraft("A message")
        let simulated = changed.collaborationPorts.notifications.activate(
            "overlays.notifications.simulate", at: 1)
        #expect(simulated)
        #expect(original.collaborationPorts.comments.model.drafts["t0"] == nil)
        #expect(original.collaborationPorts.inbox.model.draft.isEmpty)
        #expect(
            changed.collaborationPorts.notifications.bell.items.count == original.collaborationPorts
                .notifications.bell.items.count + 1)
        UILibrary.withComponentHeights(state: original) {
            let before = UILibrary.card(127, width: 1280)
            UILibrary.withComponentHeights(state: changed) {
                #expect(
                    UILibrary.card(129, width: 1280).height
                        == changed.collaborationPorts.inbox.contentHeight)
            }
            #expect(UILibrary.card(127, width: 1280) == before)
        }
    }
    @Test func nativeInboxEditorsSuppressOnlyTheirOwnGpuContents() throws {
        let width = 1280.0, viewport = Rect(0, UILibrary.contentTop - 8, width, 1000)
        var state = measured(width)
        state.collaborationPorts.inbox.setDraft("composerTOKEN")
        state.collaborationPorts.inbox.setQuery("searchTOKEN")
        let scroll = UILibrary.withComponentHeights(state: state) {
            UILibrary.navigationScrollTarget(129, width: width, height: 1100)
        }
        let bodies = UILibrary.withComponentHeights(state: state) {
            UILibrary.collaborationBodies(width: width, scroll: scroll)
        }
        state.collaborationPorts.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 1,
                reducedMotion: true))
        let editor = try #require(
            state.collaborationPorts.inbox.editors.first { $0.editor == .composer })
        var list = DisplayList(width: width, height: 1100)
        state.collaborationPorts.draw(
            129, in: try #require(bodies[129]), nativeInputs: [editor.id], into: &list)
        let text = list.commands.compactMap { command -> String? in
            switch command {
            case .text(_, let t, _, _, _), .centerText(_, let t, _, _, _),
                .rightText(_, let t, _, _, _):
                return t
            case .styledText(_, let runs, _, _): return runs.map(\.text).joined()
            default: return nil
            }
        }.joined(separator: " ")
        #expect(text.contains("searchTOKEN") && !text.contains("composerTOKEN"))
        #expect(list.hits.first { $0.value == editor.id }?.accessibility.hidden == true)
    }
    @Test func unavailableOwnersStopVisualAndDemoClocksWithoutRngCatchup() {
        let width = 390.0, viewport = Rect(0, UILibrary.contentTop - 8, width, 1000)
        var state = measured(width)
        let bodies = UILibrary.withComponentHeights(state: state) {
            UILibrary.collaborationBodies(width: width)
        }
        state.collaborationPorts.prepare(
            .init(
                bodies: bodies,
                viewport: viewport,
                at: 0,
                available: false,
                reducedMotion: false))
        let random = state.collaborationPorts.presence.randomDrawCount
        for now in [1.0, 100, 1000] {
            state.collaborationPorts.advancePresentation(at: now)
            state.collaborationPorts.measure(
                .init(
                    fullWidth: 294,
                    columnWidth: 294,
                    viewport: viewport))
            state.collaborationPorts.prepare(
                .init(
                    bodies: bodies,
                    viewport: viewport,
                    at: now,
                    available: false,
                    reducedMotion: false))
        }
        #expect(state.collaborationPorts.presence.randomDrawCount == random)
        #expect(
            !state.collaborationPorts.isAnimating && state.collaborationPorts.nextDeadline == nil)
    }
}
