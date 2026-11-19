import StingRender
import Foundation
import OneShotUI

/// Exact DiagramsSection.tsx Map/Globe examples, oneshot-ui0.13 commit83a885a.
/// All values are authored demo fixtures; no telemetry or external services.
public enum UILibraryGeographyFixture {
    public static let mapTitle = "Map",
        mapCaption =
            "Choropleth by country, hubs pulse. Hover or tap a country, or a row in the list."
    public static let globeTitle = "Globe",
        globeCaption =
            "3D dot globe with live routes between hubs. Drag to spin (sideways on touch), it keeps its momentum."
    public static let mapKeys: [String: Double] = [
        "United States of America": 98, "United Kingdom": 88, "Germany": 84, "Switzerland": 80,
        "France": 74, "Canada": 70, "Netherlands": 68, "Australia": 66, "Japan": 62, "Sweden": 58,
        "Spain": 52, "Italy": 50, "Ireland": 49, "Singapore": 47, "Brazil": 44, "India": 42,
        "South Korea": 40, "Norway": 38, "Denmark": 37, "Austria": 36, "Belgium": 35, "Poland": 33,
        "Mexico": 30, "New Zealand": 29, "Finland": 28, "Portugal": 26, "United Arab Emirates": 25,
        "Israel": 24, "China": 22, "Nigeria": 18, "South Africa": 20, "Argentina": 17,
        "Indonesia": 15, "Turkey": 16, "Chile": 14,
    ]
    public static let mapMetrics: [UIWorldMap.Metric] = [
        .init(
            "users", "Users", format: .compact(multiplier: 1300, suffix: " users"),
            short: .compact(multiplier: 1300)),
        .init("rev", "Revenue", format: .currencyCompact(multiplier: 4200, symbol: "€")),
        .init("growth", "Growth", format: .percent),
    ]
    public static let mapHubs: [UIWorldMap.Hub] = [
        .init("London", 299.8, 52.4), .init("Zürich", 312.7, 60.1), .init("New York", 186.6, 72.9),
        .init("San Francisco", 110.1, 78.5), .init("Singapore", 473, 149),
        .init("Sydney", 538.1, 217.2), .init("Tokyo", 518.6, 82.5), .init("São Paulo", 224.3, 197),
    ]
    public static let mapNames = [
        "United States of America": "United States", "United Arab Emirates": "UAE",
    ]
    public static let globeHubs: [UIGlobe.Hub] = [
        .init("London", -0.1, 51.5), .init("Zürich", 8.5, 47.4), .init("New York", -74, 40.7),
        .init("San Francisco", -122.4, 37.8), .init("Singapore", 103.8, 1.35),
        .init("Sydney", 151.2, -33.9), .init("Tokyo", 139.7, 35.7),
        .init("São Paulo", -46.6, -23.5), .init("Dubai", 55.3, 25.2), .init("Lagos", 3.4, 6.5),
    ]
    public static let globeRoutes: [UIGlobe.Route] = [
        .init(from: 0, to: 2, color: .accent, ms: 72),
        .init(from: 1, to: 4, color: .syntaxNumber, ms: 164),
        .init(from: 2, to: 3, color: .success, ms: 61),
        .init(from: 0, to: 8, color: .syntaxNumber, ms: 108),
        .init(from: 4, to: 5, color: .accent, ms: 93),
        .init(from: 6, to: 3, color: .success, ms: 118),
        .init(from: 7, to: 0, color: .accent, ms: 187),
        .init(from: 9, to: 1, color: .syntaxNumber, ms: 96),
        .init(from: 8, to: 6, color: .success, ms: 131),
    ]
    private struct Random {
        var state: UInt32
        mutating func next() -> Double {
            state &+= 0x6d2b79f5
            var t = (state ^ (state >> 15)) &* (1 | state)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
    }
    /// JS Math.imul name hash and exact Mulberry32 consumption order. Missing
    /// countries stay absent, matching the source's null metrics.
    public static func mapData(world: UIWorldMap.WorldData = UIGeographyData.world) -> [String:
        [String: Double]]
    {
        var out: [String: [String: Double]] = [:]
        for country in world.countries {
            let name = country.name,
                seed = name.unicodeScalars.reduce(UInt32(17)) { $0 &* 31 &+ UInt32($1.value) }
            var random = Random(state: seed)
            let base: Double?
            if let known = mapKeys[name] {
                base = known
            } else if random.next() < 0.55 {
                base = floor(random.next() * 12 + 0.5)
            } else {
                base = nil
            }
            if let base {
                let rev = max(1, floor(base * (0.6 + random.next() * 0.8) + 0.5)),
                    growth = floor(
                        (mapKeys[name] != nil ? 30.0 : 60.0) - base * 0.25 + random.next() * 25
                            + 0.5)
                out[name] = ["users": base, "rev": rev, "growth": growth]
            }
        }
        return out
    }
    public static func map() -> UIWorldMap {
        UIWorldMap(data: mapData(), metrics: mapMetrics, hubs: mapHubs, names: mapNames)
    }
    public static func globe() -> UIGlobe { UIGlobe(hubs: globeHubs, routes: globeRoutes) }
}
