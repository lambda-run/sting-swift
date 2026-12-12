import StingRender
import Foundation
import CoreText
import OneShotUI

/// The authored citation specimen and its width-cached inline glyph layout.
public struct UILibraryCitationState: Sendable {
    public var items: [UICitation]
    public private(set) var paragraphRuns: [Run] = []
    public private(set) var sourceRows: [SourceRow] = []
    public private(set) var paragraphHeight = 0.0
    public private(set) var contentHeight = 0.0
    private var preparedWidth: Double?

    public enum Content: Sendable {
        case text(String)
        case citation(Int)
    }
    public struct Run: Sendable {
        public let bounds: Rect
        public let content: Content
    }
    public struct SourceRow: Sendable {
        public let bounds: Rect
        public let lines: [String]
    }
    public static let sources: [UICitationSource] = [
        .init(
            title: "Product analytics", url: "https://analytics.example.com/funnel",
            snippet: "Last 30 days, 4,210 sessions."),
        .init(
            title: "UX research report", url: "https://notes.example.com/research",
            snippet: "October study, 18 participants."),
        .init(
            title: "Retention cohorts", url: "https://analytics.example.com/cohorts",
            snippet: "Q3 cohorts, invited vs solo workspaces."),
    ]
    private static let fragments: [Content] = [
        .text("Most users finish onboarding in under 3 minutes"), .citation(0),
        .text(", though mobile is 40% slower"), .citation(1),
        .text(". Teams that invite a colleague on day one keep using the product twice as often"),
        .citation(2),
        .text(", so the invite step stays in the flow."),
    ]
    public static let paragraphLabel =
        "Most users finish onboarding in under 3 minutes, source 1, though mobile is 40% slower, source 2. Teams that invite a colleague on day one keep using the product twice as often, source 3, so the invite step stays in the flow."

    public init() {
        items = Self.sources.enumerated().map {
            UICitation(number: $0.offset + 1, source: $0.element)
        }
    }

    public mutating func prepare(width: Double, viewportWidth: Double) {
        for index in items.indices { items[index].preparePreview(viewportWidth: viewportWidth) }
        guard width.isFinite, width > 0, preparedWidth != width else { return }
        preparedWidth = width
        let attributed = NSMutableAttributedString()
        var markers: [(offset: Int, index: Int)] = []
        for fragment in Self.fragments {
            switch fragment {
            case .text(let text):
                attributed.append(TextTypography.attributed([StyledTextRun(text, .text)], size: 13))
            case .citation(let index):
                let metrics = UnsafeMutablePointer<CGFloat>.allocate(capacity: 1)
                metrics.initialize(to: CGFloat(items[index].triggerWidth + 4))
                var callbacks = CTRunDelegateCallbacks(
                    version: kCTRunDelegateVersion1,
                    dealloc: { pointer in
                        let metrics = pointer.assumingMemoryBound(to: CGFloat.self)
                        metrics.deinitialize(count: 1)
                        metrics.deallocate()
                    },
                    getAscent: { _ in 16 },
                    getDescent: { _ in 0 },
                    getWidth: { pointer in pointer.assumingMemoryBound(to: CGFloat.self).pointee }
                )
                guard let delegate = CTRunDelegateCreate(&callbacks, metrics) else {
                    metrics.deinitialize(count: 1)
                    metrics.deallocate()
                    continue
                }
                markers.append((attributed.length, index))
                attributed.append(
                    NSAttributedString(
                        string: "\u{fffc}",
                        attributes: [
                            NSAttributedString.Key(kCTRunDelegateAttributeName as String): delegate,
                            NSAttributedString.Key(kCTFontAttributeName as String):
                                TextTypography.font(size: 13),
                        ]))
            }
        }
        let source = attributed.string as NSString
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        var runs: [Run] = [], offset = 0, y = 0.0
        while offset < source.length {
            let suggested = CTTypesetterSuggestLineBreak(typesetter, offset, width)
            let count =
                suggested > 0
                ? suggested : source.rangeOfComposedCharacterSequence(at: offset).length
            let end = min(source.length, offset + count)
            let line = CTTypesetterCreateLine(
                typesetter, CFRange(location: offset, length: end - offset))
            func x(_ index: Int) -> Double { CTLineGetOffsetForStringIndex(line, index, nil) }
            func textRun(from start: Int, to finish: Int) {
                guard finish > start else { return }
                let text = source.substring(with: NSRange(location: start, length: finish - start))
                runs.append(
                    Run(
                        bounds: Rect(x(start), y, max(0, x(finish) - x(start)) + 1, 21),
                        content: .text(text)))
            }
            var cursor = offset
            for marker in markers where marker.offset >= offset && marker.offset < end {
                textRun(from: cursor, to: marker.offset)
                runs.append(
                    Run(
                        bounds: Rect(
                            x(marker.offset) + 2, y + 2, items[marker.index].triggerWidth, 16),
                        content: .citation(marker.index)))
                cursor = marker.offset + 1
            }
            textRun(from: cursor, to: end)
            y += 24
            offset = end
        }
        paragraphRuns = runs
        paragraphHeight = y
        y += 16
        sourceRows = items.map { citation in
            let text = citation.source.title + " · " + citation.source.domainLabel
            let lines = TextTypography.chunks(
                text, width: max(1, width - 18), size: 12, mono: false
            ).map(\.text)
            let height = Double(lines.count) * 18
            let row = SourceRow(bounds: Rect(0, y, width, height), lines: lines)
            y += height + 4
            return row
        }
        contentHeight = max(0, y - 4)
    }

