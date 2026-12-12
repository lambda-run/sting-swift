import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

@Suite("Composable overlays source fixture") struct ComposableOverlaysGalleryTests {
    let viewport = Rect(0, 0, 900, 700), body = Rect(40, 60, 340, 300)
    func prepare(
        _ s: inout UILibraryComposableOverlaysState, at t: Double = 0, body: Rect? = nil,
        available: Bool = true, reduced: Bool = true
    ) {
        s.prepare(
            in: body ?? self.body, viewport: viewport, at: t, available: available,
            reducedMotion: reduced)
    }
    @Test func renameTrimsAndResetsDraftOnEachRealOpenAndAcknowledgesNativeFocus() throws {
        var s = UILibraryComposableOverlaysState()
        prepare(&s)
        let opened = s.activate("rename.trigger", at: 0)
        #expect(opened && s.activeModal == "rename")
        let field = try #require(s.nativeFields.first), focus = try #require(s.nativeFocus)
        #expect(
            field.text == "Website redesign" && field.accessibilityLabel == "Name"
                && focus.id == field.id)
        #expect(s.rename.actualFocus == nil)
        let acknowledged = s.acknowledgeFocus(focus, focused: field.id)
        #expect(acknowledged)
        let edit = s.updateNativeField(
            id: field.id, text: "  New project  ", generation: field.generation, at: 0)
        #expect(edit)
        let enter = s.key("Enter", focused: field.id, at: 0)
        #expect(!enter && s.rename.open)
        let saved = s.activate("rename.save", at: 0)
        #expect(saved && s.name == "New project" && !s.rename.open)
        let effects = s.takeEffects()
        #expect(effects.contains(.toast(title: "Renamed", description: "New project")))
        prepare(&s, at: 0.2)
        _ = s.activate("rename.trigger", at: 0.2)
        let next = try #require(s.nativeFields.first)
        #expect(next.text == "New project" && next.generation > field.generation)
        let stale = s.updateNativeField(
            id: field.id, text: "Late old editor", generation: field.generation, at: 0.2)
        #expect(!stale)
    }
    @Test func emptyRenameCannotSaveAndCancelDoesNotChangeProject() throws {
        var s = UILibraryComposableOverlaysState()
        prepare(&s)
        _ = s.activate("rename.trigger", at: 0)
        let f = try #require(s.nativeFields.first)
        _ = s.updateNativeField(id: f.id, text: " \n ", generation: f.generation, at: 0)
        let blocked = s.activate("rename.save", at: 0)
        #expect(!blocked && s.rename.open && s.name == "Website redesign")
        let cancelled = s.activate("rename.cancel", at: 0)
        #expect(cancelled && s.name == "Website redesign")
        prepare(&s, at: 0.2)
        _ = s.activate("rename.trigger", at: 0.2)
        #expect(s.draft == "Website redesign")
    }
    @Test func detailsStartsAtStartEdgeAndBothDefaultOnSwitchesResetAfterUnmount() {
        var s = UILibraryComposableOverlaysState()
        prepare(&s)
        _ = s.activate("details.trigger", at: 0)
        #expect(
            s.details.panel.x == 0 && s.details.panel.width == 380 && s.details.content.notify
                && s.details.content.sidebar)
        let toggled = s.activate("details.notify", at: 0)
        #expect(toggled && !s.details.content.notify)
        let done = s.activate("details.done", at: 0)
        #expect(done)
        prepare(&s, at: 0.2)
        _ = s.activate("details.trigger", at: 0.2)
        #expect(s.details.content.notify && s.details.content.sidebar)
    }
    @Test func archiveWaits700msCancelFirstAndOutsideNeverDismissesPending() throws {
        var s = UILibraryComposableOverlaysState()
        prepare(&s)
        _ = s.activate("archive.trigger", at: 0)
        #expect(s.nativeFocus?.id == "overlays.parts.archive.cancel")
        let action = s.activate("archive.action", at: 0)
        #expect(action && s.archive.busy && s.providerDeadline == 0.7)
        let outside = s.pointerOutside(at: 0.2)
        #expect(outside && s.archive.open)
        let escape = s.key("Escape", at: 0.2)
        #expect(escape && s.archive.open)
        prepare(&s, at: 0.699)
        #expect(!s.archived && s.archive.busy)
        prepare(&s, at: 0.7)
        #expect(s.archived && !s.archive.open && !s.archive.busy)
        prepare(&s, at: 1)
        let disabled = s.activate("archive.trigger", at: 1)
        #expect(!disabled)
    }
    @Test func sharedTriggerTooltipPopoverAndNestedHoverCardRespectTheirDelays() {
        var s = UILibraryComposableOverlaysState()
        prepare(&s)
        s.hover("overlays.parts.info.trigger", inside: true, at: 0)
        prepare(&s, at: 0.299)
        #expect(!s.tooltip.open)
        prepare(&s, at: 0.3)
        #expect(s.tooltip.open)
        let opened = s.activate("info.trigger", at: 0.3)
        #expect(opened && s.info.open && s.tooltip.open)
        #expect(
            s.info.content.composition.side == .top && s.info.content.composition.sideOffset == 10
                && s.info.content.composition.arrow)
        s.hover("overlays.parts.info.owner", inside: true, at: 0.3)
        prepare(&s, at: 0.599)
        #expect(!s.person.open)
        prepare(&s, at: 0.6)
        #expect(s.person.open && s.person.panel.width == 200 && s.person.content.composition.arrow)
        let p = s.person.presentedPanel
        _ = s.pointerDown(x: p.x + 10, y: p.y + 10, at: 0.6)
        #expect(s.info.open && s.person.open)
        let gotit = s.activate("info.gotit", at: 0.6)
        #expect(gotit && !s.info.open && !s.person.open)
    }
    @Test func nestedHoverCardAnchorsToActualOwnerRowAfterLongTitleWraps() throws {
        var s = UILibraryComposableOverlaysState()
        prepare(&s)
        _ = s.activate("rename.trigger", at: 0)
        let field = try #require(s.nativeFields.first)
        let longName = String(repeating: "Project planning ", count: 8)
        _ = s.updateNativeField(id: field.id, text: longName, generation: field.generation, at: 0)
        _ = s.activate("rename.save", at: 0)
        prepare(&s, at: 1)
        _ = s.activate("info.trigger", at: 1)
        #expect(s.info.content.ownerRect.y > 37)
        s.hover("overlays.parts.info.owner", inside: true, at: 1)
        prepare(&s, at: 1.3)
        #expect(s.person.open && s.person.anchor == s.info.presentedRect(s.info.content.ownerRect))
        var list = DisplayList(width: 900, height: 700)
        s.drawOverlay(viewport: viewport, into: &list)
        let owner = try #require(list.hits.first { $0.value == "overlays.parts.info.owner" })
        #expect(owner.rect == s.person.anchor)
    }
    @Test func offscreenAnchorClosesFloatingPartsAndRetainsModalNativeFieldGeneration() throws {
        var s = UILibraryComposableOverlaysState()
        prepare(&s)
        _ = s.activate("info.trigger", at: 0)
        prepare(&s, at: 1, body: Rect(40, -1000, 340, 300))
        #expect(!s.info.open && s.overlayPanels.isEmpty)
        prepare(&s, at: 1)
        _ = s.activate("rename.trigger", at: 1)
        let before = try #require(s.nativeFields.first)
        prepare(&s, at: 2, body: Rect(40, -1000, 340, 300))
        let after = try #require(s.nativeFields.first)
        #expect(s.rename.open && after.generation == before.generation && after.text == before.text)
        s.unmount(at: 2)
        let late = s.updateNativeField(
            id: after.id, text: "Late", generation: after.generation, at: 3)
        #expect(!late && s.nativeFields.isEmpty)
    }
    @Test func measurementAndDrawingArePureAndModalAppendPreservesExistingHitPrefix() throws {
        var s = UILibraryComposableOverlaysState()
        let h = s.measure(width: 340, viewportWidth: 900), revision = s.measurementRevision
        let again = s.measure(width: 340, viewportWidth: 900)
        #expect(h == again && revision == s.measurementRevision && s.lastTime == 0 && !s.available)
        prepare(&s)
        _ = s.activate("rename.trigger", at: 0)
        prepare(&s, at: 1)
        var a = DisplayList(width: 900, height: 700)
        a.hits.append(HitRegion(Rect(0, 0, 10, 10), .choose, "caller.prefix"))
        s.drawOverlay(viewport: viewport, into: &a)
        #expect(a.hits.first?.value == "caller.prefix")
        var b = DisplayList(width: 900, height: 700)
        b.hits.append(HitRegion(Rect(0, 0, 10, 10), .choose, "caller.prefix"))
        s.drawOverlay(viewport: viewport, into: &b)
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        #expect(try e.encode(a) == e.encode(b))
        #expect(UIDrawingLayer.inspect(a.commands) != nil)
    }
    @Test func temporaryOwnerUnavailabilityAcceptsFinalNativeTextAndStillPaintsCard() throws {
        var s = UILibraryComposableOverlaysState()
        prepare(&s)
        _ = s.activate("rename.trigger", at: 0)
        let field = try #require(s.nativeFields.first)
        prepare(&s, at: 0.2, available: false)
        let final = s.updateNativeField(
            id: field.id, text: "Final native edit", generation: field.generation, at: 0.2)
        #expect(final && s.draft == "Final native edit")
        var list = DisplayList(width: 900, height: 700)
        s.draw(in: body, into: &list)
        #expect(!list.commands.isEmpty && list.hits.isEmpty)
    }
    @Test func hiddenOwnerRetainsArchiveDeadlineAndStopsContinuousAnimation() {
        var s = UILibraryComposableOverlaysState()
        prepare(&s, reduced: false)
        _ = s.activate("archive.trigger", at: 0)
        _ = s.activate("archive.action", at: 0)
        prepare(&s, at: 0.2, available: false, reduced: false)
        #expect(s.archive.open && !s.isAnimating && s.providerDeadline == 0.7)
        prepare(&s, at: 0.7, available: false, reduced: false)
        #expect(s.archived && !s.archive.open && s.providerDeadline == nil && !s.isAnimating)
    }
}
