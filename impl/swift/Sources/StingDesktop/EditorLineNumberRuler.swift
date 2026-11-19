import AppKit
import StingRender

/// Uses the editor's laid-out fragments, numbering logical lines only once when wrapped.
@MainActor final class EditorLineNumberRuler: NSRulerView {
    weak var editor: NSTextView?
    var mode: LineNumberMode = .absolute
    override var isFlipped: Bool { true }

    init(editor: NSTextView, scroll: NSScrollView) {
        self.editor = editor
        super.init(scrollView: scroll, orientation: .verticalRuler)
        clientView = editor
        ruleThickness = 48
        wantsLayer = true
        layer?.masksToBounds = true
    }
    required init(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        // NSRulerView's default chrome is not needed for a line-number gutter.
        // Draw only inside this scroll view, never across the pane's tab/header.
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds.intersection(dirtyRect)).addClip()
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard mode != .off, let editor, let manager = editor.layoutManager,
            let container = editor.textContainer
        else { return }
        let source = editor.string as NSString
        let caret = min(editor.selectedRange().location, source.length)
        let active = source.substring(to: caret).filter { $0 == "\n" }.count
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: editor.textColor?.withAlphaComponent(0.6)
                ?? NSColor.secondaryLabelColor,
        ]
        manager.ensureLayout(for: container)
        let visible = manager.glyphRange(forBoundingRect: editor.visibleRect, in: container)
        let firstCharacter =
            visible.location < manager.numberOfGlyphs
            ? manager.characterIndexForGlyph(at: visible.location) : source.length
        var start = source.lineRange(for: NSRange(location: firstCharacter, length: 0)).location
        var row = source.substring(to: start).filter { $0 == "\n" }.count
        let end = NSMaxRange(manager.characterRange(forGlyphRange: visible, actualGlyphRange: nil))
        while start <= min(end, source.length) {
            let fragment: NSRect
            if start == source.length {
                fragment = manager.extraLineFragmentRect
            } else {
                fragment = manager.lineFragmentRect(
                    forGlyphAt: manager.glyphIndexForCharacter(at: start), effectiveRange: nil)
            }
            let point = convert(
                NSPoint(x: 0, y: fragment.minY + editor.textContainerOrigin.y), from: editor)
            let label = mode.label(row: row, active: active) as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(
                at: NSPoint(x: ruleThickness - size.width - 10, y: point.y),
                withAttributes: attributes)
            if start == source.length { break }
            let next = NSMaxRange(source.lineRange(for: NSRange(location: start, length: 0)))
            guard next > start else { break }
            start = next
            row += 1
        }
    }
}