    public func anchor(_ index: Int, in body: Rect) -> Rect? {
        guard
            let run = paragraphRuns.first(where: {
                if case .citation(let item) = $0.content { return item == index }
                return false
            })
        else { return nil }
        return Rect(
            body.x + run.bounds.x, body.y + run.bounds.y, run.bounds.width, run.bounds.height)
    }

    public static func height(width: Double) -> Double {
        var state = Self()
        state.prepare(width: width, viewportWidth: width)
        return state.contentHeight
    }

    public func drawParagraph(
        in body: Rect, focused: String?, hovered: String?, into list: inout DisplayList
    ) {
        let paragraph = Rect(body.x, body.y, body.width, paragraphHeight)
        list.hits.append(
            HitRegion(
                paragraph, .choose, "citation.paragraph",
                accessibility: .init(label: Self.paragraphLabel, role: .staticText)))
        for run in paragraphRuns {
            let rect = Rect(
                body.x + run.bounds.x, body.y + run.bounds.y, run.bounds.width, run.bounds.height)
            switch run.content {
            case .text(let text): list.text(text, rect.x, rect.y, rect.width, size: 13)
            case .citation(let index):
                let id = "citation.\(index)"
                items[index].drawTrigger(
                    id: id, in: rect, focused: focused == id, hovered: hovered == id, into: &list)
            }
        }
        list.commands.append(
            .line(
                body.x, body.y + paragraphHeight + 8, body.x + body.width,
                body.y + paragraphHeight + 8, 0.5, .line))
        for (index, row) in sourceRows.enumerated() {
            let rect = Rect(
                body.x + row.bounds.x, body.y + row.bounds.y, row.bounds.width, row.bounds.height)
            list.text(items[index].numberLabel, rect.x, rect.y, 14, size: 12, ink: .muted)
            for (line, text) in row.lines.enumerated() {
                list.text(
                    text, rect.x + 18, rect.y + Double(line) * 18, max(0, rect.width - 18),
                    size: 12, ink: .muted)
            }
            list.hits.append(
                HitRegion(
                    rect, .choose, "citation.source.\(index)",
                    accessibility: .init(
                        label: items[index].triggerLabel + ". "
                            + items[index].source.domainLabel,
                        role: .staticText)))
        }
    }
}

public extension UILibrary {
    static func citationsBody(width: Double, scroll: Double = 0) -> Rect {
        let frame = card(101, width: width, scroll: scroll)
        return Rect(frame.x + 20, frame.y + 76, max(0, frame.width - 40), max(0, frame.height - 96))
    }

    static func citationsExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Citations", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Hover or click a number to inspect its source.", x, card.y + 44, width, size: 11,
            ink: .muted)
        state.citations.drawParagraph(
            in: Rect(x, card.y + 76, width, max(0, card.height - 96)),
            focused: state.focusedValue, hovered: state.hoveredValue, into: &list)
    }
}
