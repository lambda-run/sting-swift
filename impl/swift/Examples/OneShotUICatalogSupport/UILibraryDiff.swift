import StingRender
import OneShotUI

public extension UILibrary {
    // Exact CodeSection.tsx Diff fixture, OneShot UI 0.13.0 commit83a885a.
    static let diffBefore = """
        export const flow = createFlow({
          name: 'csv-import',
          retries: 0,
          timeout: 30,
        });

        flow.on('error', (e) => console.error(e));
        """
    static let diffAfter = """
        export const flow = createFlow({
          name: 'csv-import',
          retries: 3,
          backoff: 'exponential',
          timeout: 30,
        });

        flow.on('error', (e) => report(e, { flow: 'csv-import' }));
        """
    // Static specimen owns all syntax runs/LCS/geometry once, value copies are CoW.
    static let diffSpecimen = UIDiff(
        before: diffBefore, after: diffAfter, filename: "flow.config.ts", hunk: "createFlow",
        highlight: { lines, language in
            var lexer = SourceHighlighter(path: language.map { "example." + $0.rawValue })
            return lines.map { line in
                let runs = lexer.highlight(line)
                return line.utf16.count > 2000 ? [StyledTextRun(line, .text)] : runs
            }
        })
    static let diffSpecimenHeight = diffSpecimen.maximumHeight
    static let diffCardHeight = diffSpecimenHeight + 126

    static func diffBody(width: Double, scroll: Double = 0) -> Rect {
        let card = card(102, width: width, scroll: scroll)
        return Rect(card.x + 20, card.y + 76, max(0, card.width - 40), diffSpecimenHeight)
    }
    static func diffExample(
        in card: Rect, state: UILibraryState, presentation p: UILibraryPresentation,
        into list: inout DisplayList
    ) {
        let x = card.x + 20, width = max(0, card.width - 40)
        list.commands.append(
            .styledText(
                Rect(x, card.y + 18, width, 23),
                [StyledTextRun("Diff", .text, style: TextStyle(bold: true))], 14, false))
        list.text(
            "Review changes in unified or split view.", x, card.y + 44, width, size: 11, ink: .muted
        )
        state.diff.draw(
            id: "code.diff", in: Rect(x, card.y + 76, width, diffSpecimenHeight),
            visible: Rect(0, 0, list.width, list.height), at: p.hintTime,
            focused: state.focusedValue,
            reducedMotion: p.reduceMotion, into: &list)
        list.text(
            "Copy new version · ← / → switch or pan", x, card.y + diffSpecimenHeight + 94, width,
            size: 10, ink: .muted)
    }
}
