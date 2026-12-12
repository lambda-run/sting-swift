import Foundation
import Testing
@testable import OneShotUI
import StingRender
import OneShotUICatalogSupport

struct GeographyFixtureTests {
    @Test func exactCountryNameSeededDataMatchesPinnedMulberryFixtures() {
        let data = UILibraryGeographyFixture.mapData()
        #expect(data.count == 107 && UIGeographyData.world.countries.count - data.count == 68)
        #expect(data["United States of America"] == ["users": 98, "rev": 121, "growth": 16])
        #expect(data["United Kingdom"] == ["users": 88, "rev": 110, "growth": 31])
        #expect(data["Germany"] == ["users": 84, "rev": 72, "growth": 26])
        #expect(
            data["Switzerland"] == ["users": 80, "rev": 62, "growth": 16] && data["Fiji"] == nil)
        #expect(
            UILibraryGeographyFixture.mapKeys.count == 35
                && UILibraryGeographyFixture.mapHubs.count == 8)
        #expect(UILibraryGeographyFixture.mapHubs[0] == .init("London", 299.8, 52.4))
        #expect(UILibraryGeographyFixture.mapNames["United States of America"] == "United States")
    }
    @Test func exactSourceMetricsRankingsAndEnGbFormatting() {
        var m = UILibraryGeographyFixture.map()
        m.prepare(width: 900)
        m.advance(at: 0, visible: true, reducedMotion: true)
        #expect(
            m.ranked.map(\.name) == [
                "United States", "United Kingdom", "Germany", "Switzerland", "France", "Canada",
                "Netherlands", "Australia",
            ])
        #expect(m.ranked[0].valueText == "127.4k")
        let changed = m.selectMetric("rev", at: 0)
        #expect(
            changed
                && m.ranked.map(\.country) == [
                    "United States of America", "United Kingdom", "France", "Sweden", "Germany",
                    "Canada", "Switzerland", "Japan",
                ])
        #expect(m.ranked[0].valueText == "€508k")
        let growth = m.selectMetric("growth", at: 0)
        #expect(
            growth
                && m.ranked.map(\.country) == [
                    "Uzbekistan", "Togo", "Brunei", "Madagascar", "Estonia", "Croatia",
                    "El Salvador", "Algeria",
                ])
        #expect(m.ranked[0].valueText.hasPrefix("+") && m.ranked[0].valueText.hasSuffix("%"))
    }
    @Test func exactSourceGlobePreservesAllHubsRoutesLatenciesAndLand() {
        let m = UILibraryGeographyFixture.globe()
        #expect(
            m.hubs.count == 10 && m.routes.count == 9 && m.height == 440
                && m.landVectors.count == 2237)
        #expect(
            m.hubs.map(\.name) == [
                "London", "Zürich", "New York", "San Francisco", "Singapore", "Sydney", "Tokyo",
                "São Paulo", "Dubai", "Lagos",
            ])
        #expect(m.routes.map(\.ms) == [72, 164, 61, 108, 93, 118, 187, 96, 131])
        #expect(
            m.routes.map(\.from) == [0, 1, 2, 0, 4, 6, 7, 9, 8]
                && m.routes.map(\.to) == [2, 4, 3, 8, 5, 3, 0, 1, 6])
        #expect(m.arcs.allSatisfy { $0.count == 49 })
    }
    @Test func measureOwnsExactHeaderCaptionAndBottomTwentyInWideAndNarrowModes() throws {
        for (width, vw, coarse) in [
            (320.0, 360.0, false), (560.0, 600.0, false), (960.0, 1000.0, false),
            (320.0, 360.0, true),
        ] {
            var map = UILibraryMapState(), globe = UILibraryGlobeState()
            map.measure(width: width, viewportWidth: vw, coarse: coarse)
            globe.measure(width: width, viewportWidth: vw, coarse: coarse)
            let mb = Rect(20, 100, width, map.height), gb = Rect(20, 100, width, globe.height),
                mc = try #require(map.contentBounds(in: mb)),
                gc = try #require(globe.contentBounds(in: gb)),
                ml = try #require(map.layout(in: mb)), gl = try #require(globe.layout(in: gb))
            #expect(
                mc.y == mb.y + 44 + Double(map.descriptionLines.count) * 16 + 16
                    && gc.y == gb.y + 44 + Double(globe.descriptionLines.count) * 16 + 16)
            #expect(
                abs(mc.y + mc.height + 20 - (mb.y + mb.height)) < 1e-8
                    && abs(gc.y + gc.height + 20 - (gb.y + gb.height)) < 1e-8)
            #expect(ml.bounds.contains(ml.map) && ml.bounds.contains(ml.rows.last!))
            #expect(gl.bounds.contains(gl.globe) && gl.bounds.contains(gl.rows.last!))
        }
    }
    @Test func repeatedMeasureAndDrawDoNotAdvanceClocksOrRebuildCaches() throws {
        var map = UILibraryMapState(), globe = UILibraryGlobeState()
        let viewport = Rect(0, 0, 1000, 1800)
        map.measure(width: 960, viewportWidth: 1000)
        globe.measure(width: 960, viewportWidth: 1000)
        let mb = Rect(20, 0, 960, map.height), gb = Rect(20, 700, 960, globe.height)
        map.prepare(in: mb, viewport: viewport, at: 0, reducedMotion: true)
        globe.prepare(in: gb, viewport: viewport, at: 0, reducedMotion: true)
        let mr = map.model.geometryRevision, gr = globe.model.geometryRevision
        for _ in 0..<10 {
            map.measure(width: 960, viewportWidth: 1000)
            globe.measure(width: 960, viewportWidth: 1000)
        }
        var a = DisplayList(width: 1000, height: 1800), b = a
        map.draw(in: mb, into: &a)
        globe.draw(in: gb, into: &a)
        map.draw(in: mb, into: &b)
        globe.draw(in: gb, into: &b)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(try encoder.encode(a) == encoder.encode(b))
        #expect(
            map.model.geometryRevision == mr && globe.model.geometryRevision == gr
                && map.model.lastTime == 0 && globe.model.lastTime == 0)
        #expect(
            a.hits.contains { $0.value == "diagrams.map.metric.users" }
                && a.hits.contains { $0.value == "diagrams.globe.auto" })
        #expect(a.hits.filter { $0.value.hasPrefix("diagrams.globe.route.") }.count == 9)
    }
    @Test func actualMapPointShowsHubTooltipAndRowsUseSourceCountryIds() throws {
        var state = UILibraryMapState()
        state.measure(width: 960, viewportWidth: 1000)
        let body = Rect(20, 0, 960, state.height)
        state.prepare(in: body, viewport: Rect(0, 0, 1000, 1000), at: 1, reducedMotion: true)
        let g = try #require(state.layout(in: body)), hub = UILibraryGeographyFixture.mapHubs[0]
        state.pointerMove(
            x: g.map.x + hub.x * g.scale, y: g.map.y + hub.y * g.scale, in: body, at: 1)
        #expect(state.model.tooltip == .hub(0))
        let chosen = state.activate("diagrams.map.row.840", at: 1, touch: true)
        #expect(chosen && state.model.spotlightCountry == "United States of America")
        state.outside(at: 1)
        #expect(state.model.spotlightCountry == nil && state.model.tooltip == nil)
    }
    @Test func globeTouchVerticalIntentLeavesPageScrollAndHorizontalIntentCapturesThenReleases()
        throws
    {
        var state = UILibraryGlobeState()
        state.measure(width: 320, viewportWidth: 360, coarse: true)
        let body = Rect(20, 0, 320, state.height)
        state.prepare(
            in: body, viewport: Rect(0, 0, 360, 1800), at: 1, reducedMotion: true, coarse: true)
        let g = try #require(state.layout(in: body)), x = g.center.x, y = g.center.y
        let pressed = state.beginDrag(x: x, y: y, in: body, at: 1, touch: true),
            vertical = state.drag(x: x + 1, y: y + 20, in: body, at: 1.1),
            verticalEffects = state.takeEffects()
        #expect(pressed && !vertical && !state.isDragging && verticalEffects.isEmpty)
        let second = state.beginDrag(x: x, y: y, in: body, at: 1.2, touch: true),
            horizontal = state.drag(x: x + 20, y: y + 1, in: body, at: 1.3),
            capture = state.takeEffects()
        #expect(second && horizontal && state.isDragging && capture.contains(.capturePointer(true)))
        state.endDrag(at: 1.4, cancelled: true)
        let release = state.takeEffects()
        #expect(!state.isDragging && release.contains(.capturePointer(false)))
    }
    @Test func stalePreparationCannotChangeLayoutOrVisibility() {
        var map = UILibraryMapState(), globe = UILibraryGlobeState()
        map.measure(width: 960, viewportWidth: 1000)
        globe.measure(width: 960, viewportWidth: 1000)
        map.prepare(
            in: Rect(20, 0, 960, map.height), viewport: Rect(0, 0, 1000, 1000), at: 5,
            reducedMotion: true)
        globe.prepare(
            in: Rect(20, 0, 960, globe.height), viewport: Rect(0, 0, 1000, 1000), at: 5,
            reducedMotion: true)
        let mh = map.height, gh = globe.height, mr = map.model.geometryRevision,
            gr = globe.model.geometryRevision
        map.prepare(
            in: Rect(20, 0, 320, 100), viewport: Rect(0, 0, 360, 100), at: 4, available: false)
        globe.prepare(
            in: Rect(20, 0, 320, 100), viewport: Rect(0, 0, 360, 100), at: .nan, available: false)
        #expect(
            map.height == mh && globe.height == gh && map.model.geometryRevision == mr
                && globe.model.geometryRevision == gr && map.model.visible && globe.model.visible)
    }
}
