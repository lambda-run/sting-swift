import Foundation

/// One replacement range for an entire utterance, including all partial hypotheses.
/// Ranges are UTF-16, matching native text editors rather than Swift character offsets.
public struct DictationInsertion: Sendable {
    public let original: String
    public let range: NSRange

    public init(original: String, range: NSRange) {
        self.original = original
        let length = (original as NSString).length
        let location = min(range.location, length)
        self.range = NSRange(location: location, length: min(range.length, length - location))
    }

    public func replacement(for transcript: String) -> String {
        guard !transcript.isEmpty else { return "" }
        let source = original as NSString
        let before = source.substring(to: range.location).last
        let after = source.substring(from: NSMaxRange(range)).first
        let punctuation = CharacterSet.punctuationCharacters
        let beginsWithPunctuation =
            transcript.unicodeScalars.first.map(punctuation.contains) ?? false
        let leading = before.map { !$0.isWhitespace } == true && !beginsWithPunctuation ? " " : ""
        let trailing =
            after.map { $0.isLetter || $0.isNumber } == true
                && transcript.last?.isWhitespace != true ? " " : ""
        return leading + transcript + trailing
    }

    public func text(for transcript: String) -> String {
        (original as NSString).replacingCharacters(in: range, with: replacement(for: transcript))
    }

    /// Web-backed editors can normalize whitespace or expose surrounding text
    /// differently after a paste. Confirm the complete utterance, not just an
    /// exact AXValue snapshot, while excluding words already present before it.
    public func isConfirmed(by value: String, transcript: String) -> Bool {
        if value == text(for: transcript) { return true }
        func normalized(_ text: String) -> String {
            text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        }
        let after = normalized(value)
        let expected = normalized(text(for: transcript))
        if after == expected { return true }
        let words = normalized(transcript)
        guard !words.isEmpty else { return false }
        let before = normalized(original)
        // A complete new occurrence is evidence of delivery even if the host
        // editor also changed its own prefix, suffix, or paragraph structure.
        return after.components(separatedBy: words).count
            > before.components(separatedBy: words).count
    }

}
