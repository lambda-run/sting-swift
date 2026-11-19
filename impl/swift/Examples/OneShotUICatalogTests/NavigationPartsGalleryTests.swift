import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Actual catalog composition checks, with no native application or responders.
@Suite("Navigation and composed overlay integration") struct NavigationPartsGalleryTests {
    private func prepare(
        _ state: inout UILibraryState, index: Int, width: Double = 1280, at time: Double = 0,
        available: Bool = true
    ) -> Double {
        state.navigationSelected = "c\(index)"
        let h = 1800.0, viewport = Rect(0, 0, width, h), columns = UILibrary.columns(width: width),
            usable = UILibrary.contentWidth(width) - UILibrary.inset * 2
        state.containerPorts.measure(
            .init(
                fullWidth: max(0, usable - 40),
                columnWidth: max(
                    0, (usable - Double(columns - 1) * UILibrary.cardGap) / Double(columns) - 40),
                viewport: viewport,
                at: time))
        state.overlayPorts.measure(
            .init(
                fullWidth: max(
                    0, (usable - Double(columns - 1) * UILibrary.cardGap) / Double(columns) - 40),
                viewport: viewport))
        return UILibrary.withComponentHeights(state: state) {
            let scroll = UILibrary.navigationScrollTarget(index, width: width, height: h)
            state.containerPorts.prepare(
                .init(
                    bodies: UILibrary.containerPortBodies(width: width, scroll: scroll),
                    viewport: Rect(
                        0, UILibrary.contentTop - 8, width, h - UILibrary.contentTop + 8),
                    at: time,
                    available: available,
                    reducedMotion: true))
            state.overlayPorts.prepare(
                .init(
                    bodies: UILibrary.overlayPortBodies(width: width, scroll: scroll),
                    viewport: viewport,
                    at: time,
                    available: available,
                    reducedMotion: true))
            return scroll
        }
    }
    private func draw(
        _ state: UILibraryState, width: Double = 1280, scroll: Double, at time: Double = 0,
        nativeInputs: Set<String> = []
    ) -> DisplayList {
        var presentation = UILibraryPresentation()
        presentation.time = time
        presentation.hintTime = time
        presentation.reduceMotion = true
        return UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(
                state: state, width: width, height: 1800, scroll: scroll,
                nativeOverlayInputs: nativeInputs, presentation: presentation)
        }
    }
    private func encoded(_ list: DisplayList) throws -> Data {
        return try canonicalTestJSON(list)
    }
    @Test func exactSourceNavigationAndOverlayOrderHasOneTargetPerCard() throws {
        #expect(
            Array(UILibrary.componentTitles[165...167]) == [
                "Collapsible sidebar", "Mobile tab bar", "Composable overlays",
            ])
        let nav = try #require(UILibrary.navigationGroups.first { $0.id == "navigation" }),
            overlays = try #require(UILibrary.navigationGroups.first { $0.id == "overlays" })
        #expect(
            nav.items.map(\.target) == [91, 14, 115, 116, 117, 18, 49, 47, 48, 165, 166, 152, 46])
        #expect(
            overlays.items.map(\.target) == [
                10, 11, 43, 44, 45, 95, 131, 132, 133, 134, 130, 167, 98,
            ])
        for width in [390.0, 767, 768, 1280] {
            var state = UILibraryState()
            _ = prepare(&state, index: 165, width: width)
            UILibrary.withComponentHeights(state: state) {
                let side = UILibrary.card(165, width: width),
                    phone = UILibrary.card(166, width: width),
                    parts = UILibrary.card(167, width: width)
                #expect(side.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
                #expect(
                    abs(side.height - (state.containerPorts.heights[165] ?? 0)) < 1e-8
                        && side.height > 400)
                #expect(
                    abs(phone.height - (state.containerPorts.heights[166] ?? 0)) < 1e-8
                        && phone.height > 440)
                #expect(
                    abs(parts.height - state.overlayPorts.parts.height) < 1e-8 && parts.height > 0)
                if UILibrary.columns(width: width) == 2 {
                    #expect(phone.width < side.width && parts.width < side.width)
                }
            }
        }
    }
    @Test func sourceSidebarSelectionAndVisibleHotkeyKeepCopiedOwnersIndependent() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 165)
        let copy = state,
            target = try #require(
                state.containerPorts.sidebar.model.layout?.rows.first { $0.item?.value == "inbox" }?
                    .id)
        let picked = state.containerPorts.activate(target, at: 1),
            effects = state.containerPorts.sidebar.takeEffects()
        #expect(
            picked && state.containerPorts.sidebar.model.value == "inbox"
                && copy.containerPorts.sidebar.model.value == "home")
        #expect(
            effects.contains {
                if case .focus(let id) = $0 { return id == target }
                return false
            })
        #expect(state.containerPorts.sidebar.focusedID == nil)
        let toggled = state.containerPorts.key("[", focused: nil, at: 1, modifiers: [.shift])
        #expect(toggled && state.containerPorts.sidebar.model.collapsed)
        let editing = state.containerPorts.key("[", focused: nil, at: 1, isEditing: true)
        #expect(!editing)
        _ = prepare(&state, index: 167, at: 2)
        let offscreen = state.containerPorts.key("[", focused: nil, at: 2)
        #expect(!offscreen && MemoryLayout<UILibraryState>.size <= 28 * 1024)
    }
    @Test func sourcePhoneRequestsOneToastAndClearsItsOwnInboxBadge() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 166)
        let copy = state, model = state.containerPorts.mobile.model,
            id = UILibraryMobileTabBarState.id
        let selected = state.containerPorts.activate(model.tabID("inbox", id: id), at: 1)
        #expect(
            selected && state.containerPorts.mobile.selected == "inbox"
                && state.containerPorts.mobile.inbox == 0)
        #expect(
            copy.containerPorts.mobile.selected == "home" && copy.containerPorts.mobile.inbox == 3)
        let action = state.containerPorts.activate(model.actionID(id: id), at: 1),
            effects = state.containerPorts.mobile.takeEffects()
        #expect(
            action
                && effects == [.toast(title: "New post", description: "Composer would open here")])
        #expect(state.containerPorts.mobile.model.focusedTarget == nil)
    }
    @Test func composedDialogUsesGlobalOverlayModalOwnerAndRealNativeSuppression() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 167, width: 390)
        let opened = state.overlayPorts.parts.activate("overlays.parts.rename.trigger", at: 1)
        #expect(
            opened && state.overlayPorts.activeModal == .parts
                && state.overlayPorts.hasPresentedModal)
        let scroll = prepare(&state, index: 167, width: 390, at: 1.3),
            field = try #require(state.overlayPorts.parts.nativeFields.first)
        let updated = state.overlayPorts.parts.updateNativeField(
            id: field.id, text: "NativeDialogDistinctValue", generation: field.generation, at: 1.3)
        #expect(
            updated && state.overlayPorts.parts.nativeFocus?.id == field.id
                && state.overlayPorts.parts.rename.actualFocus == nil)
        let gpu = draw(state, width: 390, scroll: scroll, at: 1.3),
            native = draw(state, width: 390, scroll: scroll, at: 1.3, nativeInputs: [field.id])
        let gpuJSON = String(decoding: try encoded(gpu), as: UTF8.self),
            nativeJSON = String(decoding: try encoded(native), as: UTF8.self)
        #expect(
            gpuJSON.contains("NativeDialogDistinctValue")
                && !nativeJSON.contains("NativeDialogDistinctValue"))
        #expect(
            !native.hits.contains {
                $0.value.hasPrefix("forms.submit.") || $0.value.hasPrefix("navigation.mobile.")
                    || $0.value == "reset"
            })
        #expect(native.hits.contains { $0.value == "overlays.parts.rename.save" })
        #expect(UIDrawingLayer.inspect(native.commands) != nil)
    }
    @Test func sourceRenameAndArchiveHaveSeparateAcknowledgedLifecycles() throws {
        var state = UILibraryState()
        _ = prepare(&state, index: 167)
        let opened = state.overlayPorts.parts.activate("overlays.parts.rename.trigger", at: 1)
        _ = prepare(&state, index: 167, at: 1.3)
        let field = try #require(state.overlayPorts.parts.nativeFields.first)
        let edited = state.overlayPorts.parts.updateNativeField(
            id: field.id, text: "  Launch plan  ", generation: field.generation, at: 1.3)
        let saved = state.overlayPorts.parts.activate("overlays.parts.rename.save", at: 1.3),
            effects = state.overlayPorts.parts.takeEffects()
        #expect(
            opened && edited && saved && state.overlayPorts.parts.name == "Launch plan"
                && !state.overlayPorts.parts.rename.open)
        #expect(
            effects.contains {
                if case .toast("Renamed", "Launch plan") = $0 { return true }
                return false
            })
        #expect(
            effects.contains {
                if case .restoreFocus("overlays.parts.rename.trigger") = $0 { return true }
                return false
            })
        let archive = state.overlayPorts.parts.activate("overlays.parts.archive.trigger", at: 2)
        _ = prepare(&state, index: 167, at: 2.3)
        #expect(
            archive && state.overlayPorts.parts.nativeFocus?.id == "overlays.parts.archive.cancel")
        let confirm = state.overlayPorts.parts.activate("overlays.parts.archive.action", at: 2.3)
        #expect(
            confirm && state.overlayPorts.parts.archive.busy && !state.overlayPorts.parts.archived)
        _ = prepare(&state, index: 167, at: 3.1)
        #expect(
            state.overlayPorts.parts.archived && !state.overlayPorts.parts.archive.open
                && state.overlayPorts.activeModal == nil)
    }
    @Test func actualCatalogCommandsStayFiniteAndStableForEveryNewDestination() throws {
        for width in [390.0, 1280] {
            for index in 165...167 {
                var state = UILibraryState()
                let scroll = prepare(&state, index: index, width: width)
                let a = draw(state, width: width, scroll: scroll),
                    b = draw(state, width: width, scroll: scroll)
                #expect(try encoded(a) == encoded(b))
                #expect(UIDrawingLayer.inspect(a.commands) != nil)
                #expect(
                    UILibrary.withComponentHeights(state: state) {
                        UILibrary.navigationSelection(
                            state, width: width, height: 1800, scroll: scroll)?.target
                    } == index)
            }
        }
    }
    @Test func suspendedModalDoesNotPublishPhantomControlsAndPermanentDisposalRevokesJobs() {
        var state = UILibraryState()
        _ = prepare(&state, index: 167)
        _ = state.overlayPorts.parts.activate("overlays.parts.archive.trigger", at: 1)
        _ = prepare(&state, index: 167, at: 1.3)
        _ = state.overlayPorts.parts.activate("overlays.parts.archive.action", at: 1.3)
        _ = prepare(&state, index: 167, at: 1.4, available: false)
        #expect(
            !state.overlayPorts.hasPresentedModal && state.overlayPorts.parts.nativeFields.isEmpty)
        state.overlayPorts.parts.unmount(at: 1.5)
        state.containerPorts.unmount(at: 1.5)
        let late = state.overlayPorts.parts.activate("overlays.parts.rename.trigger", at: 2),
            effects = state.overlayPorts.parts.takeEffects()
        #expect(
            !late && effects.isEmpty && state.overlayPorts.parts.nextDeadline == nil
                && state.containerPorts.nextDeadline == nil)
    }
}
