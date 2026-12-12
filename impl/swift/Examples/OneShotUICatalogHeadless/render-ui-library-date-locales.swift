import Foundation
import CoreText
import Metal
import ImageIO
import UniformTypeIdentifiers
import OneShotUI
import OneShotUIMetal
import StingRender

extension HeadlessCatalogRenderer {
    private struct LocaleRenderFailure: Error { let message: String }
    /// Real shared fields, rendered to private textures. No AppKit text clients,
    /// windows, application activation, desktop capture or OS input.
    @MainActor static func renderDateLocales(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let seed = UICalendarDate(year: 2026, month: 11, day: 8)!
        let locales = [
            ("en_US", "US · month/day/year"), ("ja_JP", "Japan · year/month/day"),
            ("de_DE", "Germany · day.month.year"), ("ar_EG", "Arabic · decimal digits"),
        ]
        var records: [[String: Any]] = []
        for theme in [ColorTheme.sting, .light, .glass] {
            var appearance = Appearance()
            appearance.selectTheme(theme)
            let palette = appearance
            let renderer = try MetalRenderer(
                device: device, resolveInk: { palette.resolve($0, reduceTransparency: false) })
            for width in [390.0, 900] {
                for pose in ["filled", "draft", "invalid"] {
                    let height = 750.0
                    var list = DisplayList(width: width, height: height)
                    list.fill(Rect(0, 0, width, height), .background)
                    list.text("Localized Gregorian fields", 24, 24, width - 48, size: 20)
                    list.text(
                        "Shared native fields · " + pose, 24, 54, width - 48, size: 12, ink: .muted)
                    for (index, entry) in locales.enumerated() {
                        let presentation = UIDateSegmentsPresentation(localeIdentifier: entry.0)
                        var field = UITypedDateField(
                            value: seed, seed: seed, presentation: presentation)
                        field.advance(at: 0, visible: true, reducedMotion: false)
                        if pose == "draft" {
                            _ = field.edit(at: 1) { $0.reconcile("0", in: $0.shown[0], at: 1) }
                        }
                        if pose == "invalid" {
                            _ = field.edit(at: 1) { $0.paste("not a date", at: 1) }
                            field.advance(at: 1.06, visible: true, reducedMotion: false)
                        }
                        field.prepare(width: width - 48)
                        let y = 102 + Double(index) * 145, rect = Rect(24, y + 24, width - 48, 36)
                        list.text(entry.1, 24, y, width - 48, size: 13)
                        field.segments.draw(
                            id: "date.locale." + entry.0, label: entry.1, in: rect, into: &list)
                        guard let geometry = field.segments.geometry(in: rect),
                            field.segments.nativeEditors(id: "date", in: rect).allSatisfy({
                                editor in
                                editor.frame.width > 0
                                    && editor.selection.length == editor.text.utf16.count
                                    && editor.frame.x >= geometry.content.x - 0.01
                                    && editor.frame.x + editor.frame.width <= geometry.content.x
                                        + geometry.content.width + 0.01
                            })
                        else {
                            throw LocaleRenderFailure(message: "Invalid locale editor geometry")
                        }
                        var time = UITypedTimeField(
                            value: "21:05", seed: seed, hourCycle: 12, presentation: presentation)
                        if pose == "draft" {
                            _ = time.edit(at: 1) {
                                $0.reconcile(
                                    String(presentation.dayPeriods[1].prefix(1)), in: .dayPeriod,
                                    at: 1)
                            }
                        }
                        time.prepare(width: width - 48)
                        let timeRect = Rect(24, y + 68, width - 48, 36)
                        time.segments.draw(
                            id: "time.locale." + entry.0, label: "Time", in: timeRect, into: &list)
                        guard
                            let period = time.segments.nativeEditors(id: "time", in: timeRect)
                                .first(where: { $0.segment == .dayPeriod })
                        else { throw LocaleRenderFailure(message: "Missing day-period editor") }
                        let periodWidth = CTLineGetTypographicBounds(
                            CTLineCreateWithAttributedString(
                                TextTypography.attributed(
                                    [StyledTextRun(period.text, .text)], size: period.fontSize)),
                            nil, nil, nil)
                        guard periodWidth + 4 <= period.frame.width + 0.01,
                            time.serializedValue == "21:05"
                        else {
                            throw LocaleRenderFailure(
                                message: "Localized day-period geometry or canonical value")
                        }
                        if pose == "filled", field.serializedValue != "2026-11-08" {
                            throw LocaleRenderFailure(
                                message: "Localized value changed ISO serialization")
                        }
                        if pose == "invalid", !field.segments.isAnimating {
                            throw LocaleRenderFailure(message: "Invalid feedback missing")
                        }
                    }
                    list.text(
                        "Date storage: 2026-11-08 · time storage: 21:05", 24, 700, width - 48,
                        size: 12, ink: .muted)
                    guard UIDrawingLayer.inspect(list.commands) != nil else {
                        throw LocaleRenderFailure(message: "Nonfinite locale commands")
                    }
                    renderer.commands = list.commands
                    let image = try renderer.image(
                        size: CGSize(width: width, height: height), scale: 1)
                    let name = "date-locales-\(pose)-\(theme.rawValue)-\(Int(width)).png"
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            output.appendingPathComponent(name) as CFURL,
                            UTType.png.identifier as CFString, 1, nil)
                    else { throw LocaleRenderFailure(message: "PNG destination") }
                    CGImageDestinationAddImage(destination, image, nil)
                    guard CGImageDestinationFinalize(destination) else {
                        throw LocaleRenderFailure(message: "PNG export")
                    }
                    records.append([
                        "file": name, "theme": theme.rawValue, "width": width, "height": height,
                        "pose": pose, "commands": list.commands.count, "hits": list.hits.count,
                        "desktopExecution": false,
                    ])
                }
            }
        }
        let proof: [String: Any] = [
            "status": "passed", "count": records.count, "outputs": records,
            "desktopExecution": false, "nativeIMERuntimeVerified": false,
        ]
        try JSONSerialization.data(withJSONObject: proof, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("proof.json"))
        print("Exported18 numeric-date locale frames without desktop interaction.")
    }
}
