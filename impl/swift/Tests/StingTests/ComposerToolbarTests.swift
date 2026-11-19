import Testing
import StingRender

struct ComposerToolbarTests {
    @Test func followUpOptionsStayAttachedToSendAcrossWidthsAndExpansion() throws {
        let labels: [HitAction: String] = [.attach: "Add material", .route: "Message to model",
            .approval: "Ask for approval", .model: "Settings"]
        for width in [280.0, 500, 1000, 2000] {
            for expansion in [0.0, 0.5, 1.0] {
                let toolbar = ComposerToolbar(width: width, height: 184, labels: labels,
                    expansion: labels.mapValues { _ in expansion }, hasSendOptions: true)
                let options = try #require(toolbar.sendOptionsRect)
                let send = try #require(toolbar.rect(for: .send))
                let settings = try #require(toolbar.rect(for: .model))
                #expect(options.x + options.width == send.x)
                #expect(options.y == send.y && options.height == send.height)
                #expect(settings.x + settings.width < options.x)
                #expect(toolbar.items[2].rect.x + toolbar.items[2].rect.width <= settings.x)
                #expect(toolbar.focusActions.suffix(2) == [.queueAuto, .send])
                var frame = DisplayList(width: width, height: 184)
                toolbar.drawSendOptions(automatic: true, focused: false, into: &frame)
                let hit = try #require(frame.hits.first)
                #expect(frame.hits.count == 1 && hit.action == .queueAuto)
                #expect(hit.rect == options)
                #expect(hit.accessibilityLabel?.contains("Automatic") == true)
                #expect(!options.contains(send.x + send.width / 2, send.y + send.height / 2))
            }
        }
    }

    @Test func shellToolbarHasNoFollowUpOptions() {
        let toolbar = ComposerToolbar(width: 500, height: 184, labels: [:], expansion: [:])
        #expect(toolbar.sendOptionsRect == nil)
        #expect(!toolbar.focusActions.contains(.queueAuto))
        var frame = DisplayList(width: 500, height: 184)
        toolbar.drawSendOptions(automatic: false, focused: false, into: &frame)
        #expect(frame.hits.isEmpty && frame.commands.isEmpty)
    }

    @Test func expandedControlsKeepThePrimaryActionAnchoredWithoutOverlap() {
        let labels: [HitAction: String] = [
            .attach: "Add material", .route: "Message to model", .approval: "Ask for approval",
            .model: "Settings",
        ]
        for width in [300.0, 500, 900] {
            let compact = ComposerToolbar(width: width, height: 184, labels: labels, expansion: [:])
            let expanded = ComposerToolbar(
                width: width, height: 184, labels: labels,
                expansion: Dictionary(uniqueKeysWithValues: labels.keys.map { ($0, 1.0) }))
            #expect(compact.items.last?.rect == expanded.items.last?.rect)
            for pair in zip(expanded.items, expanded.items.dropFirst()) {
                #expect(pair.0.rect.x + pair.0.rect.width <= pair.1.rect.x)
            }
            let content = ComposerContentLayout(
                width: width, height: 184, docked: false, attachmentWidths: [], suggestionCount: 0,
                hasStatus: false)
            #expect(expanded.items.first?.rect.x == content.editor.x)
            #expect(
                expanded.items.last!.rect.x + expanded.items.last!.rect.width == width
                    - ComposerContentLayout.Metrics.horizontalInset)
            for toolbar in [compact, expanded] {
                let send = toolbar.items.last!.iconRect
                for item in toolbar.items {
                    #expect(item.iconRect.y + item.iconRect.height / 2 == send.y + send.height / 2)
                    #expect(item.iconRect.x >= item.rect.x)
                    #expect(item.iconRect.x + item.iconRect.width <= item.rect.x + item.rect.width)
                }
                let settings = toolbar.items[3].rect, primary = toolbar.items[4].rect
                #expect(
                    primary.x - settings.x - settings.width >= ComposerContentLayout.Metrics
                        .toolbarGap - 0.0001)
            }
        }
    }
    @Test func easingStartsQuicklyAndSettlesAtTheTarget() {
        #expect(ComposerToolbar.eased(0) == 0)
        #expect(ComposerToolbar.eased(0.5) > 0.8)
        #expect(ComposerToolbar.eased(1) == 1)
        #expect(ComposerToolbar.eased(2) == 1)
    }
    @Test func capturedSliderUsesOriginalTrackAndClampsOutsideDrags() {
        let controls = ModelControls(
            efforts: [.low, .medium, .high], speeds: [.standard, .fast], options: .init())
        #expect(controls.index(atX: -100, width: 390, for: .effort) == 0)
        #expect(controls.index(atX: 900, width: 390, for: .effort) == 3)
        #expect(controls.index(atX: 195, width: 390, for: .speed) == 1)
        var frame = DisplayList(width: 390, height: controls.height)
        controls.draw(width: 390, into: &frame)
        let thinking = frame.hits.filter { $0.action == .effort }
        let speed = frame.hits.filter { $0.action == .speed }
        #expect(thinking.count == 1 && speed.count == 1)
        #expect(thinking[0].rect.y + thinking[0].rect.height < speed[0].rect.y)
    }
}
