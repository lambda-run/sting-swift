import Foundation
import Testing
import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct CatalogGalleryTests {
    @Test func formPortsKeepCategoryOrderFullWidthAsyncCardsAndOrdinaryEmojiColumn() throws {
        let forms = try #require(UILibrary.navigationGroups.first { $0.id == "forms" })
        let inputs = try #require(UILibrary.navigationGroups.first { $0.id == "inputs" })
        #expect(forms.items.map(\.target) == [7, 168, 108, 169, 151, 120, 162, 118, 119, 163])
        #expect(Array(inputs.items.suffix(2)).map(\.target) == [40, 6])
        #expect(
            UILibrary.componentCount >= 124
                && UILibrary.componentTitles.count == UILibrary.componentCount)
        #expect(
            Array(UILibrary.componentTitles[118...120]) == [
                "Async combobox", "Async multi-select", "Emoji picker",
            ])
        for width in [390.0, 767, 768, 920, 1280] {
            let state = preparedFormPortState(width: width)
            UILibrary.withComponentHeights(state: state) {
                for index in [118, 119] {
                    let frame = UILibrary.card(index, width: width)
                    #expect(frame.x == UILibrary.sidebarWidth(width) + UILibrary.inset)
                    #expect(frame.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
                    #expect(
                        (0..<UILibrary.componentCount).filter {
                            UILibrary.card($0, width: width).y == frame.y
                        } == [index])
                }
                let combo = UILibrary.card(118, width: width),
                    multiple = UILibrary.card(119, width: width)
                #expect(multiple.y >= combo.y + combo.height + UILibrary.cardGap)
                #expect(
                    UILibrary.card(120, width: width).width == UILibrary.card(6, width: width).width
                )
            }
        }
    }
    @Test func asyncIntrinsicHeightsContainSourceColumnsFieldsAndLongControlledValues() throws {
        for width in [390.0, 767, 768, 1280] {
            for longSelection in [false, true] {
                var state = preparedFormPortState(width: width)
                if longSelection {
                    state.asyncOptions.reviewers.synchronizeSelection(
                        UILibraryAsyncOptionsState.people.map(\.value), at: 0)
                    state.asyncOptions.prepare(
                        width: UILibrary.card(118, width: width).width - 40, viewportWidth: width,
                        at: 0, comboVisible: false, multipleVisible: false, reducedMotion: true)
                }
                try UILibrary.withComponentHeights(state: state) {
                    let comboCard = UILibrary.card(118, width: width),
                        multipleCard = UILibrary.card(119, width: width)
                    let combo = try #require(
                        state.asyncOptions.comboGeometry(in: UILibrary.asyncComboBody(width: width))
                    )
                    let multiple = try #require(
                        state.asyncOptions.multipleGeometry(
                            in: UILibrary.asyncMultipleBody(width: width)))
                    #expect(
                        comboCard.height == state.asyncOptions.comboHeight
                            && multipleCard.height == state.asyncOptions.multipleHeight)
                    for rect in [
                        combo.cityLabel, combo.cityField, combo.cityHelp, combo.fail,
                        combo.counters, combo.productLabel, combo.productField, combo.productHelp,
                    ] { #expect(comboCard.contains(rect)) }
                    for rect in [
                        multiple.label, multiple.field, multiple.help, multiple.fail,
                        multiple.value,
                    ] { #expect(multipleCard.contains(rect)) }
                    #expect(
                        width >= 768
                            ? combo.cityField.y == combo.productField.y
                            : combo.productField.y > combo.counters.y)
                    #expect(
                        width >= 768
                            ? multiple.value.x > multiple.field.x
                            : multiple.value.y > multiple.fail.y)
                    #expect(
                        UILibrary.card(115, width: width).y >= multipleCard.y + multipleCard.height
                            + UILibrary.cardGap)
                }
            }
        }
    }
    @Test func emojiReactionCollapseReservesItsActualRowUntilMotionSettles() {
        let width = 1280.0, bodyWidth = UILibrary.card(120, width: width).width - 40
        var state = preparedFormPortState(width: width)
        for emoji in UIEmojiCatalog.all.prefix(64) { _ = state.emojiPicker.pick(emoji, at: 0) }
        state.emojiPicker.prepare(width: bodyWidth)
        let expanded = UILibrary.withComponentHeights(state: state) {
            let card = UILibrary.card(120, width: width)
            let siblingHeight =
                (0..<UILibrary.componentCount).filter { $0 != 120 }.map {
                    UILibrary.card($0, width: width)
                }.filter { $0.y == card.y }.map(\.height).max() ?? 0
            return (card, siblingHeight)
        }
        #expect(expanded.0.height > expanded.1)
        state.emojiPicker.advance(at: 1, visible: true, reducedMotion: false)
        for emoji in UIEmojiCatalog.all.prefix(56) { state.emojiPicker.unreact(emoji, at: 1) }
        state.emojiPicker.prepare(width: bodyWidth)
        let retainedState = state
        let during = UILibrary.withComponentHeights(state: state) {
            (UILibrary.card(120, width: width), UILibrary.card(118, width: width))
        }
        #expect(state.emojiPicker.isAnimating && during.0.height >= expanded.0.height)
        state.emojiPicker.advance(at: 3, visible: true, reducedMotion: false)
        state.emojiPicker.prepare(width: bodyWidth)
        let settled = UILibrary.withComponentHeights(state: state) {
            (UILibrary.card(120, width: width), UILibrary.card(118, width: width))
        }
        #expect(!state.emojiPicker.isAnimating && settled.0.height < during.0.height)
        let rowDelta = max(during.0.height, expanded.1) - max(settled.0.height, expanded.1)
        #expect(abs(during.1.y - settled.1.y - rowDelta) < 0.001)
        UILibrary.withComponentHeights(state: retainedState) {
            let outer = UILibrary.card(118, width: width)
            UILibrary.withComponentHeights(state: state) {
                #expect(UILibrary.card(118, width: width) == settled.1)
            }
            #expect(UILibrary.card(118, width: width) == outer)
        }
    }
    @Test func formPortDrawingKeepsNativeEditorTextOutOfCommands() {
        let width = 390.0, height = 1000.0
        var state = preparedFormPortState(width: width), presentation = UILibraryPresentation()
        presentation.reduceMotion = true
        state.asyncOptions.input("Catalog reviewer draft", owner: .reviewers, at: 0)
        state.asyncOptions.prepare(
            width: UILibrary.card(119, width: width).width - 40, viewportWidth: width, at: 0,
            comboVisible: false, multipleVisible: false, reducedMotion: true)
        UILibrary.withComponentHeights(state: state) {
            for (index, caption) in [
                (118, "Search cities"), (119, "Catalog reviewer draft"),
                (120, state.emojiPicker.placeholder),
            ] {
                let scroll = UILibrary.navigationScrollTarget(index, width: width, height: height)
                let commandOnly = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll, nativeField: false,
                    presentation: presentation)
                let native = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll, nativeField: true,
                    presentation: presentation)
                func containsCaption(_ list: DisplayList) -> Bool {
                    list.commands.contains {
                        if case .text(_, let text, _, _, _) = $0 { return text == caption }
                        return false
                    }
                }
                #expect(containsCaption(commandOnly) && !containsCaption(native))
            }
        }
    }
    @Test func formAndEmojiPopupsEscapeCardAndHintClipsWithActionableOverflow() throws {
        let width = 390.0, height = 1000.0,
            viewport = Rect(0, UILibrary.contentTop - 8, 390, 1000 - UILibrary.contentTop + 8)
        for index in [118, 119, 120] {
            var state = preparedFormPortState(width: width), presentation = UILibraryPresentation()
            presentation.reduceMotion = true
            presentation.hintTime = 1
            if index == 120 {
                _ = state.emojiPicker.setOpen(true, at: 0)
                state.emojiPicker.advance(at: 1, visible: true, reducedMotion: true)
            } else {
                state.asyncOptions.focus(index == 118 ? .product : .reviewers, at: 0)
                state.asyncOptions.prepare(
                    width: UILibrary.card(index, width: width).width - 40, viewportWidth: width,
                    viewportHeight: viewport.height, at: 1, comboVisible: index == 118,
                    multipleVisible: index == 119, reducedMotion: true)
            }
            try UILibrary.withComponentHeights(state: state) {
                let scroll = UILibrary.navigationScrollTarget(index, width: width, height: height),
                    card = UILibrary.card(index, width: width, scroll: scroll)
                let panel: Rect
                if index == 120 {
                    let body = UILibrary.emojiPickerBody(width: width, scroll: scroll)
                    panel = try #require(
                        UILibrary.prepareEmojiPicker(
                            &state.emojiPicker, in: body, viewport: viewport, at: 1, visible: true,
                            reducedMotion: true)
                    ).bounds
                } else {
                    panel = try #require(
                        state.asyncOptions.popupGeometry(
                            combo: UILibrary.asyncComboBody(width: width, scroll: scroll),
                            multiple: UILibrary.asyncMultipleBody(width: width, scroll: scroll),
                            viewport: viewport)
                    ).panel
                }
                let list = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll, nativeField: false,
                    presentation: presentation)
                var clips = DisplayClipStack(viewport: Rect(0, 0, width, height)), found = false
                for command in list.commands {
                    if case .backdrop(let rect, _, _) = command, rect == panel {
                        #expect(clips.current == viewport)
                        found = true
                    }
                    clips.consume(command)
                }
                #expect(found)
                if index != 119 {
                    #expect(!card.contains(panel))
                    let prefix =
                        index == 120 ? "forms.emoji.picker.main." : "forms.async.product.option."
                    let outside = try #require(
                        list.hits.first {
                            $0.value.hasPrefix(prefix) && $0.acceptsInput && !card.contains($0.rect)
                        })
                    #expect(
                        list.hit(
                            x: outside.rect.x + outside.rect.width / 2,
                            y: outside.rect.y + outside.rect.height / 2)?.value == outside.value)
                }
            }
        }
    }
    private func preparedFormPortState(width: Double) -> UILibraryState {
        var state = UILibraryState()
        state.asyncOptions.prepare(
            width: UILibrary.card(118, width: width).width - 40, viewportWidth: width, at: 0,
            comboVisible: false, multipleVisible: false, reducedMotion: true)
        state.emojiPicker.advance(at: 0, visible: true, reducedMotion: true)
        state.emojiPicker.prepare(width: UILibrary.card(120, width: width).width - 40)
        return state
    }
    @Test func navigationPortsKeepStableIDsAndAuthoredAdjacentOrder() throws {
        let navigation = try #require(UILibrary.navigationGroups.first { $0.id == "navigation" })
        #expect(
            navigation.items.map(\.target) == [
                91, 14, 115, 116, 117, 18, 49, 47, 48, 165, 166, 152, 46,
            ])
        #expect(
            UILibrary.componentCount >= 124
                && UILibrary.componentTitles.count == UILibrary.componentCount)
        #expect(
            Array(UILibrary.componentTitles[115...117]) == [
                "Tabs · vertical and overflow", "Toolbar and toggle group",
                "Links as buttons (asChild)",
            ])
        for width in [390.0, 920, 1280] {
            let indices = [14, 115, 116, 117, 18]
            let actual = indices.sorted {
                let a = UILibrary.card($0, width: width), b = UILibrary.card($1, width: width)
                return a.y == b.y ? a.x < b.x : a.y < b.y
            }
            #expect(actual == indices)
            let ordinary = UILibrary.card(14, width: width).width
            #expect(
                [115, 116, 117].allSatisfy { UILibrary.card($0, width: width).width == ordinary })
        }
    }
    @Test func navigationCardsContainDefaultAndNotificationPanelsAtNarrowWidths() throws {
        for width in [320.0, 390, 401, 920, 1280] {
            for notifications in [false, true] {
                let state = preparedNavigationState(width: width, notifications: notifications)
                try UILibrary.withNavigationHeights(state: state) {
                    let card = UILibrary.card(115, width: width)
                    let body = UILibrary.advancedTabsBody(width: width, state: state)
                    let layout = try #require(state.advancedTabs.geometry(in: body))
                    let panel = try #require(
                        state.advancedTabs.settingPanels.value(
                            for: notifications ? "Notifications" : "Profile"))
                    #expect(card.height == state.advancedTabs.contentHeight)
                    #expect(card.contains(body))
                    for rect in [
                        layout.settingsList, layout.settingsPanel, layout.projectsList,
                        layout.projectsPanel,
                    ] { #expect(body.contains(rect)) }
                    #expect(layout.settingsPanel.height >= panel.height)
                    #expect(body.height >= layout.height)
                    #expect(
                        UILibrary.card(116, width: width).height >= 96 + state.toolbar.contentHeight
                    )
                    #expect(
                        UILibrary.card(117, width: width).height >= 96
                            + state.linksAsButtons.contentHeight)
                    #expect(UILibrary.contentHeight(width: width) > card.y + card.height)
                }
            }
        }
    }
    @Test func sampledNavigationHeightRestoresNestedCatalogsAndMovesFollowingRows() {
        let width = 390.0, initial = preparedNavigationState(width: width)
        var changed = preparedNavigationState(width: width, notifications: true)
        // A router message wraps independently of tab-panel and toolbar state.
        _ = changed.linksAsButtons.activate("navigation.links.pricing", at: 1)
        changed.linksAsButtons.prepare(width: UILibrary.card(117, width: width).width - 40)
        let baseline = UILibrary.card(18, width: width)
        let first = UILibrary.withNavigationHeights(state: initial) {
            let outer = UILibrary.card(18, width: width)
            UILibrary.withNavigationHeights(state: changed) {
                let delta =
                    UILibrary.navigationCardHeights(state: changed).values.reduce(0, +)
                    - UILibrary.navigationCardHeights(state: initial).values.reduce(0, +)
                #expect(abs(UILibrary.card(18, width: width).y - outer.y - delta) < 0.001)
            }
            #expect(UILibrary.card(18, width: width) == outer)
            return outer
        }
        #expect(first == baseline)
        #expect(UILibrary.card(18, width: width) == baseline)
    }
    @Test func catalogNavigationRoutesDrawControlsAndLinkMenuEscapesItsCard() throws {
        let width = 390.0, height = 840.0
        var state = preparedNavigationState(width: width), presentation = UILibraryPresentation()
        presentation.reduceMotion = true
        UILibrary.withNavigationHeights(state: state) {
            for (index, prefix) in [
                (115, "navigation.advanced.settings.tab."), (116, "navigation.toolbar.format."),
                (117, "navigation.links."),
            ] {
                let scroll = UILibrary.navigationScrollTarget(index, width: width, height: height)
                let list = UILibrary.draw(
                    state: state, width: width, height: height, scroll: scroll,
                    presentation: presentation)
                #expect(list.hits.contains { $0.value.hasPrefix(prefix) && $0.acceptsInput })
            }
        }
        state.linksAsButtons.setOpen(true, at: 0)
        try UILibrary.withNavigationHeights(state: state) {
            let scroll = UILibrary.navigationScrollTarget(117, width: width, height: height)
            let card = UILibrary.card(117, width: width, scroll: scroll)
            let list = UILibrary.draw(
                state: state, width: width, height: height, scroll: scroll,
                presentation: presentation)
            let report = try #require(list.hits.first { $0.value == "navigation.links.reports" })
            #expect(report.rect.y + report.rect.height > card.y + card.height)
            #expect(
                report.rect.y >= UILibrary.contentTop - 8
                    && report.rect.y + report.rect.height <= height)
            #expect(
                list.hit(
                    x: report.rect.x + report.rect.width / 2,
                    y: report.rect.y + report.rect.height / 2)?.value == report.value)
        }
    }
    private func preparedNavigationState(width: Double, notifications: Bool = false)
        -> UILibraryState
    {
        var state = UILibraryState()
        let bodyWidth = max(0, UILibrary.card(115, width: width).width - 40)
        if notifications { _ = state.advancedTabs.select("Notifications", settings: true, at: 0) }
        state.advancedTabs.prepare(
            width: bodyWidth, viewportWidth: width, at: 0, visible: false, reducedMotion: true)
        state.toolbar.prepare(width: bodyWidth)
        state.linksAsButtons.prepare(width: bodyWidth)
        return state
    }
    @Test func dynamicSingleColumnCardsReserveTheSharedRowsMaximum() {
        let width = 1280.0
        let small = UILibrary.withUpgradeHeight(200) {
            (
                UILibrary.card(112, width: width), UILibrary.card(54, width: width),
                UILibrary.card(114, width: width), UILibrary.contentHeight(width: width)
            )
        }
        let tall = UILibrary.withUpgradeHeight(500) {
            (
                UILibrary.card(112, width: width), UILibrary.card(54, width: width),
                UILibrary.card(114, width: width), UILibrary.contentHeight(width: width)
            )
        }
        let delta = max(500, small.1.height) - max(200, small.1.height)
        #expect(small.0.y == small.1.y && tall.0.y == tall.1.y)
        #expect(small.0.height == 200 && tall.0.height == 500)
        #expect(abs(tall.2.y - small.2.y - delta) < 0.001)
        #expect(abs(tall.3 - small.3 - delta) < 0.001)
        #expect(tall.2.y >= tall.0.y + tall.0.height + UILibrary.cardGap)
    }
    @Test func animatedCardGeometryIsScopedPerCatalogAndRestoresNestedLayouts() {
        let width = 1280.0, baseline = UILibrary.card(111, width: width)
        let first = UILibrary.withTagsHeight(600) {
            let outer = UILibrary.card(111, width: width), top = UILibrary.card(109, width: width).y
            let nested = UILibrary.withTagsHeight(1000) { UILibrary.card(111, width: width) }
            #expect(abs(nested.y - outer.y - 400) < 0.001)
            #expect(UILibrary.card(109, width: width).y == top)
            #expect(UILibrary.card(111, width: width) == outer)
            return outer
        }
        let second = UILibrary.withTagsHeight(1000) { UILibrary.card(111, width: width) }
        #expect(abs(second.y - first.y - 400) < 0.001)
        #expect(UILibrary.card(111, width: width) == baseline)
    }
    @Test func concurrentCatalogsAtTheSameWidthKeepTheirOwnAnimatedExtent() async {
        let results = await withTaskGroup(
            of: (Double, Double).self, returning: [(Double, Double)].self
        ) { group in
            for height in [600.0, 1000.0] {
                group.addTask {
                    await UILibrary.$galleryTagsHeight.withValue(height) {
                        await Task.yield()
                        return (height, UILibrary.card(111, width: 1280).y)
                    }
                }
            }
            var collected: [(Double, Double)] = []
            for await value in group { collected.append(value) }
            return collected.sorted { $0.0 < $1.0 }
        }
        #expect(results.count == 2)
        #expect(abs(results[1].1 - results[0].1 - 400) < 0.001)
    }
    @Test func nativeEditorGeometryAndDrawingUseTheSameSampledAnimatedHeight() {
        let width = 1280.0, height = 1000.0
        var state = UILibraryState(), presentation = UILibraryPresentation()
        _ = state.permissionRequest.beginEditing(at: 0)
        state.permissionRequest.advance(at: 2)
        presentation.hintTime = 2
        presentation.reduceMotion = true
        UILibrary.withTagsHeight(800) {
            let scroll = UILibrary.navigationScrollTarget(100, width: width, height: height)
            let body = UILibrary.permissionRequestBody(width: width, scroll: scroll)
            let native = state.permissionRequest.layout(in: body, at: 2, reducedMotion: true)
                .subjectEditor
            let list = UILibrary.draw(
                state: state, width: width, height: height, scroll: scroll, nativeField: true,
                presentation: presentation)
            #expect(list.hits.first { $0.value == "permission.request.subject" }?.rect == native)
        }
    }
    @Test func forecastRangesKeepTodayAndFutureBandAligned() throws {
        for (range, count) in [(7, 11), (30, 38), (90, 113)] {
            let data = try #require(UILibraryCatalogData.forecast[range])
            #expect(data.count == count)
            let today = data[range - 1], actual = try #require(today.values["actual"] ?? nil)
            #expect(today.label == "Today")
            #expect(today.values["forecast"] ?? nil == actual)
            #expect(today.values["lo"] ?? nil == actual && today.values["hi"] ?? nil == actual)
            #expect(data[range].values["actual"] ?? nil == nil)
            let low = try #require(data.last?.values["lo"] ?? nil),
                high = try #require(data.last?.values["hi"] ?? nil)
            #expect(high > low && data.last?.label.hasPrefix("+") == true)
        }
        #expect(UILibraryCatalogData.tickers.map { $0.prices.count } == [30, 30, 30, 30, 30])
        #expect(UILibraryCatalogData.tickers[0].prices.last == 142.3)
        #expect(UILibraryCatalogData.sparkVariants.count == 28)
    }
    @Test func liveClockDropsOffscreenTimeAndNeverCatchesUpInABurst() {
        var clock = UILibraryLiveSchedule()
        let initial = clock.due("sparks", at: 0, enabled: true, visible: true, interval: 1.4)
        #expect(!initial)
        #expect(clock.next == 1.4)
        let tick = clock.due("sparks", at: 1.4, enabled: true, visible: true, interval: 1.4)
        #expect(tick)
        let hidden = clock.due("sparks", at: 2, enabled: true, visible: false, interval: 1.4)
        #expect(!hidden && clock.next == nil)
        let returned = clock.due("sparks", at: 100, enabled: true, visible: true, interval: 1.4)
        #expect(!returned)
        #expect(clock.next == 101.4)
        let late = clock.due("sparks", at: 500, enabled: true, visible: true, interval: 1.4)
        #expect(late)
        let repeated = clock.due("sparks", at: 500, enabled: true, visible: true, interval: 1.4)
        #expect(!repeated)
        let paused = clock.due("sparks", at: 501, enabled: false, visible: true, interval: 1.4)
        #expect(!paused && clock.next == nil)
    }
    @Test func physicalGalleryOrderMatchesMenuCategoriesAndStartsEachSectionOnAFreshRow() {
        let expected = UILibrary.navigationGroups.flatMap(\.items).map(\.target)
        #expect(
            expected.count == UILibrary.componentCount
                && Set(expected) == Set(0..<UILibrary.componentCount))
        for width in [390.0, 920, 1280] {
            let ordered = (0..<UILibrary.componentCount).sorted { a, b in
                let left = UILibrary.card(a, width: width), right = UILibrary.card(b, width: width)
                return left.y == right.y ? left.x < right.x : left.y < right.y
            }
            #expect(ordered == expected)
            var previousBottom = UILibrary.contentTop - UILibrary.cardGap
            for group in UILibrary.navigationGroups {
                guard let first = group.items.first else { continue }
                let frame = UILibrary.card(first.target, width: width)
                #expect(frame.x == UILibrary.sidebarWidth(width) + UILibrary.inset)
                #expect(frame.y + 0.0001 >= previousBottom + UILibrary.cardGap)
                previousBottom = group.items.map { UILibrary.card($0.target, width: width) }.map {
                    $0.y + $0.height
                }.max()!
            }
        }
    }
    @Test func sharedRowsHaveOrderedColumnsAndClearTheTallestCard() {
        for width in [390.0, 920, 1280] {
            let rows = Dictionary(
                grouping: 0..<UILibrary.componentCount, by: { UILibrary.card($0, width: width).y })
            let tops = rows.keys.sorted()
            for (index, top) in tops.enumerated() {
                let frames = rows[top]!.map { UILibrary.card($0, width: width) }.sorted {
                    $0.x < $1.x
                }
                #expect(frames.count <= UILibrary.columns(width: width))
                for (a, b) in zip(frames, frames.dropFirst()) {
                    #expect(b.x >= a.x + a.width + UILibrary.cardGap)
                }
                if index + 1 < tops.count {
                    #expect(
                        tops[index + 1] + 0.0001 >= frames.map { $0.y + $0.height }.max()!
                            + UILibrary.cardGap)
                }
            }
            let spark = UILibrary.card(87, width: width)
            #expect(spark.height == 560)
            #expect(UILibrary.contentHeight(width: width) > spark.y + spark.height)
        }
    }
    @Test func fullWidthAgentCardsKeepTheirCategoryPositionsAndContentBounds() {
        let ordered = UILibrary.navigationGroups.flatMap(\.items).map(\.target)
        for width in [390.0, 920, 1280] {
            let total = UILibrary.contentHeight(width: width)
            for index in [88, 89, 90] {
                let frame = UILibrary.card(index, width: width)
                #expect(frame.x == UILibrary.sidebarWidth(width) + UILibrary.inset)
                #expect(frame.width == UILibrary.contentWidth(width) - UILibrary.inset * 2)
                #expect(
                    (0..<UILibrary.componentCount).filter {
                        UILibrary.card($0, width: width).y == frame.y
                    } == [index])
                #expect(
                    frame.y >= UILibrary.contentTop && frame.y + frame.height <= total - 20 + 0.0001
                )
            }
            #expect(
                UILibrary.card(88, width: width).height == UILibrary.transitCardHeight(width: width)
            )
            let trace = UILibrary.traceBody(width: width)
            #expect(UILibrary.card(89, width: width).contains(trace))
            for failure in [false, true] {
                let model = UITraceWaterfall.example(failure: failure)
                #expect(model.layout(in: trace).verticalMaximum == 0)
            }
            #expect(UILibrary.card(90, width: width).height == 700)
            let last = UILibrary.card(ordered.last!, width: width)
            #expect(abs(total - (last.y + last.height + UILibrary.cardGap + 20)) < 0.0001)
        }
    }
    @Test func stableComponentIdsKeepLegacyHeightsAndScrollSelectionUsesPhysicalRows() {
        for width in [390.0, 920, 1280] {
            #expect(
                (0..<65).allSatisfy {
                    UILibrary.card($0, width: width).height == UILibrary.cardHeight
                })
            #expect((65..<87).allSatisfy { UILibrary.card($0, width: width).height == 400 })
            let height = 840.0
            for group in UILibrary.navigationGroups {
                guard let first = group.items.first else { continue }
                let scroll = UILibrary.navigationScrollTarget(
                    first.target, width: width, height: height)
                #expect(
                    UILibrary.navigationSelection(
                        UILibraryState(), width: width, height: height, scroll: scroll)?.target
                        == first.target)
            }
            if UILibrary.columns(width: width) == 2 {
                let left = UILibrary.card(0, width: width), right = UILibrary.card(41, width: width)
                #expect(left.y == right.y && left.x < right.x)
                let scroll = UILibrary.navigationScrollTarget(41, width: width, height: height)
                var clicked = UILibraryState()
                clicked.navigationSelected = "c41"
                #expect(
                    UILibrary.navigationSelection(
                        clicked, width: width, height: height, scroll: scroll)?.target == 41)
                #expect(
                    UILibrary.navigationSelection(
                        UILibraryState(), width: width, height: height, scroll: scroll)?.target == 0
                )
            }
        }
    }
    @Test func sectionSelectionFollowsTheReadableRowAndPreservesLargeDiagrams() {
        let height = 840.0, topInset = UILibrary.contentTop - 8
        for width in [390.0, 920, 1280] {
            let otp = UILibrary.card(30, width: width)
            let nextTarget = UILibrary.componentOrder.first {
                UILibrary.card($0, width: width).y > otp.y + 0.5
            }!
            let otpTailScroll = otp.y + otp.height - topInset - 70
            #expect(abs(otp.y + otp.height - otpTailScroll - topInset - 70) < 0.0001)
            var staleClick = UILibraryState()
            staleClick.navigationSelected = "c30"
            #expect(
                UILibrary.navigationSelection(
                    staleClick, width: width, height: height, scroll: otpTailScroll)?.target
                    == nextTarget)
            for target in [30, nextTarget] {
                let scroll = UILibrary.navigationScrollTarget(target, width: width, height: height)
                var requested = UILibraryState()
                requested.navigationSelected = "c\(target)"
                #expect(
                    UILibrary.navigationSelection(
                        requested, width: width, height: height, scroll: scroll)?.target == target)
            }
            for target in [90, 89] {
                let diagram = UILibrary.card(target, width: width)
                let scroll = diagram.y + diagram.height - topInset - 560
                #expect(diagram.height > 560)
                #expect(560 > (height - topInset) / 2)
                #expect(
                    UILibrary.navigationSelection(
                        UILibraryState(), width: width, height: height, scroll: scroll)?.target
                        == target)
            }
        }
    }
    @Test func interruptedReflowAndLiveTicksKeepSemanticDataAndArrayLengths() {
        var state = UILibraryCatalogState.initial
        state.mutateTree("grow", at: 10, seen: 0, reduced: false)
        let visible = state.treeFrame(at: 10.1, seen: 0, reduced: false)
        state.mutateTree("shuffle", at: 10.1, seen: 0, reduced: false)
        let interrupted = state.treeFrame(at: 10.1, seen: 0, reduced: false)
        for tile in visible.tiles {
            #expect(interrupted.tiles.first { $0.label == tile.label }?.rect == tile.rect)
        }
        let before = state.tickers.rows[0].prices
        state.tick(at: 20, reduced: false)
        #expect(state.tickers.rows[0].prices.count == 30 && state.variants.values.count == 28)
        #expect(Array(state.tickers.rows[0].prices.dropLast()) == Array(before.dropFirst()))
        #expect(state.tickers.rows[0].prices.last != before.last)
        state.changeRange(7, at: 30)
        #expect(state.range == 7 && state.forecast.rows.count == 11)
    }
}
