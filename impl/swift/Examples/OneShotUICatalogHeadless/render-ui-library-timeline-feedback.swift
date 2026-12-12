import Foundation
import Metal
import ImageIO
import UniformTypeIdentifiers
@testable import OneShotUI
import OneShotUIMetal

extension HeadlessCatalogRenderer {
    private struct TimelineFeedbackError: Error { let message: String }
    @MainActor static func renderTimelineFeedback(to output: URL, device: MTLDevice) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let tags = [
            UITimeTag(
                "build", at: 20, end: 60, kind: "work", label: "Build",
                detail: "Compile the native components"),
            .init("review", at: 80, kind: "event", label: "Review", detail: "Inspect the result"),
        ]
        let kinds = [
            UITimeTagKind("work", "Work", "W", .accent),
            .init("event", "Events", "•", .syntaxNumber),
        ]
        var records: [[String: Any]] = []
        for theme in [UIColorTheme.sting, .light] {
            for width in [390.0, 900] {
                let renderer = try MetalRenderer(device: device, resolveInk: { theme.resolve($0) })
                for (pose, time) in [
                    ("idle", 0.0), ("start", 1.0), ("midpoint", 1.075), ("settled", 1.16),
                ] {
                    var lanes = UISwimlanes(tags: tags, kinds: kinds, start: 0, end: 100),
                        journal = UITagJournal(tags: tags, kinds: kinds)
                    var ribbon = UIStateRibbon(states: [tags[0]], kinds: kinds, start: 0, end: 100),
                        link = UITimelineLink()
                    lanes.options.axis = false
                    ribbon.options.axis = false
                    ribbon.options.legend = false
                    let laneRect = Rect(24, 88, width - 48, 100),
                        ribbonRect = Rect(24, 240, width - 48, 80),
                        journalRect = Rect(24, 366, width - 48, 110)
                    lanes.advance(in: laneRect, link: link, at: 0)
                    journal.prepare()
                    journal.advance(link: link, at: 0)
                    ribbon.prepare(width: ribbonRect.width, link: link, at: 0, visible: true)
                    if pose != "idle" {
                        link.activate("build", via: .focus)
                        lanes.advance(in: laneRect, link: link, at: 1)
                        journal.advance(link: link, at: 1)
                        ribbon.prepare(width: ribbonRect.width, link: link, at: 1, visible: true)
                        lanes.advance(in: laneRect, link: link, at: time)
                        journal.advance(link: link, at: time)
                        ribbon.prepare(width: ribbonRect.width, link: link, at: time, visible: true)
                    }
                    let alpha = journal.highlightMotion.progress(
                        for: "build", activeID: link.activeID)
                    if pose == "midpoint", !(alpha > 0 && alpha < 1) {
                        throw TimelineFeedbackError(message: "Missing transition midpoint")
                    }
                    if pose == "settled",
                        lanes.isAnimating || journal.isAnimating || ribbon.isAnimating
                    {
                        throw TimelineFeedbackError(message: "Feedback did not settle")
                    }
                    var list = DrawingList<ControlAction>(width: width, height: 500)
                    list.fill(Rect(0, 0, width, 500), .background)
                    list.text("Timeline selection · " + pose, 24, 20, width - 48, size: 18)
                    list.text("Lanes", 24, 64, width - 48, size: 12, ink: .muted)
                    lanes.draw(id: "lanes", in: laneRect, link: link, into: &list)
                    list.text("State ribbon", 24, 214, width - 48, size: 12, ink: .muted)
                    ribbon.draw(id: "ribbon", in: ribbonRect, link: link, into: &list)
                    list.text("Journal", 24, 340, width - 48, size: 12, ink: .muted)
                    journal.draw(id: "journal", in: journalRect, link: link, into: &list)
                    try validateFiniteDrawing(list)
                    renderer.commands = list.commands
                    let
                        image = try renderer.image(
                            size: CGSize(width: width, height: 500), scale: 1),
                        name = "timeline-feedback-\(pose)-\(theme.rawValue)-\(Int(width)).png"
                    guard
                        let destination = CGImageDestinationCreateWithURL(
                            output.appendingPathComponent(name) as CFURL,
                            UTType.png.identifier as CFString, 1, nil)
                    else { throw TimelineFeedbackError(message: "PNG destination") }
                    CGImageDestinationAddImage(destination, image, nil)
                    guard CGImageDestinationFinalize(destination) else {
                        throw TimelineFeedbackError(message: "PNG export")
                    }
                    records.append([
                        "file": name, "pose": pose, "theme": theme.rawValue, "width": width,
                        "alpha": alpha,
                        "animating": lanes.isAnimating || journal.isAnimating || ribbon.isAnimating,
                        "desktopExecution": false,
                    ])
                }
            }
        }
        try JSONSerialization.data(
            withJSONObject: [
                "status": "passed", "count": records.count, "outputs": records,
                "desktopExecution": false,
            ], options: [.prettyPrinted, .sortedKeys]
        ).write(to: output.appendingPathComponent("proof.json"))
        print("Exported16 timeline feedback frames without desktop interaction.")
    }
}
