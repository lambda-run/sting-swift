import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

/// Pure catalog/model/display-list checks. These tests create no native client,
/// application, window or focus/input/cursor operation.
struct DatePortsGalleryTests {
    let widths: [Double] = [294, 390, 767, 768, 920, 1280]
    func viewport(width: Double, height: Double = 1400) -> Rect {
        Rect(0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
    }
    func preparedState(width: Double, coarse: Bool = false) -> UILibraryState {
        var state = UILibraryState()
        let columns = UILibrary.columns(width: width),
            available = UILibrary.contentWidth(width) - UILibrary.inset * 2
        let
            column = max(
                0, (available - Double(columns - 1) * UILibrary.cardGap) / Double(columns) - 40),
            full = max(0, available - 40)
        state.datePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport(width: width),
                at: 0,
                reducedMotion: true,
                coarse: coarse))
        return state
    }
    func presentations(at now: Double = 1) -> UILibraryPresentation {
        var p = UILibraryPresentation()
        p.hintTime = now
        p.reduceMotion = true
        return p
    }
    func d(_ day: Int) -> UICalendarDate { UICalendarDate(year: 2026, month: 11, day: day)! }

    @Test func dateCardsKeepTheirSourceColumnSpansAndCatalogOrder() throws {
        #expect(
            UILibrary.componentCount >= 124
                && UILibrary.componentTitles.count == UILibrary.componentCount)
        #expect(
            Array(UILibrary.componentTitles[121...123]) == [
                "Calendar constraints", "Typed dates", "Date and time with a time zone",
            ])
        let inputs = try #require(UILibrary.navigationGroups.first { $0.id == "inputs" }),
            targets = inputs.items.map(\.target)
        let constraints = try #require(targets.firstIndex(of: 121))
        #expect(
            Array(targets[(constraints - 2)...(constraints + 3)]) == [31, 32, 121, 122, 123, 106])
        for width in widths {
            let state = preparedState(width: width)
            UILibrary.withComponentHeights(state: state) {
                let actual = (0..<UILibrary.componentCount).sorted { a, b in
                    let x = UILibrary.card(a, width: width), y = UILibrary.card(b, width: width)
                    return x.y == y.y ? x.x < y.x : x.y < y.y
                }
                #expect(
                    actual == UILibrary.componentOrder
                        && Set(actual) == Set(0..<UILibrary.componentCount))
                let ordinary = UILibrary.card(31, width: width)
                #expect(UILibrary.card(121, width: width).width == ordinary.width)
                for index in [122, 123] {
                    let card = UILibrary.card(index, width: width)
                    #expect(card.x == UILibrary.sidebarWidth(width) + UILibrary.inset)
                    #expect(card.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
                    #expect(
                        (0..<124).filter { UILibrary.card($0, width: width).y == card.y } == [index]
                    )
                }
                let calendar = UILibrary.card(121, width: width),
                    typed = UILibrary.card(122, width: width),
                    zoned = UILibrary.card(123, width: width),
                    next = UILibrary.card(106, width: width)
                #expect(typed.y >= calendar.y + calendar.height + UILibrary.cardGap)
                #expect(zoned.y >= typed.y + typed.height + UILibrary.cardGap)
                #expect(next.y >= zoned.y + zoned.height + UILibrary.cardGap)
            }
        }
    }

    @Test func sampledDateHeightsContainActualFieldsCalendarsAndResponsiveZoneAside() throws {
        for width in widths {
            for coarse in [false, true] {
                let state = preparedState(width: width, coarse: coarse)
                try UILibrary.withComponentHeights(state: state) {
                    let bodies = UILibrary.datePortBodies(width: width)
                    for index in 121...123 {
                        let body = try #require(bodies[index]),
                            card = UILibrary.card(index, width: width),
                            reserved = try #require(state.datePorts.heights[index])
                        #expect(
                            card.height == reserved && card.height > 0 && body.height == reserved)
                        #expect(card.contains(body))
                    }
                    let cBody = try #require(bodies[121]), tBody = try #require(bodies[122]),
                        zBody = try #require(bodies[123])
                    let c = try #require(state.datePorts.constraints.geometry(in: cBody)),
                        t = try #require(state.datePorts.typed.layout(in: tBody))
                    for rect in [c.inline, c.readout, c.label, c.field] {
                        #expect(cBody.contains(rect))
                    }
                    for rect in [
                        t.clock, t.dateLabel, t.dateField, t.timeLabel, t.timeField, t.value,
                        t.week, t.clockValue, t.calendar,
                    ] { #expect(tBody.contains(rect)) }
                    #expect(
                        t.dateField.height == (coarse ? 40 : 36)
                            && t.timeField.height == (coarse ? 40 : 36))
                    let z = try #require(
                        state.datePorts.zoned.model.layout(
                            in: state.datePorts.zoned.pickerBounds(in: zBody)))
                    #expect(zBody.contains(z.field) && zBody.contains(z.zone))
                    if width >= 640 {
                        #expect(
                            z.zone.y == z.field.y && z.zone.x == z.field.x + z.field.width + 8
                                && z.zone.width == 250)
                    } else {
                        #expect(z.zone.y == z.field.y + z.field.height + 8 && z.zone.x == z.field.x)
                    }
                    #expect(UILibrary.contentHeight(width: width) > zBody.y + zBody.height)
                }
            }
        }
    }

    @Test func nestedHeightSnapshotsRestoreTheOuterCatalogAndMoveFollowingRows() {
        let width = 1280.0, fine = preparedState(width: width)
        let coarse = preparedState(width: width, coarse: true)
        UILibrary.withComponentHeights(state: fine) {
            let outer = (121...123).map { UILibrary.card($0, width: width) },
                following = UILibrary.card(106, width: width)
            UILibrary.withComponentHeights(state: coarse) {
                #expect(
                    UILibrary.card(121, width: width).height == coarse.datePorts.constraints.height)
                #expect(UILibrary.card(122, width: width).height == coarse.datePorts.typed.height)
                #expect(
                    UILibrary.card(123, width: width).height == coarse.datePorts.zoned.contentHeight
                )
                #expect(UILibrary.card(106, width: width).y > following.y)
            }
            #expect((121...123).map { UILibrary.card($0, width: width) } == outer)
            #expect(UILibrary.card(106, width: width) == following)
        }
    }

    @Test func galleryConstraintHitsRemainFocusableButCannotSelectWeekendsOrCrossBounds() throws {
        let width = 390.0, height = 1400.0
        var state = preparedState(width: width)
        let blocked = state.datePorts.constraints.activate(
            "dates.constraints.inline.day.2026-11-14", at: 1)
        #expect(
            blocked && state.datePorts.constraints.calendar.selected == d(12)
                && state.datePorts.constraints.calendar.dayFocus == d(14))
        #expect(state.datePorts.constraints.delivery.value == d(16))
        #expect(
            state.datePorts.constraints.calendar.minimum
                == UILibraryCalendarConstraintsState.minimum
                && state.datePorts.constraints.calendar.maximum
                    == UILibraryCalendarConstraintsState.maximum
        )
        try UILibrary.withComponentHeights(state: state) {
            let scroll = UILibrary.navigationScrollTarget(121, width: width, height: height)
            let list = UILibrary.draw(
                state: state, width: width, height: height, scroll: scroll,
                presentation: presentations())
            let weekendHit = list.hits.first {
                $0.value == "dates.constraints.inline.day.2026-11-14"
            }
            let weekend = try #require(weekendHit)
            #expect(
                weekend.acceptsInput && weekend.accessibility.help?.contains("Unavailable") == true)
            let candidates = state.datePorts.navigationCandidates(list.hits),
                days = candidates.filter { $0.value.hasPrefix("dates.constraints.inline.day.") }
            #expect(
                days.count == 1 && days.first?.value == weekend.value
                    && days.first?.acceptsInput == true)
        }
        let home = state.datePorts.constraints.key(
            .home, from: "dates.constraints.inline.day.2026-11-14", at: 2)
        let beforeMinimum = state.datePorts.constraints.key(
            .left, from: "dates.constraints.inline.day.2026-11-09", at: 2)
        #expect(home && beforeMinimum && state.datePorts.constraints.calendar.dayFocus == d(9))
        #expect(state.datePorts.constraints.calendar.isUnavailable(d(8)))
    }

    @Test func aggregateNavigationKeepsClippedUnavailableDayAndNativeSegmentAnchors() throws {
        let width = 390.0
        var state = preparedState(width: width)
        let focused = state.datePorts.constraints.focus(
            "dates.constraints.inline.day.2026-11-14", at: 1)
        #expect(focused)
        let body = Rect(48, 164, 294, state.datePorts.typed.height)
        var raw = DisplayList(width: 390, height: 1400)
        state.datePorts.draw(
            121, in: Rect(48, 164, 294, state.datePorts.constraints.height), into: &raw)
        state.datePorts.draw(122, in: body, nativeEditors: true, into: &raw)
        let target = "dates.constraints.inline.day.2026-11-14"
        let index = try #require(raw.hits.firstIndex { $0.value == target })
        raw.hits[index].rect = Rect(48, 164, 0, 0)
        raw.hits[index].accessibility.only = true
        let before = raw.hits[index],
            nativeIDs = [
                "dates.typed.date.day", "dates.typed.date.month", "dates.typed.date.year",
                "dates.typed.time.hour", "dates.typed.time.minute",
            ]
        let candidates = state.datePorts.navigationCandidates(raw.hits)
        let stop = try #require(candidates.first { $0.value == target })
        #expect(
            stop.acceptsInput && stop.accessibility.hidden != true && stop.accessibility.only == false
        )
        #expect(
            raw.hits[index].accessibility.only == before.accessibility.only
                && raw.hits[index].rect == before.rect)
        for id in nativeIDs {
            let original = try #require(raw.hits.first { $0.value == id }),
                candidate = try #require(candidates.first { $0.value == id })
            #expect(
                original.accessibility.hidden == true && candidate.accessibility.hidden == true
                    && candidate.acceptsInput)
            #expect(candidate.keyboardID == id && candidate.rect == original.rect)
        }
        #expect(!candidates.contains { $0.value.hasSuffix(".padding") })
    }

    @Test func datePopupsEscapeAllCardClipsAndEscapeRestoresTheirOwnTrigger() throws {
        let width = 390.0, height = 1400.0, view = viewport(width: 390, height: 1400)
        for index in [121, 123] {
            var state = preparedState(width: width)
            if index == 121 {
                _ = state.datePorts.constraints.activate("dates.constraints.delivery", at: 0)
            } else {
                state.datePorts.zoned.perform(at: 0) { $0.setOpen(true, at: 0) }
            }
            try UILibrary.withComponentHeights(state: state) {
                let scroll = UILibrary.navigationScrollTarget(index, width: width, height: height),
                    card = UILibrary.card(index, width: width, scroll: scroll),
                    bodies = UILibrary.datePortBodies(width: width, scroll: scroll)
                state.datePorts.prepare(
                    .init(
                        bodies: bodies,
                        viewport: view,
                        at: 1,
                        reducedMotion: true))
                let panel: Rect
                if index == 121 {
                    let body = try #require(bodies[121]),
                        g = try #require(state.datePorts.constraints.geometry(in: body))
                    panel = try #require(
                        state.datePorts.constraints.delivery.popup(anchor: g.field, viewport: view)
                    ).bounds
                } else {
                    let body = try #require(bodies[123])
                    panel = try #require(state.datePorts.zoned.popup(in: body, viewport: view))
                        .bounds
                }
                let list = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll,
                    presentation: presentations())
                var clips = DisplayClipStack(viewport: Rect(0, 0, width, height)), found = false
                for command in list.commands {
                    if case .backdrop(let rect, _, _) = command, rect == panel {
                        #expect(clips.current == view)
                        found = true
                    }
                    clips.consume(command)
                }
                #expect(found && !card.contains(panel))
                let footerID =
                    index == 121 ? "dates.constraints.delivery.clear" : "inputs.zoned.done"
                let footer = try #require(
                    list.hits.first { $0.value == footerID && $0.acceptsInput })
                #expect(!card.contains(footer.rect) && view.contains(footer.rect))
                #expect(
                    list.hit(
                        x: footer.rect.x + footer.rect.width / 2,
                        y: footer.rect.y + footer.rect.height / 2)?.value == footerID)
            }
            if index == 121 {
                let escaped = state.datePorts.constraints.key(
                    .escape, from: "dates.constraints.delivery.calendar.day.2026-11-16", at: 2)
                let effects = state.datePorts.constraints.takeEffects()
                #expect(
                    escaped && !state.datePorts.constraints.delivery.isOpen
                        && effects.contains(.focus(.delivery(.trigger))))
            } else {
                state.datePorts.zoned.perform(at: 2) { $0.dismiss(.escape, at: 2) }
                let effects = state.datePorts.zoned.takeEffects()
                #expect(
                    !state.datePorts.zoned.model.open
                        && effects.contains {
                            if case .focusTrigger = $0 { return true }
                            return false
                        })
            }
        }
    }

    @Test func globallyDrawnDatePopoversKeepTheirControlsBesideEachSourceTriggerInNavigation()
        throws
    {
        let width = 1280.0, height = 2200.0
        var state = preparedState(width: width)
        let opened = state.datePorts.constraints.activate("dates.constraints.delivery", at: 0)
        state.datePorts.zoned.perform(at: 0) { $0.setOpen(true, at: 0) }
        #expect(opened && state.datePorts.zoned.model.open)
        try UILibrary.withComponentHeights(state: state) {
            let scroll = UILibrary.navigationScrollTarget(121, width: width, height: height)
            let raw = UILibrary.draw(
                state: state, width: width, height: height, scroll: scroll, nativeField: true,
                presentation: presentations())
            let originalIDs = raw.hits.map(\.value)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let originalMetadata = try encoder.encode(raw.hits)
            let candidates = state.datePorts.navigationCandidates(raw.hits),
                targets = candidates.filter(\.acceptsInput).map(\.value), targetSet = Set(targets)
            func delivery(_ value: String) -> Bool {
                value.hasPrefix("dates.constraints.delivery.calendar.")
                    || value == "dates.constraints.delivery.today"
                    || value == "dates.constraints.delivery.clear"
                    || value == "dates.constraints.delivery.dialog"
            }
            func zoned(_ value: String) -> Bool {
                value.hasPrefix("inputs.zoned.calendar.") || value.hasPrefix("inputs.zoned.time.")
                    || value == "inputs.zoned.done" || value == "inputs.zoned.popup"
            }
            let deliveryControls = originalIDs.filter { delivery($0) && targetSet.contains($0) },
                zonedControls = originalIDs.filter { zoned($0) && targetSet.contains($0) }
            #expect(
                deliveryControls.contains("dates.constraints.delivery.clear")
                    && zonedControls.contains("inputs.zoned.done")
                    && zonedControls.contains("inputs.zoned.time.minute"))
            let deliveryAnchor = targets.firstIndex(of: "dates.constraints.delivery"),
                zonedAnchor = targets.firstIndex(of: "inputs.zoned.trigger")
            let deliveryIndex = try #require(deliveryAnchor), zonedIndex = try #require(zonedAnchor)
            #expect(
                Array(targets.dropFirst(deliveryIndex + 1).prefix(deliveryControls.count))
                    == deliveryControls)
            #expect(
                Array(targets.dropFirst(zonedIndex + 1).prefix(zonedControls.count))
                    == zonedControls)
            let nextCard = targets.firstIndex(of: "dates.typed.clock.24"),
                zoneInput = targets.firstIndex(of: "inputs.zoned.zone.input")
            let nextCardIndex = try #require(nextCard), zoneInputIndex = try #require(zoneInput)
            #expect(
                deliveryIndex + deliveryControls.count < nextCardIndex
                    && zonedIndex + zonedControls.count < zoneInputIndex)
            // The global renderer still appends both overlays after inline
            // cards. Only navigation copies move; typed inline Calendar stays.
            let rawZoneInput = originalIDs.firstIndex(of: "inputs.zoned.zone.input"),
                rawDelivery = originalIDs.firstIndex(of: "dates.constraints.delivery.clear")
            let rawZoneIndex = try #require(rawZoneInput),
                rawDeliveryIndex = try #require(rawDelivery)
            #expect(rawZoneIndex < rawDeliveryIndex)
            let originalInline = originalIDs.filter {
                !delivery($0) && !zoned($0) && targetSet.contains($0)
            }
            #expect(targets.filter { !delivery($0) && !zoned($0) } == originalInline)
            #expect(targets.allSatisfy { originalIDs.contains($0) })
            #expect(raw.hits.map(\.value) == originalIDs)
            let afterMetadata = try encoder.encode(raw.hits)
            #expect(afterMetadata == originalMetadata)
        }
    }

    @Test func intrinsicSizingDoesNotLatchDeliveryPopupPlacementBeforeActualCardOrigin() throws {
        let view = viewport(width: 390, height: 1000)
        var ports = UILibraryDatePortsState()
        ports.measure(
            .init(
                fullWidth: 294,
                columnWidth: 294,
                viewport: view,
                at: 0,
                reducedMotion: true))
        let opened = ports.constraints.activate("dates.constraints.delivery", at: 1)
        #expect(opened && ports.constraints.delivery.isOpen)
        // The dummy origin has room below, while the actual field is near the
        // viewport bottom with sufficient room above. Sizing must not choose.
        ports.measure(
            .init(
                fullWidth: 294,
                columnWidth: 294,
                viewport: view,
                at: 1,
                reducedMotion: true))
        let dummy = ports.constraints.geometry(in: Rect(0, 0, 294, ports.constraints.height))
        let dummyGeometry = try #require(dummy)
        let premature = ports.constraints.delivery.popup(
            anchor: dummyGeometry.field, viewport: view)
        #expect(premature == nil)
        #expect(
            view.y + view.height - 8 - dummyGeometry.field.y - dummyGeometry.field.height > ports
                .constraints.delivery.contentSize.height + 6)
        let body = Rect(48, 300, 294, ports.constraints.height)
        ports.prepare(
            .init(
                bodies: [121: body],
                viewport: view,
                at: 1,
                reducedMotion: true))
        let actual = ports.constraints.geometry(in: body)
        let geometry = try #require(actual)
        let placed = ports.constraints.delivery.popup(anchor: geometry.field, viewport: view)
        let popup = try #require(placed)
        #expect(popup.bounds.y + popup.bounds.height <= geometry.field.y - 8 + 0.001)
        #expect(view.contains(popup.bounds) && !popup.needsPageReveal)
    }

    @Test func partiallyClippedZoneEditorRetainsGPUTextUntilNativeFieldFits() throws {
        let state = preparedState(width: 390), ports = state.datePorts
        let body = Rect(20, 0, 294, ports.zoned.contentHeight)
        let layout = ports.zoned.model.layout(in: ports.zoned.pickerBounds(in: body))
        let geometry = try #require(layout)
        let presentation = ports.zoned.model.zonePicker.inputPresentation(in: geometry.zone)
        let editor = try #require(presentation)
        let full = Rect(0, 0, 390, 1000), clipped = Rect(0, editor.editor.y + 5, 390, 1000)
        var visible = DisplayList(width: 390, height: 1000), partial = visible
        ports.draw(123, in: body, nativeEditors: true, viewport: full, into: &visible)
        ports.draw(123, in: body, nativeEditors: true, viewport: clipped, into: &partial)
        func text(_ list: DisplayList) -> [String] {
            list.commands.compactMap {
                if case .text(_, let value, _, _, _) = $0 { return value }
                return nil
            }
        }
        let value = ports.zoned.model.zonePicker.text
        #expect(!text(visible).contains(value) && text(partial).contains(value))
        #expect(
            visible.hits.first { $0.value == "inputs.zoned.zone.input" }?.accessibility.hidden
                == true)
        #expect(
            partial.hits.first { $0.value == "inputs.zoned.zone.input" }?.accessibility.hidden
                == false)
    }
    @Test func unavailableOwnerClosesNestedPopupsAndSettlesEveryFiniteClock() {
        let width = 390.0, view = viewport(width: 390)
        var state = preparedState(width: width)
        state.datePorts.constraints.advance(at: 0, visible: true, reducedMotion: false)
        state.datePorts.typed.advance(at: 0, visible: true, reducedMotion: false)
        state.datePorts.zoned.prepare(
            width: 294, viewportWidth: 390, at: 0, visible: true, reducedMotion: false)
        _ = state.datePorts.constraints.activate("dates.constraints.delivery", at: 1)
        _ = state.datePorts.constraints.activate(
            "dates.constraints.delivery.calendar.day.2026-11-17", at: 1)
        state.datePorts.typed.setClock(12, at: 1)
        _ = state.datePorts.typed.edit(.date, at: 1) { $0.paste("invalid", at: 1) }
        state.datePorts.zoned.perform(at: 1) { owner in
            owner.setOpen(true, at: 1)
            owner.zoneAction(at: 1) {
                $0.focus(at: 1, instant: UILibraryZonedDateTimeState.fixtureInstant)
            }
        }
        #expect(state.datePorts.isAnimating && state.datePorts.constraints.nextDeadline != nil)
        let bodies = UILibrary.withComponentHeights(state: state) {
            UILibrary.datePortBodies(width: width)
        }
        state.datePorts.prepare(
            .init(
                bodies: bodies,
                viewport: view,
                at: 1.01,
                available: false,
                reducedMotion: false))
        #expect(
            !state.datePorts.constraints.delivery.isPresented
                && !state.datePorts.zoned.model.mounted
                && !state.datePorts.zoned.model.zonePicker.open)
        #expect(!state.datePorts.isAnimating && state.datePorts.nextDeadline == nil)
        let revisions = (
            state.datePorts.constraints.metricRevision,
            state.datePorts.typed.date.segments.layoutRevision,
            state.datePorts.zoned.model.derivationRevision
        )
        for now in [2.0, 3, 4] {
            state.datePorts.prepare(
                .init(
                    bodies: bodies,
                    viewport: view,
                    at: now,
                    available: false,
                    reducedMotion: false))
        }
        #expect(!state.datePorts.isAnimating && state.datePorts.nextDeadline == nil)
        #expect(
            state.datePorts.constraints.metricRevision == revisions.0
                && state.datePorts.typed.date.segments.layoutRevision == revisions.1
                && state.datePorts.zoned.model.derivationRevision == revisions.2)
    }
}
