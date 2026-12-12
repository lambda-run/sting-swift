import AppKit
import StingRender

/// Syntax colors are temporary TextKit attributes. The attributed text storage
/// continues to own the original characters, editing, selection and undo.
extension SourceSyntax {
    @MainActor package func apply(
        in range: NSRange, to layout: NSLayoutManager, appearance: Appearance
    ) {
        forEachSpan(in: range) { overlap, tokenInk in
            let ink = appearance.resolve(tokenInk, reduceTransparency: true)
            if tokenInk.role == .comment {
                layout.addTemporaryAttribute(.obliqueness, value: 0.2, forCharacterRange: overlap)
            }
            layout.addTemporaryAttribute(
                .foregroundColor,
                value: NSColor(srgbRed: ink.r, green: ink.g, blue: ink.b, alpha: ink.a),
                forCharacterRange: overlap)
        }
    }
}
