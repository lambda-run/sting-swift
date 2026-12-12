import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct CommandPaletteCatalogTests {
    func prepare(
        _ state: inout UILibraryCommandPalettesState, width: Double = 600, at now: Double = 0,
        available: Bool = true, bodyY: Double = 100, reduced: Bool = true
    ) {
        state.prepare(
            in: Rect(30, bodyY, width, 700), viewport: Rect(0, 0, width + 60, 800), at: now,
            available: available, reducedMotion: reduced)
    }
    @Test func measureIsPureAndFixturesHaveAuthoredIdentitiesAndDeterministic2400IssuePool() {
        var state = UILibraryCommandPalettesState(kind: .pagesAndAsync)
        let narrow = state.measure(width: 300, viewportWidth: 360),
            wide = state.measure(width: 900, viewportWidth: 960)
        #expect(
            narrow > wide && state.lastTime == 0 && state.model.lastTime == 0
                && state.model.layout == nil && state.nextDeadline == nil && !state.available)
        #expect(
            state.model.commands.map(\.id) == [
                "new-issue", "assign", "status", "labels", "inbox", "settings", "theme",
            ])
        #expect(
            UILibraryCommandPalettesState.people == [
                "Alex Lee", "Bea Kim", "Chris Moe", "Dana Ng", "Eli Park", "Fay Ito", "Gus Roy",
                "Hana Ali", "Ivo Berg", "Jo Marsh", "Kai Sun", "Lea Brun",
            ])
        let issues = UILibraryCommandPalettesState.issues
        #expect(
            issues.count == 2400 && issues.first?.number == 1000
                && issues.first?.title == "Fix date picker" && issues.last?.number == 3399)
        #expect(issues[1].title == "Add data grid" && issues[1].team == "Platform")
    }
    @Test func fakeIssueAPIUsesExactDebounceLatencyAndCompletesAcrossClockJump() {
        var state = UILibraryCommandPalettesState(kind: .pagesAndAsync)
        prepare(&state, at: 1)
        _ = state.activate(state.id + ".open", at: 1)
        state.input("fix", at: 1.01)
        #expect(state.model.loading && abs((state.nextOwnerDeadline ?? 0) - 1.16) < 1e-9)
        prepare(&state, at: 1.16)
        #expect(state.model.loading && abs((state.nextOwnerDeadline ?? 0) - 1.49) < 1e-9)
        prepare(&state, at: 1.5)
        #expect(
            !state.model.loading && state.model.list.count == 240 && state.model.virtualized
                && state.model.list.first?.command.id == "i:1000")
        #expect(
            state.model.list.first?.command.hint == "#1000 · Web"
                && (state.model.layout?.renderedRows.count ?? 1000) < 40)
        state.input("a", at: 2)
        prepare(&state, at: 10)
        #expect(
            !state.model.loading
                && state.model.list.filter { $0.command.group == "Issues" }.count == 400
                && state.nextOwnerDeadline == nil)
    }
    @Test func warmFourHundredResultGalleryFramesDoNotReplanOrRemeasureThePalette() {
        var state = UILibraryCommandPalettesState(kind: .pagesAndAsync)
        prepare(&state, at: 1)
        state.setOpen(true, at: 1)
        state.input("a", at: 1.01)
        prepare(&state, at: 2)
        let planned = state.model.layoutRevision, measured = state.model.measurementRevision,
            window = state.model.windowRevision
        #expect(state.model.list.count >= 400)
        for frame in 0..<20 {
            prepare(&state, at: 2 + Double(frame) / 60)
            var drawing = DisplayList(width: 660, height: 800)
            state.draw(in: Rect(30, 100, 600, 700), nativeInput: true, into: &drawing)
            state.drawOverlay(viewport: Rect(0, 0, 660, 800), nativeInput: true, into: &drawing)
        }
        #expect(
            state.model.layoutRevision == planned && state.model.measurementRevision == measured
                && state.model.windowRevision == window)
    }
    @Test func peopleNestedQueriesCancelSupersededProviderAndBackRestoresRootQuery() throws {
        var state = UILibraryCommandPalettesState(kind: .pagesAndAsync)
        prepare(&state, at: 1)
        state.setOpen(true, at: 1)
        let assign = try #require(state.model.list.firstIndex { $0.command.id == "assign" })
        _ = state.activate(state.id + ".option.\(assign)", at: 1.1)
        #expect(
            state.model.pageIDs == ["assign"] && state.model.searchPlaceholder == "Search people…")
        prepare(&state, at: 1.25)
        #expect(abs((state.nextOwnerDeadline ?? 0) - 1.5) < 1e-9)
        state.input("be", at: 1.3)
        prepare(&state, at: 1.51)
        #expect(state.model.loading && state.model.list.isEmpty)
        prepare(&state, at: 1.71)
        #expect(state.model.list.map { $0.command.label } == ["Bea Kim", "Ivo Berg"])
        _ = state.key(.backspace, at: 1.8)
        #expect(state.model.pageIDs == ["assign"], "Nonempty native text stays in the editor")
        state.input("", at: 1.9)
        _ = state.key(.backspace, at: 2)
        #expect(
            state.model.pages.isEmpty && state.model.query.isEmpty && state.model.loader == "issues"
        )
    }
    @Test func selectedActionWaitsForFocusAndRemoteRecentIDsDoNotInventStaticRecentRows() throws {
        var state = UILibraryCommandPalettesState(kind: .pagesAndAsync)
        prepare(&state, at: 1)
        state.setOpen(true, at: 1)
        state.input("fix", at: 1.01)
        prepare(&state, at: 2)
        _ = state.takeEffects()
        _ = state.activate(state.id + ".option.0", at: 2.1)
        let effects = state.takeEffects(),
            token = try #require(
                effects.compactMap {
                    if case .restoreFocus(let t) = $0 { return t }
                    return nil
                }.first)
        #expect(
            state.last.isEmpty
                && effects.contains(
                    .persistRecents(key: "showcase:palette-recents", ids: ["i:1000"]))
        )
        state.didRestoreFocus(token: token, at: 2.11)
        let run = state.takeEffects()
        #expect(
            state.last == "Opened #1000 Fix date picker"
                && run.contains(.run("Opened #1000 Fix date picker")))
        state.setOpen(true, at: 3)
        #expect(!state.model.list.contains(where: { $0.recent }))
    }
    @Test func globalBasicUsesInjectedRealNativeCommandsAndSurvivesOffscreenCard() throws {
        var state = UILibraryCommandPalettesState(
            kind: .basic,
            commands: [
                .init(
                    id: "spec-real", label: "Actual component", group: "Components",
                    keywords: ["real", "native"], action: "navigate.actual")
            ])
        prepare(&state, at: 1)
        let trigger = try #require(state.triggerBounds(in: Rect(30, 100, 600, 700)))
        #expect(trigger.x == 30 && trigger.y > 100)
        _ = state.activate(state.id + ".open", at: 1.1)
        prepare(&state, at: 2, bodyY: -3000)
        #expect(
            state.isOpen && state.editorID == "overlays.palette.basic.input"
                && state.editorBounds != nil)
        var list = DisplayList(width: 660, height: 800)
        state.drawOverlay(viewport: Rect(0, 0, 660, 800), nativeInput: true, into: &list)
        #expect(list.hits.first { $0.value == state.editorID }?.accessibility.hidden == true)
        #expect(list.hits.contains { $0.value == state.id + ".shield" })
        let shield = state.activate(state.id + ".shield", at: 2)
        #expect(shield && state.isOpen)
        let outside = state.activate(state.id + ".outside", at: 2.1)
        #expect(outside && !state.isOpen)
    }
    @Test func hiddenOwnerCompletesProviderAndReappearsWithSameOpenQueryPageAndResults() throws {
        var state = UILibraryCommandPalettesState(kind: .pagesAndAsync)
        prepare(&state, at: 1)
        state.setOpen(true, at: 1)
        state.input("fix", at: 1.01)
        prepare(&state, at: 1.2, available: false)
        #expect(
            state.isOpen && state.editorText == "fix" && state.model.loading && !state.isAnimating
                && state.editorBounds == nil)
        prepare(&state, at: 4, available: false)
        #expect(
            state.isOpen && !state.model.loading && state.model.list.count == 240
                && state.nextDeadline == nil && !state.isAnimating)
        prepare(&state, at: 5)
        #expect(
            state.isOpen && state.editorText == "fix" && state.model.list.count == 240
                && state.editorBounds != nil)
        state.input("Assign", at: 6)
        let assign = try #require(state.model.list.firstIndex { $0.command.id == "assign" })
        _ = state.activate(state.id + ".option.\(assign)", at: 6.1)
        prepare(&state, at: 9, available: false)
        #expect(
            state.model.pageIDs == ["assign"] && state.model.list.count == 12
                && state.model.query.isEmpty && state.nextDeadline == nil)
        prepare(&state, at: 10)
        #expect(state.model.pageIDs == ["assign"] && state.model.list.count == 12)
    }
    @Test func unmountCancelsOwnedWorkAndStaleClockCannotRestartOrMutateIt() {
        var state = UILibraryCommandPalettesState(kind: .pagesAndAsync)
        prepare(&state, at: 1)
        state.setOpen(true, at: 1)
        state.input("fix", at: 1.1)
        prepare(&state, at: 1.26)
        #expect(state.nextOwnerDeadline != nil)
        state.input("stale", at: 1.2)
        #expect(state.editorText == "fix")
        state.unmount(at: 1.3)
        prepare(&state, at: 10)
        #expect(
            !state.isOpen && !state.hasOverlay && state.nextDeadline == nil && !state.isAnimating
                && state.model.issuedRequest == nil)
    }
}
