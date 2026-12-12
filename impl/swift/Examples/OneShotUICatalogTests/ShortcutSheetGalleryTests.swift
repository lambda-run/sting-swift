import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("ShortcutSheet gallery source fixture") struct ShortcutSheetGalleryTests {
    let viewport = Rect(0, 0, 1000, 700), body = Rect(40, 60, 320, 500)
    func prepare(
        _ state: inout UILibraryShortcutSheetState, at time: Double = 0, body: Rect? = nil,
        available: Bool = true, reduced: Bool = true
    ) {
        state.prepare(
            in: body ?? self.body, viewport: viewport, at: time, available: available,
            reducedMotion: reduced)
    }
    @Test func inlineFixtureHasOnlyGeneralAndNavigationAndOpenAllQuestionMark() {
        var state = UILibraryShortcutSheetState()
        prepare(&state)
        var list = DisplayList(width: 1000, height: 700)
        state.draw(in: body, into: &list)
        #expect(
            list.hits.filter { $0.accessibility.role == .group }.map(\.accessibility.label) == [
                "General", "Navigation",
            ])
        #expect(
            list.hits.contains {
                $0.value == "data.shortcuts.trigger" && $0.accessibility.role == .button
                    && $0.accessibility.label == "Open all keyboard shortcuts"
            })
        #expect(!list.hits.contains { $0.accessibility.label == "Editing" })
        #expect(
            list.commands.contains {
                if case .centerText(_, "?", 11, _, true) = $0 { return true }
                return false
            })
        #expect(
            state.inlineSheet.columns == 1 && !state.open && !state.isModal
                && state.overlayPanels.isEmpty)
        let question = state.key("?", at: 0),
            theme = state.key("L", at: 0, modifiers: [.command, .shift])
        #expect(!question && !theme && !state.open)
    }
    @Test func openAllCommitsControlledDialogAndYieldsOnlyCloseAutofocus() {
        var state = UILibraryShortcutSheetState()
        prepare(&state)
        let opened = state.activate("data.shortcuts.trigger", at: 0), effects = state.takeEffects()
        #expect(opened && state.open && state.mounted && state.isModal)
        #expect(effects == [.openChanged(true), .focus("data.shortcuts.close")])
        #expect(
            state.dialog.root.content.sheetLayout?.sections.map(\.title) == [
                "General", "Navigation", "Editing",
            ])
        #expect(
            state.dialog.root.content.sheetLayout?.columnCount == 2
                && state.dialog.root.panel.width == 640)
        state.focus("data.shortcuts.close", at: 0)
        #expect(
            state.dialog.root.actualFocus == "data.shortcuts.close"
                && state.dialog.root.pendingFocus == nil)
        let tab = state.key("Tab", focused: "data.shortcuts.close", at: 0),
            tabEffects = state.takeEffects()
        #expect(tab && tabEffects == [.focus("data.shortcuts.close")])
        let save = state.key("S", focused: "data.shortcuts.close", at: 0, modifiers: [.command])
        #expect(!save && state.open)
    }
    @Test func closeBackdropAndEscapeRestoreTriggerAndKeepModalMaskThroughFiniteExit() {
        for action in ["data.shortcuts.close", "data.shortcuts.outside", "Escape"] {
            var state = UILibraryShortcutSheetState()
            prepare(&state, reduced: false)
            _ = state.activate("data.shortcuts.trigger", at: 0)
            _ = state.takeEffects()
            prepare(&state, at: 1, reduced: false)
            let closed =
                action == "Escape" ? state.key("Escape", at: 1) : state.activate(action, at: 1)
            let effects = state.takeEffects()
            #expect(
                closed && !state.open && state.mounted && state.isModal
                    && effects == [.openChanged(false), .restoreFocus])
            var exiting = DisplayList(width: 1000, height: 700)
            state.drawOverlays(viewport: viewport, into: &exiting)
            #expect(exiting.hits.isEmpty && !exiting.commands.isEmpty)
            prepare(&state, at: 1.21, reduced: false)
            let complete = state.takeEffects()
            #expect(
                !state.mounted && !state.isModal && state.overlayPanels.isEmpty
                    && !state.isAnimating && state.nextDeadline == nil
                    && complete == [.exitComplete])
        }
    }
    @Test func modalTracksViewportWhileAnchorScrollsOffscreenAndHiddenOwnerStopsFrames() {
        var state = UILibraryShortcutSheetState()
        prepare(&state, reduced: false)
        _ = state.activate("data.shortcuts.trigger", at: 0)
        _ = state.takeEffects()
        prepare(&state, at: 1, body: Rect(40, -2000, 320, 500), reduced: false)
        #expect(state.open && state.isModal && state.overlayPanels.count == 1)
        var list = DisplayList(width: 1000, height: 700)
        state.drawOverlays(viewport: viewport, into: &list)
        #expect(list.hits.contains { $0.accessibility.label == "Editing" })
        prepare(&state, at: 2, available: false, reduced: false)
        #expect(
            state.open && !state.isModal && state.overlayPanels.isEmpty && !state.isAnimating
                && state.nextDeadline == nil)
        var hidden = DisplayList(width: 1000, height: 700)
        state.drawOverlays(viewport: viewport, into: &hidden)
        #expect(hidden.commands.isEmpty && hidden.hits.isEmpty)
    }
    @Test func measurementAndDrawingArePureAndOverlayAppendsPreserveCallerPrefix() throws {
        var state = UILibraryShortcutSheetState()
        let height = state.measure(width: 320, viewportWidth: 1000),
            revision = state.measurementRevision
        let again = state.measure(width: 320, viewportWidth: 1000)
        #expect(
            height == again && state.measurementRevision == revision && state.lastTime == 0
                && !state.available)
        prepare(&state)
        _ = state.activate("data.shortcuts.trigger", at: 0)
        prepare(&state, at: 1)
        var first = DisplayList(width: 1000, height: 700)
        first.hits.append(HitRegion(Rect(1, 2, 3, 4), .choose, "caller.prefix"))
        state.drawOverlays(viewport: viewport, focused: "data.shortcuts.close", into: &first)
        var second = DisplayList(width: 1000, height: 700)
        second.hits.append(HitRegion(Rect(1, 2, 3, 4), .choose, "caller.prefix"))
        state.drawOverlays(viewport: viewport, focused: "data.shortcuts.close", into: &second)
        #expect(try canonicalTestJSON(first) == canonicalTestJSON(second))
        #expect(
            first.hits.first?.value == "caller.prefix"
                && UIDrawingLayer.inspect(first.commands) != nil)
        #expect(state.measurementRevision == revision)
    }
    @Test func callerPreventionReservedModifiersAndUnmountDoNotCreateRequests() {
        var state = UILibraryShortcutSheetState(hotkey: true)
        prepare(&state)
        let prevented = state.activate("data.shortcuts.trigger", at: 0, defaultPrevented: true)
        let editing = state.key("?", at: 0, isEditing: true),
            composing = state.key("?", at: 0, isComposing: true),
            command = state.key("?", at: 0, modifiers: [.command])
        let firstEffects = state.takeEffects()
        #expect(!prevented && !editing && !composing && !command && firstEffects.isEmpty)
        let opened = state.key("?", at: 0, modifiers: [.shift])
        #expect(opened && state.open)
        state.unmount(at: 1)
        let effects = state.takeEffects(), late = state.activate("data.shortcuts.trigger", at: 2)
        #expect(effects == [.restoreFocus] && !late && !state.mounted && !state.isModal)
    }
}
