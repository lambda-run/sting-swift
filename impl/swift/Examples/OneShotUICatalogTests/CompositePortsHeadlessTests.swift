import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Pure root layout/effect ownership. This suite never creates a native editor,
/// HTML provider, application, window, event, clipboard or system responder.
@Suite("Composite catalog headless integration") struct CompositePortsHeadlessTests {
    private func viewport(_ width: Double) -> Rect {
        Rect(0, UILibrary.contentTop - 8, width, 2000 - UILibrary.contentTop + 8)
    }
    @discardableResult private func prepare(
        _ state: inout UILibraryState, width: Double = 1280, card: Int = 151, at time: Double = 0,
        reduced: Bool = true, available: Bool = true
    ) -> Double {
        let area = viewport(width),
            full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(151, width: width).width - 40)
        var scroll = 0.0
        for _ in 0..<4 {
            let before = state.compositePorts.heights
            state.compositePorts.measure(
                .init(
                    fullWidth: full,
                    columnWidth: column,
                    viewport: area))
            scroll = UILibrary.withComponentHeights(state: state) {
                let target = UILibrary.navigationScrollTarget(card, width: width, height: 2000)
                state.compositePorts.prepare(
                    .init(
                        bodies: UILibrary.compositePortBodies(width: width, scroll: target),
                        viewport: area,
                        at: time,
                        available: available,
                        reducedMotion: reduced))
                return target
            }
            if before == state.compositePorts.heights { break }
        }
        return scroll
    }
    private func draw(
        _ state: UILibraryState, width: Double = 1280, scroll: Double, at time: Double = 0,
        nativeInputs: Set<String> = []
    ) -> DisplayList {
        var p = UILibraryPresentation()
        p.time = time
        p.hintTime = time
        p.reduceMotion = true
        return UILibrary.withComponentHeights(state: state) {
            UILibrary.draw(
                state: state, width: width, height: 2000, scroll: scroll, nativeField: false,
                nativeCompositeInputs: nativeInputs, presentation: p)
        }
    }
    @Test func finalThreeCardsKeepPhysicalSourceOrderAndNativeColumnSpans() throws {
        #expect(
            Array(UILibrary.componentTitles[151...153]) == [
                "Address autocomplete", "Mega menu", "AI canvas",
            ])
        for width in [390.0, 1280] {
            var state = UILibraryState()
            _ = prepare(&state, width: width, card: 153)
            UILibrary.withComponentHeights(state: state) {
                let full = UILibrary.contentWidth(width) - UILibrary.inset * 2
                for i in 151...153 {
                    let card = UILibrary.card(i, width: width)
                    #expect(card.height == state.compositePorts.heights[i] && card.height > 0)
                    #expect(card.width <= full)
                    if i > 151 { #expect(card.width == full) }
                }
                if width == 1280 { #expect(UILibrary.card(151, width: width).width < full) }
            }
        }
        let order = UILibrary.componentOrder, mentions = try #require(order.firstIndex(of: 108)),
            address = try #require(order.firstIndex(of: 151)),
            emoji = try #require(order.firstIndex(of: 120)),
            mega = try #require(order.firstIndex(of: 152)),
            context = try #require(order.firstIndex(of: 46))
        #expect(mentions < address && address < emoji && mega < context)
    }
    @Test func addressUsesPreparedNativeDescriptorsWithoutInventingResponderAcceptance() throws {
        var state = UILibraryState()
        var scroll = prepare(&state, width: 390)
        _ = state.compositePorts.takeEffects()
        let field = try #require(state.compositePorts.address.fields.first { $0.field == .street }),
            needle = "Bahn"
        let accepted = state.compositePorts.address.updateField(
            id: field.id, text: needle, at: 0.1, generation: field.generation)
        #expect(accepted)
        scroll = prepare(&state, width: 390, at: 0.1)
        #expect(
            state.compositePorts.address.model.matches.count == 2
                && state.compositePorts.address.model.focused == nil)
        let gpu = draw(state, width: 390, scroll: scroll, at: 0.1),
            native = draw(state, width: 390, scroll: scroll, at: 0.1, nativeInputs: [field.id])
        #expect(
            gpu.commands.contains {
                if case .text(_, let value, _, _, _) = $0 { return value == needle }
                return false
            })
        #expect(
            !native.commands.contains {
                if case .text(_, let value, _, _, _) = $0 { return value == needle }
                return false
            })
        #expect(native.hits.contains { $0.value == field.id })
        #expect(native.hits.contains { $0.value == "forms.address.option.0" })
        #expect(
            field.contentFrame.height > 0
                && field.frame.contains(field.contentFrame, tolerance: 0.01))
        let ignored = state.compositePorts.address.updateField(
            id: field.id, text: "stale", at: 0.11, generation: field.generation + 1)
        #expect(!ignored)
    }
    @Test func copiedAddressOwnerKeepsSelectedCallbackAndZeroNinetyOneEightyFillsOrdered() throws {
        var state = UILibraryState()
        _ = prepare(&state)
        _ = state.compositePorts.takeEffects()
        let untouched = state.compositePorts
        let field = try #require(state.compositePorts.address.fields.first { $0.field == .street })
        let verifiedAction1 = state.compositePorts.address.updateField(
            id: field.id, text: "Bahn", at: 0.1, generation: field.generation)
        #expect(verifiedAction1)
        let verifiedAction2 = state.compositePorts.activate("forms.address.option.0", at: 0.2)
        #expect(verifiedAction2)
        let effects = state.compositePorts.takeEffects(),
            selected = effects.compactMap { effect -> UIAddressAutocomplete.Record? in
                if case .address(.selected(let record)) = effect { return record }
                return nil
            }
        #expect(selected.count == 1 && selected.first?.city == "Zürich")
        #expect(
            state.compositePorts.address.model.values.city == "Zürich"
                && state.compositePorts.address.model.values.postcode.isEmpty)
        let
            selectionIndex = try #require(
                effects.firstIndex {
                    if case .address(.selected) = $0 { return true }
                    return false
                }),
            fillIndex = try #require(
                effects.firstIndex {
                    if case .address(.valuesChanged(_, .autofill(.city))) = $0 { return true }
                    return false
                })
        #expect(selectionIndex < fillIndex && untouched.address.model.values.street.isEmpty)
        _ = prepare(&state, at: 0.291)
        #expect(
            state.compositePorts.address.model.values.postcode == "8001"
                && state.compositePorts.address.model.values.country.isEmpty)
        _ = prepare(&state, at: 0.381)
        #expect(state.compositePorts.address.model.values.country == "Switzerland")
        let later = state.compositePorts.takeEffects()
        #expect(
            !later.contains {
                if case .address(.selected) = $0 { return true }
                return false
            })
        var copied = untouched
        let verifiedAction3 = copied.takeEffects().isEmpty
        #expect(verifiedAction3)
    }
    @Test func addressIMEAndEscapeRemainLocalToShownListWithoutChangingTypedDraft() throws {
        var state = UILibraryState()
        _ = prepare(&state)
        let field = try #require(state.compositePorts.address.fields.first { $0.field == .street })
        let verifiedAction4 = state.compositePorts.address.updateField(
            id: field.id, text: "Bahn", at: 0.1, isComposing: true, generation: field.generation)
        #expect(verifiedAction4)
        let verifiedAction5 = !state.compositePorts.key(
            "Enter", focused: field.id, at: 0.11, isEditing: true, isComposing: true)
        #expect(verifiedAction5)
        #expect(
            state.compositePorts.address.model.shown
                && state.compositePorts.address.model.values.street == "Bahn")
        let verifiedAction6 = state.compositePorts.key(
            "Escape", focused: field.id, at: 0.12, isEditing: true)
        #expect(verifiedAction6)
        #expect(
            !state.compositePorts.address.model.shown
                && state.compositePorts.address.model.values.street == "Bahn")
        let verifiedAction7 = !state.compositePorts.key(
            "Escape", focused: field.id, at: 0.13, isEditing: true)
        #expect(verifiedAction7)
    }
    @Test func megaMenuOnceGateAndKeyboardEffectsStayUnacknowledgedThroughRootCopy() throws {
        var state = UILibraryState()
        _ = prepare(&state, card: 152)
        _ = state.compositePorts.takeEffects()
        #expect(state.compositePorts.mega.seen && state.compositePorts.mega.model.current == 0)
        let untouched = state.compositePorts
        let verifiedAction8 = state.compositePorts.key(
            "ArrowDown", focused: "navigation.mega.top.0", at: 0.5)
        #expect(verifiedAction8)
        let effects = state.compositePorts.takeEffects()
        #expect(
            effects.contains {
                if case .mega(.focus) = $0 { return true }
                return false
            })
        #expect(
            state.compositePorts.mega.model.pendingFocus != nil
                && state.compositePorts.mega.model.focused == nil)
        #expect(untouched.mega.model.pendingFocus == nil)
        let verifiedAction9 = state.compositePorts.activate("navigation.mega.top.2", at: 0.6)
        #expect(verifiedAction9)
        _ = prepare(&state, card: 152, at: 1)
        #expect(state.compositePorts.mega.model.current == 2)
        state.compositePorts.mega.outside(at: 1.1)
        _ = prepare(&state, card: 152, at: 1.3)
        #expect(state.compositePorts.mega.model.current == nil && state.compositePorts.mega.seen)
    }
    @Test
    func canvasWholeDocumentVersionsAndPreviewAreRealDescriptorsRatherThanHeadlessProviderAcks()
        throws
    {
        var state = UILibraryState()
        _ = prepare(&state, card: 153)
        let field = try #require(state.compositePorts.canvas.fields.first)
        state.compositePorts.canvas.updateField(
            field.id, text: UIAICanvasFixtures.scripts[1].prompt, generation: field.generation,
            at: 0.1)
        let verifiedAction10 = state.compositePorts.canvas.commitField(field.id, at: 0.1)
        #expect(verifiedAction10)
        _ = prepare(&state, card: 153, at: 0.799)
        #expect(state.compositePorts.canvas.model.versions.count == 1)
        _ = prepare(&state, card: 153, at: 0.801)
        #expect(
            state.compositePorts.canvas.model.versions.last == UIAICanvasFixtures.scripts[1].code)
        let verifiedAction11 = state.compositePorts.activate("ai.canvas.mode.preview", at: 0.9)
        #expect(verifiedAction11)
        let preview = try #require(state.compositePorts.canvas.previewDescriptor)
        #expect(
            preview.sanitizedHTML.contains("type=\"radio\"")
                && preview.sanitizedHTML.contains(":checked"))
        #expect(
            preview.csp.contains("script-src 'none'") && preview.csp.contains("connect-src 'none'")
                && !preview.allowRemote)
        #expect(
            !state.compositePorts.canvas.model.previewReady
                && state.compositePorts.canvas.model.previewError == nil)
        let verifiedAction12 = state.compositePorts.activate("ai.canvas.copy", at: 0.91)
        #expect(verifiedAction12)
        let copy = state.compositePorts.takeEffects().compactMap { effect -> String? in
            if case .canvas(.copy(_, let text)) = effect { return text }
            return nil
        }
        #expect(
            copy.last == UIAICanvasFixtures.scripts[1].code
                && state.compositePorts.canvas.model.copyNote == nil)
        let verifiedAction13 = state.compositePorts.activate("ai.canvas.previous", at: 1)
        #expect(verifiedAction13)
        #expect(state.compositePorts.canvas.model.shownCode == UIAICanvasFixtures.initial)
    }
    @Test func canvasSourceLineQuestionsKeepCurrentLineAndLatestDocumentWithoutNativeFocus() throws
    {
        var state = UILibraryState()
        _ = prepare(&state, card: 153)
        let verifiedAction14 = state.compositePorts.activate("ai.canvas.line.0", at: 0.1)
        #expect(verifiedAction14)
        let verifiedAction15 = state.compositePorts.activate("ai.canvas.askLine", at: 0.11)
        #expect(verifiedAction15)
        let verifiedAction16 = state.compositePorts.canvas.commitField("ai.canvas.input", at: 0.12)
        #expect(verifiedAction16)
        let request = try #require(state.compositePorts.canvas.model.pending)
        #expect(
            request.context.line == 1
                && request.context.lineText
                    == UIAICanvasFixtures.initial.components(separatedBy: "\n")[0]
        )
        #expect(
            request.latestCode == UIAICanvasFixtures.initial
                && state.compositePorts.canvas.model.focusedID == nil)
        let effects = state.compositePorts.takeEffects()
        #expect(
            effects.contains {
                if case .canvas(.focus) = $0 { return true }
                return false
            })
        #expect(
            !effects.contains {
                if case .canvas(.respond) = $0 { return true }
                return false
            })
    }
    @Test func rootScrollRemaindersAndUnavailableProviderWorkDoNotBecomeNativeEvents() throws {
        var state = UILibraryState()
        _ = prepare(&state, width: 390, card: 153)
        let layout = try #require(state.compositePorts.canvas.model.layout),
            point = layout.documentBody
        let result = state.compositePorts.scroll(
            by: 100_000, horizontal: 10_000, x: point.x + point.width / 2,
            y: point.y + point.height / 2, at: 0.1)
        #expect(abs(result.consumedVertical + result.remainderVertical - 100_000) < 1e-6)
        #expect(abs(result.consumedHorizontal + result.remainderHorizontal - 10_000) < 1e-6)
        let field = try #require(state.compositePorts.canvas.fields.first)
        state.compositePorts.canvas.updateField(
            field.id, text: UIAICanvasFixtures.scripts[0].prompt, generation: field.generation,
            at: 0.2)
        let verifiedAction17 = state.compositePorts.canvas.commitField(field.id, at: 0.2)
        #expect(verifiedAction17)
        _ = prepare(&state, width: 390, card: 153, at: 1, available: false)
        #expect(
            state.compositePorts.canvas.model.versions.count == 2
                && state.compositePorts.canvas.fields.isEmpty && !state.compositePorts.isAnimating)
        let effects = state.compositePorts.takeEffects()
        #expect(
            !effects.contains { effect in
                switch effect {
                case .address(.focus), .mega(.focus), .canvas(.focus), .canvas(.reveal): return true
                default: return false
                }
            })
    }
    @Test func allThreeRootCardsHaveFiniteBalancedDrawingAndPreparedSharedHeightsAtBothWidths()
        throws
    {
        for width in [390.0, 1280] {
            for index in 151...153 {
                var state = UILibraryState()
                let scroll = prepare(&state, width: width, card: index),
                    list = draw(state, width: width, scroll: scroll)
                _ = try JSONEncoder().encode(list)
                #expect(UIDrawingLayer.inspect(list.commands) != nil)
                var stack = [list.commands]
                while let commands = stack.popLast() {
                    var depth = 0
                    for command in commands {
                        switch command {
                        case .clip, .clipRounded: depth += 1
                        case .unclip: depth -= 1
                        case .layer(let layer): stack.append(layer.commands)
                        default: break
                        }
                        #expect(depth >= 0)
                    }
                    #expect(depth == 0)
                }
                let prefix =
                    index == 151
                    ? "forms.address." : index == 152 ? "navigation.mega." : "ai.canvas."
                #expect(list.hits.contains { $0.value.hasPrefix(prefix) })
                UILibrary.withComponentHeights(state: state) {
                    #expect(
                        viewport(width).contains(
                            UILibrary.card(index, width: width, scroll: scroll), tolerance: 0.01))
                }
            }
        }
    }
    @Test func visibleAndScrolledAwayCanvasLinesResolveOneCanonicalPreparedFocusID() throws {
        var state = UILibraryState()
        state.compositePorts.canvas = UILibraryAICanvasState(
            model: UIAICanvas(
                initial: (0..<100).map { "read-only line \($0)" }.joined(separator: "\n")))
        let scroll = prepare(&state, card: 153), first = draw(state, scroll: scroll)
        let line = try #require(first.hits.first { $0.value == "ai.canvas.line.0" })
        #expect(line.keyboardID == line.value && line.accessibility.role == .button)
        let stops = state.compositePorts.navigationCandidates(hits: first.hits).filter {
            $0.value.hasPrefix("ai.canvas.line.")
        }
        #expect(stops.count == 1 && stops.first?.keyboardID == line.value)
        let canonical = line.keyboardID ?? line.value
        let initiallyPrepared = state.compositePorts.canvas.prepareFocus(id: canonical, at: 0.1)
        #expect(initiallyPrepared && state.compositePorts.canvas.model.focusedID == nil)
        _ = state.compositePorts.takeEffects()
        let pane = try #require(state.compositePorts.canvas.model.layout?.documentBody)
        let moved = state.compositePorts.canvas.scroll(
            by: 1200, horizontal: 0, x: pane.x + 20, y: pane.y + 20, at: 0.2)
        #expect(moved.handled && state.compositePorts.canvas.model.codeVertical > 0)
        let revealed = state.compositePorts.canvas.prepareFocus(id: canonical, at: 0.3)
        let after = draw(state, scroll: scroll, at: 0.3),
            again = try #require(after.hits.first { $0.value == canonical })
        #expect(
            revealed && again.keyboardID == canonical
                && state.compositePorts.canvas.model.codeVertical <= 12)
        #expect(
            state.compositePorts.canvas.model.focusedID == nil
                && state.compositePorts.canvas.model.selectedLine == nil)
        let effects = state.compositePorts.takeEffects()
        #expect(
            !effects.contains { effect in
                switch effect {
                case .canvas(.respond), .canvas(.explain): return true
                default: return false
                }
            })
    }
    @Test func mountedNativeAddressAnchorsRemainOrderedWithoutDuplicatingTheirAXElements() throws {
        var state = UILibraryState()
        let scroll = prepare(&state, width: 390, card: 151)
        let fields = state.compositePorts.address.fields, nativeIDs = Set(fields.map(\.id)),
            list = draw(state, width: 390, scroll: scroll, nativeInputs: nativeIDs)
        let anchors = list.hits.filter { nativeIDs.contains($0.value) }
        #expect(
            anchors.map(\.value) == [
                "forms.address.street", "forms.address.city", "forms.address.postcode",
                "forms.address.country",
            ])
        #expect(
            anchors.allSatisfy {
                $0.accessibility.hidden == true && ($0.keyboardID ?? $0.value) == $0.value
            })
        let traversal = anchors.filter {
            $0.accessibility.hidden != true
                || UILibraryCompositeInputRouting.nativeKeyboardAnchor($0, nativeInputs: nativeIDs)
        }
        #expect(traversal.map(\.value) == anchors.map(\.value))
        let withoutCity = nativeIDs.subtracting(["forms.address.city"])
        let projected = anchors.filter {
            $0.accessibility.hidden != true
                || UILibraryCompositeInputRouting.nativeKeyboardAnchor(
                    $0, nativeInputs: withoutCity)
        }
        #expect(
            projected.map(\.value) == [
                "forms.address.street", "forms.address.postcode", "forms.address.country",
            ])
        #expect(
            anchors.filter {
                UILibraryCompositeInputRouting.nativeKeyboardAnchor($0, nativeInputs: [])
            }.isEmpty)
        // This exercises actual draw metadata and the native-ID projection,
        // never a native view, responder or visibility acknowledgment.
        #expect(anchors.allSatisfy { $0.accessibility.hidden == true })
    }
    @Test func megaLinkSpaceRoutesToPageScrollWhileTypedActivationKeepsItsMeaning() throws {
        var state = UILibraryState()
        let scroll = prepare(&state, card: 152), list = draw(state, scroll: scroll)
        let link = try #require(
            list.hits.first {
                $0.value.hasPrefix("navigation.mega.") && $0.accessibility.role == .link
                    && $0.accessibility.url != nil
            })
        let trigger = try #require(list.hits.first { $0.value == "navigation.mega.top.0" })
        let ordinary = UILibraryCompositeInputRouting.linkSpace(
            key: " ", hit: link, viewportHeight: 700)
        guard case .pageScroll(let delta) = ordinary else {
            Issue.record("Plain link Space must request a real page scroll")
            return
        }
        #expect(delta > 350 && delta < 700)
        #expect(
            UILibraryCompositeInputRouting.linkSpace(
                key: " ", hit: link, modifiers: [.shift], viewportHeight: 700)
                == .pageScroll(-delta))
        let reservedModifiers: [UICompositeModifiers] = [
            [.command], [.control], [.option], [.shift, .command],
        ]
        for modifiers in reservedModifiers {
            #expect(
                UILibraryCompositeInputRouting.linkSpace(
                    key: " ", hit: link, modifiers: modifiers, viewportHeight: 700) == .native)
        }
        #expect(
            UILibraryCompositeInputRouting.linkSpace(key: "Enter", hit: link, viewportHeight: 700)
                == .notApplicable)
        #expect(
            UILibraryCompositeInputRouting.linkSpace(key: " ", hit: trigger, viewportHeight: 700)
                == .notApplicable)
        #expect(
            UILibraryCompositeInputRouting.linkSpace(key: " ", hit: link, viewportHeight: .nan)
                == .native)
        _ = state.compositePorts.takeEffects()
        let space = state.compositePorts.mega.activate(link.value, at: 0.1, activation: .space),
            spaceEffects = state.compositePorts.takeEffects()
        #expect(
            !space
                && !spaceEffects.contains {
                    if case .mega(.link) = $0 { return true }
                    return false
                })
        let enter = state.compositePorts.mega.activate(link.value, at: 0.2, activation: .enter),
            enterEffects = state.compositePorts.takeEffects()
        #expect(
            enter
                && enterEffects.contains {
                    if case .mega(.link(.route)) = $0 { return true }
                    return false
                })
        let primary = state.compositePorts.mega.activate(link.value, at: 0.3),
            primaryEffects = state.compositePorts.takeEffects()
        #expect(
            primary
                && primaryEffects.contains {
                    if case .mega(.link(.route)) = $0 { return true }
                    return false
                })
        let middle = state.compositePorts.mega.activate(link.value, at: 0.4, activation: .middle),
            middleEffects = state.compositePorts.takeEffects()
        #expect(
            middle
                && middleEffects.contains {
                    if case .mega(.link(.navigate(_, let newContext, _))) = $0 { return newContext }
                    return false
                })
        let
            modified = state.compositePorts.mega.activate(
                link.value, at: 0.5, modifiers: [.command]),
            modifiedEffects = state.compositePorts.takeEffects()
        #expect(
            modified
                && modifiedEffects.contains {
                    if case .mega(.link(.navigate(_, let newContext, let modifiers))) = $0 {
                        return newContext && modifiers.contains(.command)
                    }
                    return false
                })
    }
}
