import Foundation

public struct EditableDocument: Codable, Sendable {
    public let resourceID: String
    public let originalText: String
    public let path: String?
    public let encoding: TextEncoding
    public let conversationJSON: Bool?
    public init(
        resourceID: String, originalText: String, path: String?, encoding: TextEncoding = .utf8, conversationJSON: Bool? = nil
    ) {
        self.resourceID = resourceID
        self.originalText = originalText
        self.path = path
        self.encoding = encoding
        self.conversationJSON = conversationJSON
    }
}

/// Logical line edits use UTF-16 ranges, matching NSTextView's selection and undo APIs.
public enum DocumentLineEdit {
    public static func deletion(in text: String, at offset: Int, count: Int) -> NSRange? {
        let source = text as NSString
        guard count > 0, offset >= 0, offset <= source.length, source.length > 0 else { return nil }
        var range = source.lineRange(for: NSRange(location: offset, length: 0))
        for _ in 1..<count {
            let end = NSMaxRange(range)
            guard end < source.length else { break }
            range = NSUnionRange(range, source.lineRange(for: NSRange(location: end, length: 0)))
        }
        // The last unterminated line (including a trailing empty line) owns the preceding break.
        if NSMaxRange(range) == source.length, range.location > 0 {
            var contentsEnd = 0
            source.getLineStart(nil, end: nil, contentsEnd: &contentsEnd,
                for: NSRange(location: max(0, source.length - 1), length: 0))
            if range.length == 0 || contentsEnd == source.length {
                source.getLineStart(nil, end: nil, contentsEnd: &contentsEnd,
                    for: NSRange(location: range.location - 1, length: 0))
                range = NSRange(location: contentsEnd, length: source.length - contentsEnd)
            }
        }
        return range.length > 0 ? range : nil
    }
}

/// A logical source position survives newline normalization and soft wrapping in the preview.
public struct DocumentTextPosition: Equatable, Sendable {
    public let line: Int
    public let column: Int

    public init(line: Int, column: Int = 0) {
        self.line = line
        self.column = column
    }

    public init(text: String, utf16Offset: Int) {
        line = LineNumberCapture.lineIndex(in: text, utf16Offset: utf16Offset)
        column = utf16Offset - LineNumberCapture.utf16Offset(in: text, line: line)
    }

    public func offset(in text: String) -> Int {
        let start = LineNumberCapture.utf16Offset(in: text, line: line)
        var end = start
        (text as NSString).getLineStart(nil, end: nil, contentsEnd: &end, for: NSRange(location: start, length: 0))
        return start + min(max(0, column), end - start)
    }
}
