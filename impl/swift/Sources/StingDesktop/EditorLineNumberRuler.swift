import AppKit
import OneShotUI
import StingProtocol
import StingRender

/// Uses the editor's laid-out fragments, numbering logical lines only once when wrapped.
@MainActor final class EditorLineNumberRuler: NSRulerView {
    weak var editor: NSTextView?
    var mode: LineNumberMode = .absolute
    var activeLineFrame: (() -> NSRect)?
    var activeLineColor = NSColor.clear
    var accentColor = NSColor.controlAccentColor
    var mutedColor = NSColor.secondaryLabelColor
    var dividerColor = NSColor.separatorColor
    override var isFlipped: Bool { true }

    init(editor: NSTextView, scroll: NSScrollView) {
        self.editor = editor
        super.init(scrollView: scroll, orientation: .verticalRuler)
        clientView = editor
        ruleThickness = UISourceTextMetrics.gutter(lineCount: 1, numbered: true)
        wantsLayer = true
        layer?.masksToBounds = true
    }
    required init(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSBezierPath(rect: bounds.intersection(dirtyRect)).addClip()
        if let editor, let activeLineFrame {
            let line = convert(activeLineFrame(), from: editor)
            activeLineColor.setFill()
            NSBezierPath(rect: NSRect(x: bounds.minX, y: line.minY, width: bounds.width, height: line.height)).fill()
        }
        dividerColor.setFill()
        NSBezierPath(rect: NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height)).fill()
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard mode != .off, let editor, let manager = editor.layoutManager,
            let container = editor.textContainer
        else { return }
        let source = editor.string as NSString
        let caret = min(editor.selectedRange().location, source.length)
        let active = LineNumberCapture.lineIndex(in: editor.string, utf16Offset: caret)
        let font = TextTypography.font(size: UISourceTextMetrics.fontSize, mono: true) as NSFont
        let origin = editor.textContainerOrigin
        let visible = manager.glyphRange(
            forBoundingRect: editor.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let firstCharacter =
            visible.length > 0
            ? manager.characterIndexForGlyph(at: visible.location) : source.length
        var start = source.lineRange(for: NSRange(location: firstCharacter, length: 0)).location
        var row = LineNumberCapture.lineIndex(in: editor.string, utf16Offset: start)
        let end = visible.length == 0 ? source.length
            : NSMaxRange(manager.characterRange(forGlyphRange: visible, actualGlyphRange: nil))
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
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font, .foregroundColor: row == active ? accentColor : mutedColor,
            ]
            let size = label.size(withAttributes: attributes)
            label.draw(
                at: NSPoint(x: bounds.maxX - size.width - 10,
                    y: point.y + (fragment.height - size.height) / 2),
                withAttributes: attributes)
            if start == source.length { break }
            let next = NSMaxRange(source.lineRange(for: NSRange(location: start, length: 0)))
            guard next > start else { break }
            start = next
            row += 1
        }
    }
}
