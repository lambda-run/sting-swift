import StingRender
import Foundation
import OneShotUI

/// Authored fake API data from pinned FormsSection. Production apps instead
/// consume UIAsyncOptions effects and complete generations with their provider.
public struct UILibraryAsyncOptionsState: Sendable {
    public enum Owner: String, Sendable, CaseIterable { case city, product, reviewers }
    public static let cityNames = [
        "Amsterdam", "Athens", "Auckland", "Austin", "Bangkok", "Barcelona", "Basel", "Berlin",
        "Bern", "Bogotá", "Boston", "Brussels", "Budapest", "Buenos Aires", "Cairo", "Cape Town",
        "Chicago", "Copenhagen", "Dublin", "Edinburgh", "Geneva", "Hamburg", "Helsinki",
        "Hong Kong", "Istanbul", "Lisbon", "London", "Los Angeles", "Lyon", "Madrid", "Melbourne",
        "Mexico City", "Milan", "Montréal", "Mumbai", "Munich", "Nairobi", "New York", "Oslo",
        "Paris", "Prague", "Reykjavík", "Rome", "San Francisco", "São Paulo", "Seoul", "Singapore",
        "Stockholm", "Sydney", "Tokyo", "Toronto", "Vancouver", "Vienna", "Warsaw", "Zürich",
    ]
    public static let cities = cityNames.map {
        UIChoice(title: $0, value: slug($0), group: String($0.prefix(1)))
    }
    public static let products: [UIChoice] = (0..<10_000).map { index in
        let kinds = [
            "Desk lamp", "Notebook", "Monitor arm", "Keyboard", "Headphones", "Chair mat",
            "Cable tray", "Webcam",
        ]
        return UIChoice(
            title: "\(kinds[index%8]) · SKU \(10001+index)", value: "sku-\(10001+index)")
    }
    public static let people: [UIChoice] = [
        ("Ada Lovelace", "Engineering"), ("Alan Turing", "Engineering"),
        ("Grace Hopper", "Engineering"), ("Linus Torvalds", "Engineering"),
        ("Margaret Hamilton", "Engineering"), ("Dieter Rams", "Design"), ("Susan Kare", "Design"),
        ("Paula Scher", "Design"), ("Massimo Vignelli", "Design"),
        ("Katherine Johnson", "Research"), ("Marie Curie", "Research"),
        ("Rosalind Franklin", "Research"), ("Richard Feynman", "Research"),
        ("Mary Barra", "Operations"), ("Satya Nadella", "Operations"),
        ("Indra Nooyi", "Operations"),
    ].map { UIChoice(title: $0.0, value: slug($0.0), group: $0.1) }
    /// JS /\W+/g is ASCII-word based, including its authored accented slugs.
    private static func slug(_ text: String) -> String {
        text.lowercased().replacingOccurrences(
            of: "[^a-z0-9_]+", with: "-", options: .regularExpression)
    }
    public var city = UIAsyncOptions(creatable: true, minChars: 1)
    public var product = UIAsyncOptions(options: Self.products, hasLoader: false)
    public var reviewers = UIAsyncOptions(
        mode: .multiple, defaultOptions: Array(Self.people.prefix(6)),
        value: ["grace-hopper", "dieter-rams"], controlled: true, creatable: true)
    public private(set) var cityLayout = UIAsyncOptionsLayout(),
        productLayout = UIAsyncOptionsLayout(), reviewerLayout = UIAsyncOptionsLayout()
    public private(set) var failCity = false, failReviewers = false, sent = 0, aborted = 0,
        lastTime = 0.0, metricRevision = 0
    public private(set) var popupOwner: Owner?
    public private(set) var comboHeight = 260.0, multipleHeight = 270.0
    public private(set) var comboDescription: [String] = [], multipleDescription: [String] = [],
        cityDescription: [String] = [], productDescription: [String] = [],
        reviewerDescription: [String] = [], valueLines: [String] = []
    private var citySwitch = ControlSpring(0, style: .init(response: 0.4, damping: 0.8)),
        reviewerSwitch = ControlSpring(0, style: .init(response: 0.4, damping: 0.8)),
        citySwitchAt: Double?, reviewerSwitchAt: Double?, comboVisible = false,
        multipleVisible = false, reducedMotion = false
    public var cityFailPosition: Double { citySwitch.value }
    public var reviewerFailPosition: Double { reviewerSwitch.value }
    private var preparedWidth = -1.0, preparedViewport = -1.0, coarse = false,
        seed: UInt64 = 0x13579BDF
    private var comboGeometry: ComboGeometry?, multipleGeometry: MultipleGeometry?,
        jobs: [Owner: Job] = [:]
    private struct Job: Sendable {
        let request: UIAsyncOptions.Request
        let deadline: Double
    }
    public struct ComboGeometry: Sendable {
        public let cityLabel, cityField, cityHelp, fail, counters, productLabel, productField,
            productHelp: Rect
        public let height: Double
    }
    public struct MultipleGeometry: Sendable {
        public let label, field, help, fail, value: Rect
        public let height: Double
    }
    public init() {}
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public func model(_ owner: Owner) -> UIAsyncOptions {
        switch owner {
        case .city: city
        case .product: product
        case .reviewers: reviewers
        }
    }
    public func fieldLayout(_ owner: Owner) -> UIAsyncOptionsLayout {
        switch owner {
        case .city: cityLayout
        case .product: productLayout
        case .reviewers: reviewerLayout
        }
    }
    private mutating func edit<T>(_ owner: Owner, _ body: (inout UIAsyncOptions) -> T) -> T {
        switch owner {
        case .city: body(&city)
        case .product: body(&product)
        case .reviewers: body(&reviewers)
        }
    }
    public var isAnimating: Bool {
        city.isAnimating || product.isAnimating || reviewers.isAnimating || cityLayout.isAnimating
            || productLayout.isAnimating || reviewerLayout.isAnimating || citySwitchAt != nil
            || reviewerSwitchAt != nil
    }
    public var nextDeadline: Double? {
        ([city.nextDeadline, reviewers.nextDeadline].compactMap { $0 } + jobs.values.map(\.deadline))
            .filter { $0 >= lastTime }.min()
    }
    public var valueJSON: String {
        "["
            + reviewers.selection.map { value in
                let data = try? JSONEncoder().encode(value)
                return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
            }.joined(separator: ",") + "]"
    }
    /// Seeded latency is sampled once per issued source fake API call, within
    /// its exact authored ranges. No random work happens while drawing.
    private mutating func latency(_ owner: Owner) -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let f = Double(seed >> 11) / Double(UInt64(1) << 53)
        return owner == .city ? 0.45 + f * 0.4 : 0.35 + f * 0.35
    }
    private mutating func consume(_ owner: Owner, at now: Double) {
        let effects = edit(owner) { $0.takeEffects() }
        for effect in effects {
            switch effect {
            case .load(let request):
                if owner == .city { sent += 1 }
                jobs[owner] = Job(request: request, deadline: now + latency(owner))
            case .cancel(let generation):
                if owner == .city { aborted += 1 }
                if jobs[owner]?.request.generation == generation { jobs[owner] = nil }
            case .selectionChanged(let values):
                if owner == .reviewers { reviewers.synchronizeSelection(values, at: now) }
            default: break
            }
        }
    }
    public mutating func focus(_ owner: Owner, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        for other in Owner.allCases where other != owner {
            edit(other) { $0.blur(at: now) }
            consume(other, at: now)
        }
        edit(owner) { $0.focus(at: now) }
        popupOwner = model(owner).open ? owner : nil
        consume(owner, at: now)
    }
    public mutating func input(
        _ text: String, owner: Owner, isComposing: Bool = false, at now: Double
    ) {
        guard accepts(now) else { return }
        if popupOwner != owner { focus(owner, at: now) }
        lastTime = now
        edit(owner) { $0.input(text, isComposing: isComposing, at: now) }
        consume(owner, at: now)
        popupOwner = model(owner).open ? owner : nil
    }
    public mutating func blur(_ owner: Owner, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        edit(owner) { $0.blur(at: now) }
        consume(owner, at: now)
        if popupOwner == owner { popupOwner = nil }
    }
    public mutating func dismiss(at now: Double) {
        guard accepts(now) else { return }
        for owner in Owner.allCases { blur(owner, at: now) }
    }
    @discardableResult public mutating func pick(_ index: Int, owner: Owner, at now: Double) -> Bool
    {
        guard accepts(now) else { return false }
        lastTime = now
        let result = edit(owner) { $0.pick(index, at: now) }
        consume(owner, at: now)
        if !model(owner).open, popupOwner == owner { popupOwner = nil }
        return result
    }
    public mutating func remove(_ value: String, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        reviewers.remove(value, at: now)
        consume(.reviewers, at: now)
    }
    public mutating func retry(_ owner: Owner, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        edit(owner) { $0.retry(at: now) }
        consume(owner, at: now)
        popupOwner = model(owner).open ? owner : nil
    }
    public mutating func toggleFail(_ owner: Owner, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        if owner == .city {
            failCity.toggle()
            citySwitch.retarget(
                failCity ? 1 : 0, at: now, reducedMotion: !comboVisible || reducedMotion)
            citySwitchAt = comboVisible && !reducedMotion ? now : nil
        } else if owner == .reviewers {
            failReviewers.toggle()
            reviewerSwitch.retarget(
                failReviewers ? 1 : 0, at: now, reducedMotion: !multipleVisible || reducedMotion)
            reviewerSwitchAt = multipleVisible && !reducedMotion ? now : nil
        }
    }
    @discardableResult public mutating func key(
        _ key: UIAsyncOptions.Key, owner: Owner, at now: Double, isComposing: Bool = false
    ) -> Bool {
        guard accepts(now) else { return false }
        lastTime = now
        let result = edit(owner) { $0.key(key, at: now, isComposing: isComposing) }
        consume(owner, at: now)
        popupOwner = model(owner).open ? owner : nil
        return result
    }
    public mutating func hover(_ index: Int, owner: Owner) { edit(owner) { $0.hover(index) } }
    @discardableResult public mutating func scroll(by delta: Double, owner: Owner) -> Bool {
        edit(owner) { $0.scroll(by: delta) }
    }
    public mutating func advance(
        at now: Double, comboVisible: Bool, multipleVisible: Bool, reducedMotion: Bool
    ) {
        guard accepts(now) else { return }
        lastTime = now
        self.comboVisible = comboVisible
        self.multipleVisible = multipleVisible
        self.reducedMotion = reducedMotion
        if !comboVisible || reducedMotion || citySwitchAt.map({ now - $0 >= 0.4 }) == true {
            citySwitch.retarget(failCity ? 1 : 0, at: now, reducedMotion: true)
            citySwitchAt = nil
        } else {
            citySwitch.advance(to: now)
        }
        if !multipleVisible || reducedMotion || reviewerSwitchAt.map({ now - $0 >= 0.4 }) == true {
            reviewerSwitch.retarget(failReviewers ? 1 : 0, at: now, reducedMotion: true)
            reviewerSwitchAt = nil
        } else {
            reviewerSwitch.advance(to: now)
        }
        for owner in Owner.allCases {
            edit(owner) {
                $0.advance(
                    at: now, visible: owner == .reviewers ? multipleVisible : comboVisible,
                    reducedMotion: reducedMotion)
            }
            consume(owner, at: now)
        }
        for owner in Owner.allCases {
            guard let job = jobs[owner], job.deadline <= now else { continue }
            jobs[owner] = nil
            let query = job.request.query.lowercased()
            let failed = owner == .city ? failCity : failReviewers,
                items = (owner == .city ? Self.cities : Self.people).filter {
                    query.isEmpty || $0.title.lowercased().contains(query)
                }
            _ = edit(owner) {
                $0.complete(
                    job.request,
                    result: failed ? .failure(.init("Network error")) : .success(items), at: now)
            }
            consume(owner, at: now)
        }
        cityLayout.advance(at: now, visible: comboVisible, reducedMotion: reducedMotion)
        productLayout.advance(at: now, visible: comboVisible, reducedMotion: reducedMotion)
        reviewerLayout.advance(at: now, visible: multipleVisible, reducedMotion: reducedMotion)
    }
    public mutating func prepare(
        width: Double, viewportWidth: Double, viewportHeight: Double = 800, coarse: Bool = false,
        at now: Double, comboVisible: Bool, multipleVisible: Bool, reducedMotion: Bool
    ) {
        guard [width, viewportWidth, viewportHeight].allSatisfy(\.isFinite), width >= 0,
            viewportWidth >= 0, viewportHeight >= 0, accepts(now)
        else { return }
        advance(
            at: now, comboVisible: comboVisible, multipleVisible: multipleVisible,
            reducedMotion: reducedMotion)
        let wide = viewportWidth >= 768, column = wide ? max(0, (width - 16) / 2) : width,
            valueWidth = wide ? min(width, max(200, (width - 16) * 0.375)) : width,
            left = wide ? max(0, width - valueWidth - 16) : width
        cityLayout.prepare(
            city, width: column, coarse: coarse, at: now, visible: comboVisible,
            reducedMotion: reducedMotion)
        productLayout.prepare(
            product, width: column, coarse: coarse, at: now, visible: comboVisible,
            reducedMotion: reducedMotion)
        reviewerLayout.prepare(
            reviewers, width: left, coarse: coarse, at: now, visible: multipleVisible,
            reducedMotion: reducedMotion)
        for owner in Owner.allCases {
            edit(owner) { model in
                let fieldWidth = owner == .reviewers ? left : column
                model.prepare(
                    viewportHeight: UIAsyncOptionsDrawing.listViewportHeight(
                        model, viewportHeight: viewportHeight), coarse: coarse, width: fieldWidth)
                model.prepare(
                    viewportHeight: UIAsyncOptionsDrawing.listViewportHeight(
                        model, viewportHeight: viewportHeight), coarse: coarse, width: fieldWidth)
            }
        }
        if preparedWidth != width || preparedViewport != viewportWidth || self.coarse != coarse {
            preparedWidth = width
            preparedViewport = viewportWidth
            self.coarse = coarse
            comboDescription = lines(
                "Debounced loader with abort, loading and error states, retry, create, groups; plus a virtualised 10,000-option list",
                width: width, size: 11)
            multipleDescription = lines(
                "loadOptions like the async combobox: debounced, aborted when superseded, loading, error with retry, groups, create. Picks stay labelled across searches",
                width: width, size: 11)
            cityDescription = lines(
                "Fake API, 450–850 ms. Type fast: stale requests are aborted.", width: column,
                size: 12)
            productDescription = lines(
                "10,000 options, only the visible rows are rendered", width: column, size: 12)
            reviewerDescription = lines(
                "Fake API, 350–700 ms, grouped by team. Type a name, or create someone new.",
                width: left, size: 12)
            metricRevision += 1
        }
        let comboTop = 44 + Double(comboDescription.count) * 16 + 16,
            multiTop = 44 + Double(multipleDescription.count) * 16 + 16,
            failHeight = coarse ? 40.0 : 32.0
        let cityHelpY = comboTop + 22 + cityLayout.fieldHeight + 6,
            cityHeight = 22 + cityLayout.fieldHeight + 6 + Double(cityDescription.count) * 18,
            failY = comboTop + cityHeight + 12, counterY = failY + failHeight + 6
        let productX = wide ? column + 16 : 0, productY = wide ? comboTop : counterY + 18 + 20,
            productHelpY = productY + 22 + productLayout.fieldHeight + 6,
            comboBottom = max(counterY + 18, productHelpY + Double(productDescription.count) * 18)
        comboGeometry = .init(
            cityLabel: Rect(0, comboTop, column, 18),
            cityField: Rect(0, comboTop + 22, column, cityLayout.fieldHeight),
            cityHelp: Rect(0, cityHelpY, column, Double(cityDescription.count) * 18),
            fail: Rect(0, failY, min(column, 150), failHeight),
            counters: Rect(0, counterY, column, 18),
            productLabel: Rect(productX, productY, column, 18),
            productField: Rect(productX, productY + 22, column, productLayout.fieldHeight),
            productHelp: Rect(
                productX, productHelpY, column, Double(productDescription.count) * 18),
            height: comboBottom + 20)
        let valueJSON = self.valueJSON
        if valueLines.joined() != valueJSON || multipleGeometry?.value.width != valueWidth {
            valueLines = lines(valueJSON, width: max(1, valueWidth - 24), size: 12, mono: true)
        }
        let helpY = multiTop + 22 + reviewerLayout.fieldHeight + 6,
            multipleFailY = helpY + Double(reviewerDescription.count) * 18 + 12,
            valueY = wide ? multiTop : multipleFailY + failHeight + 16,
            valueHeight = 44 + Double(valueLines.count) * 18,
            multipleBottom = max(multipleFailY + failHeight, valueY + valueHeight)
        multipleGeometry = .init(
            label: Rect(0, multiTop, left, 18),
            field: Rect(0, multiTop + 22, left, reviewerLayout.fieldHeight),
            help: Rect(0, helpY, left, Double(reviewerDescription.count) * 18),
            fail: Rect(0, multipleFailY, min(left, 150), failHeight),
            value: Rect(wide ? left + 16 : 0, valueY, valueWidth, valueHeight),
            height: multipleBottom + 20)
        comboHeight = comboGeometry!.height
        multipleHeight = multipleGeometry!.height
    }
    private func lines(_ text: String, width: Double, size: Double, mono: Bool = false) -> [String]
    { TextTypography.chunks(text, width: max(1, width), size: size, mono: mono).map(\.text) }
    public func comboGeometry(in rect: Rect) -> ComboGeometry? {
        guard let g = comboGeometry, rect.width == preparedWidth else { return nil }
        func r(_ a: Rect) -> Rect { Rect(rect.x + a.x, rect.y + a.y, a.width, a.height) }
        return .init(
            cityLabel: r(g.cityLabel), cityField: r(g.cityField), cityHelp: r(g.cityHelp),
            fail: r(g.fail), counters: r(g.counters), productLabel: r(g.productLabel),
            productField: r(g.productField), productHelp: r(g.productHelp), height: g.height)
    }
    public func multipleGeometry(in rect: Rect) -> MultipleGeometry? {
        guard let g = multipleGeometry, rect.width == preparedWidth else { return nil }
        func r(_ a: Rect) -> Rect { Rect(rect.x + a.x, rect.y + a.y, a.width, a.height) }
        return .init(
            label: r(g.label), field: r(g.field), help: r(g.help), fail: r(g.fail),
            value: r(g.value), height: g.height)
    }
}
