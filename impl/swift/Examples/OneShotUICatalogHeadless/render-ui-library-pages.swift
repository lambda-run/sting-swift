import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender
import OneShotUICatalogSupport

extension HeadlessCatalogRenderer {
    private enum PagePose: String, CaseIterable {
        case pricingMonthly = "pricing-monthly"
        case pricingExit = "pricing-yearly-exit-mid"
        case pricingEnter = "pricing-yearly-enter-mid"
        case pricingYearly = "pricing-yearly-settled"
        case pricingHover = "pricing-hover-mid"
        case pricingChoice = "pricing-choice-toast"
        case checkoutCart = "checkout-cart"
        case checkoutPromo = "checkout-promo-applied"
        case checkoutDetails = "checkout-details"
        case checkoutEmailError = "checkout-email-error"
        case checkoutPayment = "checkout-payment"
        case checkoutPending = "checkout-pending"
        case checkoutDeclined = "checkout-declined"
        case checkoutError = "checkout-payment-error"
        case checkoutSuccess = "checkout-success"
        case profilePosts = "profile-posts"
        case profileProjects = "profile-projects"
        case profileFollowMid = "profile-follow-mid"
        case profileFollow = "profile-follow-settled"
        case profileMessage = "profile-message-toast"
        case checklistDefault = "checklist-default"
        case checklistNear = "checklist-near-complete"
        case checklistMid = "checklist-completion-mid"
        case checklistComplete = "checklist-complete"
        var card: Int {
            switch self {
            case .pricingMonthly, .pricingExit, .pricingEnter, .pricingYearly, .pricingHover,
                .pricingChoice:
                135
            case .checkoutCart, .checkoutPromo, .checkoutDetails, .checkoutEmailError,
                .checkoutPayment, .checkoutPending, .checkoutDeclined, .checkoutError,
                .checkoutSuccess:
                136
            case .profilePosts, .profileProjects, .profileFollowMid, .profileFollow,
                .profileMessage:
                137
            default: 138
            }
        }
        var frames: Int {
            switch self {
            case .pricingExit: 64
            case .pricingEnter: 73
            case .pricingHover, .profileFollowMid: 69
            case .pricingYearly, .pricingChoice, .profileProjects, .profileFollow, .profileMessage,
                .checklistNear:
                108
            case .checkoutEmailError: 96
            case .checkoutPayment: 150
            case .checkoutPending: 174
            case .checkoutDeclined, .checkoutSuccess, .checklistComplete: 240
            case .checkoutError: 132
            case .checklistMid: 102
            default: 90
            }
        }
        var time: Double { Double(frames) / 60 }
        var paymentScenario: Bool {
            [
                .checkoutPayment, .checkoutPending, .checkoutDeclined, .checkoutError,
                .checkoutSuccess,
            ].contains(self)
        }
    }
    private enum PageRenderError: Error { case invalid(String) }
    private struct PageAction: Codable { let frame: Int, kind, value: String }
    private struct PageEvidence: Codable {
        let file, pose, theme: String
        let targetCard, frame, pixelWidth, pixelHeight, commands, hits: Int
        let width, height, time, scroll: Double
        let card, body: Rect
        let sharedHeights: [Int: Double]
        let states: [String: String], numbers: [String: Double], flags: [String: Bool],
            deadlines: [String: Double]
        let actions: [PageAction], effects, hitValues: [String]
        let finiteCommands, balancedClips, targetCardFullyVisible,
            sharedHeightSnapshotVerified: Bool
    }
    private struct PageProof: Codable {
        let sourceCommit, rendering, focusVerification, providerScope: String
        let catalogComponentCount, poseCount, expectedPNGCount, actualPNGCount: Int
        let coverageCards: [Int]
        let outputs: [PageEvidence]
    }
    /// Twenty-four injected-clock poses, two widths, two semantic palettes.
    /// Uses only a caller-supplied device/private textures; no application,
    /// window, native editor, desktop capture, focus or OS input is involved.
    @MainActor static func renderPages(to output: URL, device: MTLDevice) throws {
        guard UILibrary.componentCount >= 139 else {
            throw PageRenderError.invalid("Expected page cards135–138 in the catalog")
        }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var evidence: [PageEvidence] = []
        for theme in [ColorTheme.sting, .light] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            renderer.backdropBlurRadius = palette.inlineBackdropBlurRadius(
                reduceTransparency: false)
            for width in [390.0, 1280.0] {
                for pose in PagePose.allCases {
                    let height = 1800.0,
                        viewport = Rect(
                            0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8)
                    var state = UILibraryState()
                    state.pagePorts = UILibraryPagePortsState(currentYear: 2026, currentMonth: 11)
                    state.themeLabel = theme.title
                    preparePageBackground(&state, width: width, viewport: viewport)
                    var scroll = placePageFrame(
                        &state, width: width, height: height, pose: pose, at: 0)
                    var actions: [PageAction] = [], effects: [String] = [],
                        toasts = UILibraryPageToastsState()
                    toasts.advance(
                        at: 0, available: true, reducedMotion: false, viewport: viewport,
                        paused: false)
                    for frame in 1...pose.frames {
                        let now = Double(frame) / 60
                        scroll = placePageFrame(
                            &state, width: width, height: height, pose: pose, at: now)
                        try applyPageActions(
                            pose, frame: frame, to: &state, at: now, actions: &actions)
                        drainPageEffects(&state, at: now, toasts: &toasts, into: &effects)
                        toasts.advance(
                            at: now, available: true, reducedMotion: false, viewport: viewport,
                            paused: false)
                        scroll = placePageFrame(
                            &state, width: width, height: height, pose: pose, at: now)
                        drainPageEffects(&state, at: now, toasts: &toasts, into: &effects)
                        toasts.advance(
                            at: now, available: true, reducedMotion: false, viewport: viewport,
                            paused: false)
                    }
                    var presentation = UILibraryPresentation()
                    presentation.time = pose.time
                    presentation.hintTime = pose.time
                    presentation.reduceMotion = false
                    try withPageHeights(state: state, at: pose.time) {
                        let card = UILibrary.card(pose.card, width: width, scroll: scroll)
                        guard
                            let body = UILibrary.pagePortBodies(width: width, scroll: scroll)[
                                pose.card], body.x == card.x + 20, body.y == card.y,
                            body.width == card.width - 40, body.height == card.height,
                            viewport.contains(card, tolerance: 0.001)
                        else {
                            throw PageRenderError.invalid(
                                "Target page body/card not fully placed: \(pose.rawValue)")
                        }
                        for index in 135...138 {
                            guard let expected = state.pagePorts.heights[index], expected > 0,
                                abs(
                                    UILibrary.card(index, width: width, scroll: scroll).height
                                        - expected) < 0.000001
                            else {
                                throw PageRenderError.invalid(
                                    "Page height snapshot disagrees for card\(index)")
                            }
                        }
                        try assertPagePose(pose, state: state)
                        var list = UILibrary.draw(
                            state: state, width: width, height: height, scroll: scroll,
                            nativeField: false, presentation: presentation)
                        // Actual local queue effects compose after the root's card
                        // clips and overlays, just as the real gallery host does.
                        toasts.draw(
                            focused: state.focusedValue, hovered: state.hoveredValue, into: &list)
                        if [.pricingChoice, .profileMessage, .checklistMid, .checklistComplete]
                            .contains(pose)
                        {
                            guard toasts.count == 1,
                                list.hits.contains(where: {
                                    $0.value.hasPrefix("pages.toast.close.")
                                })
                            else {
                                throw PageRenderError.invalid(
                                    "Missing actual local toast for \(pose.rawValue)")
                            }
                        }
                        _ = try JSONEncoder().encode(list.commands)
                        var depth = 0
                        for command in list.commands {
                            switch command {
                            case .clip, .clipRounded: depth += 1
                            case .unclip:
                                depth -= 1
                                guard depth >= 0 else {
                                    throw PageRenderError.invalid("Negative clip depth")
                                }
                            default: break
                            }
                        }
                        guard depth == 0 else { throw PageRenderError.invalid("Unbalanced clips") }
                        let targetPrefix =
                            pose.card == 135
                            ? "pages.pricing."
                            : (pose.card == 136
                                ? "pages.checkout."
                                : (pose.card == 137 ? "pages.profile." : "pages.checklist."))
                        let targetHits = list.hits.filter { $0.value.hasPrefix(targetPrefix) }
                        guard !targetHits.isEmpty,
                            targetHits.allSatisfy({
                                [$0.rect.x, $0.rect.y, $0.rect.width, $0.rect.height].allSatisfy(
                                    \.isFinite)
                            })
                        else {
                            throw PageRenderError.invalid("Missing/invalid actual page hit targets")
                        }
                        let name = "\(pose.rawValue)-\(theme.rawValue)-\(Int(width)).png"
                        renderer.commands = list.commands
                        let image = try renderer.image(
                            size: CGSize(width: width, height: height), scale: 1)
                        guard
                            let destination = CGImageDestinationCreateWithURL(
                                output.appendingPathComponent(name) as CFURL,
                                UTType.png.identifier as CFString, 1, nil)
                        else { throw PageRenderError.invalid("PNG destination") }
                        CGImageDestinationAddImage(destination, image, nil)
                        guard CGImageDestinationFinalize(destination) else {
                            throw PageRenderError.invalid("PNG write")
                        }
                        evidence.append(
                            pageEvidence(
                                pose, state: state, file: name, theme: theme.rawValue, width: width,
                                height: height, scroll: scroll, card: card, body: body, list: list,
                                pixelWidth: image.width, pixelHeight: image.height,
                                actions: actions, effects: effects))
                    }
                }
            }
        }
        let names = Set(evidence.map(\.file)),
            actual = evidence.filter {
                FileManager.default.fileExists(atPath: output.appendingPathComponent($0.file).path)
            }.count, expected = PagePose.allCases.count * 4
        guard expected == 96, evidence.count == expected, names.count == expected,
            actual == expected, Set(evidence.map(\.targetCard)) == Set(135...138)
        else {
            throw PageRenderError.invalid("Expected96 unique written page PNGs covering135–138")
        }
        let proof = PageProof(
            sourceCommit: "83a885a0c3893547752ca8f33aea8c3add2ede92",
            rendering:
                "Real root catalog, actual shared card heights and source-effect local toast queues, production Metal renderer into private textures; native font/theme rendering, no browser-pixel equivalence claim",
            focusVerification:
                "Logical focus/reveal effects modeled only; no OS focus or native editor verification",
            providerScope:
                "Injected2026-11 expiry date and exact local fake promo0.3s/payment1.1s providers; no network, purchase, payment processing or sales contact",
            catalogComponentCount: UILibrary.componentCount, poseCount: PagePose.allCases.count,
            expectedPNGCount: expected, actualPNGCount: actual,
            coverageCards: Array(Set(evidence.map(\.targetCard))).sorted(), outputs: evidence)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(proof).write(
            to: output.appendingPathComponent("proof.json"), options: .atomic)
        print(
            "Exported \(actual) offscreen page PNGs and proof.json for cards135–138; no desktop APIs or native-focus claim."
        )
    }
    private static func preparePageBackground(
        _ state: inout UILibraryState, width: Double, viewport: Rect
    ) {
        let full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(132, width: width).width - 40)
        state.tagsOverTime.prepare(width: full, at: 0, visible: false, reducedMotion: true)
        state.upgradePrompt.prepare(width: max(0, UILibrary.card(112, width: width).width - 40))
        state.upgradePrompt.advance(at: 0, visible: false, reducedMotion: true)
        state.advancedTabs.prepare(
            width: column, viewportWidth: width, at: 0, visible: false, reducedMotion: true)
        state.toolbar.prepare(width: column)
        state.toolbar.advance(at: 0, visible: false, reducedMotion: true)
        state.linksAsButtons.prepare(width: column)
        state.linksAsButtons.advance(at: 0, visible: false, reducedMotion: true)
        state.asyncOptions.prepare(
            width: full, viewportWidth: width, viewportHeight: viewport.height, at: 0,
            comboVisible: false, multipleVisible: false, reducedMotion: true)
        state.emojiPicker.advance(at: 0, visible: false, reducedMotion: true)
        state.emojiPicker.prepare(width: column, viewportHeight: viewport.height)
        state.datePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        state.diagramPorts.measure(
            .init(
                fullWidth: full,
                viewport: viewport,
                at: 0,
                reducedMotion: true))
        state.collaborationPorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport))
        state.overlayPorts.measure(
            .init(
                fullWidth: column,
                viewport: viewport))
        state.pagePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport))
    }
    @discardableResult private static func placePageFrame(
        _ state: inout UILibraryState, width: Double, height: Double, pose: PagePose, at now: Double
    ) -> Double {
        let viewport = Rect(0, UILibrary.contentTop - 8, width, height - UILibrary.contentTop + 8),
            full = max(0, UILibrary.contentWidth(width) - UILibrary.inset * 2 - 40),
            column = max(0, UILibrary.card(132, width: width).width - 40)
        state.pagePorts.measure(
            .init(
                fullWidth: full,
                columnWidth: column,
                viewport: viewport))
        var scroll = 0.0
        for _ in 0..<2 {
            let previous = state.pagePorts.heights
            scroll = withPageHeights(state: state, at: now) {
                let target = UILibrary.navigationScrollTarget(
                    pose.card, width: width, height: height)
                state.pagePorts.prepare(
                    .init(
                        bodies: UILibrary.pagePortBodies(width: width, scroll: target),
                        viewport: viewport,
                        at: now,
                        available: true,
                        reducedMotion: false))
                return target
            }
            state.pagePorts.measure(
                .init(
                    fullWidth: full,
                    columnWidth: column,
                    viewport: viewport))
            if previous == state.pagePorts.heights { break }
        }
        return scroll
    }
    private static func applyPageActions(
        _ pose: PagePose, frame: Int, to state: inout UILibraryState, at now: Double,
        actions: inout [PageAction]
    ) throws {
        func record(_ kind: String, _ value: String) {
            actions.append(PageAction(frame: frame, kind: kind, value: value))
        }
        func input(_ field: String, _ text: String) throws {
            let result = state.pagePorts.checkout.input(
                field: field, text: text, selection: NSRange(location: text.utf16.count, length: 0),
                at: now)
            guard result.accepted else {
                throw PageRenderError.invalid("Rejected injected field\(field)")
            }
            record(
                "input",
                field == "card" ? "card ending " + String(text.suffix(4)) : field + "=" + text)
        }
        func activate(_ value: String) throws {
            guard state.pagePorts.activate(value, at: now) else {
                throw PageRenderError.invalid("Rejected fixture action \(value)")
            }
            record("activate", value)
        }
        if frame == 30 {
            if pose.card == 136 && pose != .checkoutCart && pose != .checkoutPromo {
                try activate("pages.checkout.next")
            }
            if pose == .checkoutPromo {
                try input("promo", "SAVE10")
                try activate("pages.checkout.apply")
            }
            if [.checklistNear, .checklistMid, .checklistComplete].contains(pose) {
                try activate("pages.checklist.task.2")
            }
        }
        if frame == 60 {
            if [.pricingExit, .pricingEnter, .pricingYearly, .pricingChoice].contains(pose) {
                try activate("pages.pricing.yearly")
            }
            if pose == .pricingHover {
                state.hoveredValue = "pages.pricing.card.1"
                state.pagePorts.hover(state.hoveredValue, at: now)
                record("hover", "pages.pricing.card.1")
            }
            if pose == .profileProjects { try activate("pages.profile.tab.projects") }
            if pose == .profileMessage { try activate("pages.profile.message") }
            if pose == .profileFollow || pose == .profileFollowMid {
                try activate("pages.profile.follow")
            }
            if [.checklistNear, .checklistMid, .checklistComplete].contains(pose) {
                try activate("pages.checklist.task.3")
            }
        }
        if frame == 90 {
            if pose == .pricingChoice { try activate("pages.pricing.plan.1") }
            if pose.paymentScenario { try activate("pages.checkout.next") }
            if pose == .checkoutEmailError {
                try input("email", "alex@")
                try activate("pages.checkout.next")
            }
            if pose == .checklistMid || pose == .checklistComplete {
                try activate("pages.checklist.task.4")
            }
        }
        if frame == 126 {
            if [.checkoutPending, .checkoutDeclined, .checkoutSuccess].contains(pose) {
                try input(
                    "card",
                    pose == .checkoutDeclined
                        ? UILibraryCheckoutState.declinedCard : "4242424242424242")
                try input("expiry", "1230")
                try input("cvc", "123")
            }
            if pose == .checkoutError { try activate("pages.checkout.pay") }
        }
        if frame == 150, [.checkoutPending, .checkoutDeclined, .checkoutSuccess].contains(pose) {
            try activate("pages.checkout.pay")
        }
    }
    private static func drainPageEffects(
        _ state: inout UILibraryState, at now: Double, toasts: inout UILibraryPageToastsState,
        into evidence: inout [String]
    ) {
        for effect in state.pagePorts.takeEffects() {
            switch effect {
            case .focus(let value), .focusReveal(let value):
                state.focusedValue = value
                evidence.append("logical-focus:" + value)
            case .toast(let title, let description, let tone):
                toasts.enqueue(title: title, description: description, tone: tone, at: now)
                evidence.append("local-toast:" + title + " | " + description)
            case .pricingChoice(let choice):
                evidence.append(
                    "choice:" + choice.plan.name + (choice.yearly ? ":yearly" : ":monthly"))
            case .checkoutComplete: evidence.append("local-checkout-complete")
            case .profileFollow(let on): evidence.append("follow:\(on)")
            case .profileMessage: evidence.append("local-profile-message")
            case .checklistChange(let done):
                evidence.append("checklist:" + done.joined(separator: ","))
            case .checklistComplete: evidence.append("local-checklist-complete")
            }
        }
    }
    private static func assertPagePose(_ pose: PagePose, state: UILibraryState) throws {
        let ports = state.pagePorts, pricing = ports.pricing.table,
            checkout = ports.checkout.checkout, profile = ports.profile.model,
            checklist = ports.checklist.model
        func require(_ value: Bool, _ message: String) throws {
            guard value else { throw PageRenderError.invalid(pose.rawValue + ": " + message) }
        }
        switch pose {
        case .pricingMonthly:
            try require(
                !pricing.yearly && pricing.monthlyPrices.map(\.value) == [0, 24, 79],
                "monthly fixture changed")
        case .pricingExit:
            try require(
                pricing.yearly && !pricing.displayedYearly && pricing.isBillingExiting
                    && pricing.billingOpacity > 0 && pricing.billingOpacity < 1,
                "not billing exit midpoint")
        case .pricingEnter:
            try require(
                pricing.displayedYearly && !pricing.isBillingExiting && pricing.billingOpacity > 0
                    && pricing.billingOpacity < 1, "not billing entrance midpoint")
        case .pricingYearly:
            try require(
                pricing.yearly && pricing.displayedYearly && !pricing.isAnimating
                    && pricing.yearlyPrices.map(\.value) == [0, 19, 63], "yearly values not settled"
            )
        case .pricingChoice:
            try require(
                pricing.yearly && pricing.displayedYearly
                    && pricing.yearlyPrices.map(\.value) == [0, 19, 63],
                "source yearly choice state changed")
        case .pricingHover:
            try require(
                pricing.hoverOffset(for: 1) < 0 && pricing.isAnimating, "source hover did not move")
        case .checkoutCart:
            try require(
                checkout.step == .cart && checkout.items.count == 2 && checkout.subtotal == 1200,
                "source cart changed")
        case .checkoutPromo:
            try require(
                checkout.step == .cart && checkout.promo?.code == "SAVE10"
                    && checkout.discount == 120 && !checkout.checking, "local valid promo missing")
        case .checkoutDetails:
            try require(
                checkout.step == .details && checkout.displayedStep == .details
                    && checkout.details.name == "Alex Lee", "prefilled source details missing")
        case .checkoutEmailError:
            try require(
                checkout.step == .details && checkout.emailError, "email validation missing")
        case .checkoutPayment:
            try require(
                checkout.step == .payment && checkout.displayedStep == .payment && !checkout.paying,
                "payment form not settled")
        case .checkoutPending:
            try require(
                checkout.paying && ports.checkout.providerDeadline.map { $0 > pose.time } == true,
                "local payment not pending")
        case .checkoutDeclined:
            try require(
                checkout.step == .payment && !checkout.paying
                    && checkout.paymentFailure == "Your card was declined. Try another card.",
                "source declined message missing")
        case .checkoutError:
            try require(
                checkout.step == .payment && checkout.paymentErrors.count == 3 && !checkout.paying,
                "payment field validation missing")
        case .checkoutSuccess:
            try require(
                checkout.step == .done && checkout.displayedStep == .done && !checkout.paying
                    && checkout.confettiBegan != nil, "local success/confetti missing")
        case .profilePosts:
            try require(
                profile.navigation.selectedID == "posts" && !profile.on && profile.count == 12849,
                "source posts/follow count changed")
        case .profileMessage:
            try require(
                profile.navigation.selectedID == "posts" && !profile.on && profile.count == 12849,
                "message action mutated source profile")
        case .profileProjects:
            try require(
                profile.navigation.selectedID == "projects"
                    && profile.mountedPanelIDs.contains("projects"), "project badges panel missing")
        case .profileFollowMid:
            try require(
                profile.on && profile.count == 12850 && profile.isAnimating,
                "follow roller midpoint missing")
        case .profileFollow:
            try require(
                profile.on && profile.count == 12850 && !profile.isAnimating,
                "follow state not settled")
        case .checklistDefault:
            try require(
                checklist.done == ["workspace", "invite"] && checklist.percentage == 40,
                "default checked fixture changed")
        case .checklistNear:
            try require(
                checklist.completedCount == 4 && checklist.percentage == 80 && !checklist.all,
                "near-completion state missing")
        case .checklistMid:
            try require(
                checklist.all && checklist.percentage == 100 && checklist.isAnimating
                    && checklist.statusOpacity > 0 && checklist.statusOpacity < 1,
                "completion ring/status midpoint missing")
        case .checklistComplete:
            try require(
                checklist.all && checklist.percentage == 100 && !checklist.isAnimating
                    && checklist.displayedStatus == "All done. Nice work! 🎉",
                "completion state not settled")
        }
    }
    private static func pageEvidence(
        _ pose: PagePose, state: UILibraryState, file: String, theme: String, width: Double,
        height: Double, scroll: Double, card: Rect, body: Rect, list: DisplayList, pixelWidth: Int,
        pixelHeight: Int, actions: [PageAction], effects: [String]
    ) -> PageEvidence {
        let p = state.pagePorts, c = p.checkout.checkout, profile = p.profile.model,
            checklist = p.checklist.model, pricing = p.pricing.table
        let states = [
            "billing": pricing.yearly ? "yearly" : "monthly",
            "displayedBilling": pricing.displayedYearly ? "yearly" : "monthly",
            "checkoutStep": String(describing: c.step),
            "checkoutDisplayedStep": String(describing: c.displayedStep),
            "promo": c.promo?.code ?? "", "paymentFailure": c.paymentFailure ?? "",
            "paymentErrors": c.paymentErrors.keys.sorted().joined(separator: ","),
            "brand": c.brand ?? "", "profileTab": profile.navigation.selectedID ?? "",
            "followers": profile.countText, "checklistDone": checklist.done.joined(separator: ","),
            "checklistStatus": checklist.displayedStatus,
        ]
        let numbers = [
            "billingOpacity": pricing.billingOpacity, "billingY": pricing.billingY,
            "hoverY": pricing.hoverOffset(for: 1), "subtotal": c.subtotal, "discount": c.discount,
            "tax": c.tax, "total": c.total, "followers": profile.count,
            "checklistRing": checklist.ringProgress, "checklistScale": checklist.ringScale,
            "checklistStatusOpacity": checklist.statusOpacity,
            "checklistPercent": Double(checklist.percentage),
        ]
        let flags = [
            "pricingAnimating": pricing.isAnimating, "checkoutAnimating": c.isAnimating,
            "paying": c.paying, "emailError": c.emailError, "following": profile.on,
            "profileAnimating": profile.isAnimating, "checklistAll": checklist.all,
            "checklistAnimating": checklist.isAnimating, "nativeEditorsUsed": false,
            "localToastRendered": list.hits.contains { $0.value.hasPrefix("pages.toast.close.") },
        ]
        var deadlines: [String: Double] = [:]
        deadlines["pageVisual"] = p.nextDeadline
        deadlines["provider"] = p.providerDeadline
        deadlines["checkoutConfettiBegan"] = c.confettiBegan
        return PageEvidence(
            file: file, pose: pose.rawValue, theme: theme, targetCard: pose.card,
            frame: pose.frames, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
            commands: list.commands.count, hits: list.hits.count, width: width, height: height,
            time: pose.time, scroll: scroll, card: card, body: body, sharedHeights: p.heights,
            states: states, numbers: numbers, flags: flags, deadlines: deadlines, actions: actions,
            effects: effects,
            hitValues: list.hits.filter { $0.value.hasPrefix("pages.") }.map(\.value),
            finiteCommands: true, balancedClips: true, targetCardFullyVisible: true,
            sharedHeightSnapshotVerified: true)
    }
    private static func withPageHeights<T>(
        state: UILibraryState, at now: Double, perform: () throws -> T
    ) rethrows -> T {
        try UILibrary.withTagsHeight(104 + state.tagsOverTime.height(at: now)) {
            try UILibrary.withUpgradeHeight(UILibrary.upgradePromptCardHeight(state: state)) {
                try UILibrary.withNavigationHeights(state: state) {
                    try UILibrary.withComponentHeights(state: state, perform: perform)
                }
            }
        }
    }
}
