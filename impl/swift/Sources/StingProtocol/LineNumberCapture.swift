import Foundation

/// Bare numeric prefixes become absolute line jumps only after the capture window expires.
public struct LineNumberCapture: Sendable {
    public static let delay: TimeInterval = 1
    public private(set) var digits = ""
    public private(set) var deadline: TimeInterval?
    public var isActive: Bool { deadline != nil }
    public init() {}
    public mutating func arm(_ digits: String, at time: TimeInterval) {
        guard time.isFinite, !digits.isEmpty, digits.count <= 6,
            digits.allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
            cancel()
            return
        }
        self.digits = digits
        deadline = time + Self.delay
    }
    public mutating func cancel() { digits = ""; deadline = nil }
    public mutating func take(at time: TimeInterval, immediately: Bool = false) -> Int? {
        guard let deadline, time.isFinite, immediately || time >= deadline else { return nil }
        let line = Int(digits)
        cancel()
        return line.flatMap { $0 > 0 ? $0 - 1 : nil }
    }
    public static func utf16Offset(in text: String, line: Int) -> Int {
        let source = text as NSString
        var start = 0
        for _ in 0..<max(0, line) {
            guard start < source.length else { break }
            let next = NSMaxRange(source.lineRange(for: NSRange(location: start, length: 0)))
            guard next > start else { break }
            start = next
        }
        return start
    }

    public static func lineIndex(in text: String, utf16Offset: Int) -> Int {
        let source = text as NSString
        let target = min(max(0, utf16Offset), source.length)
        var line = 0, start = 0
        while start < target {
            var next = 0, contentsEnd = 0
            source.getLineStart(
                nil, end: &next, contentsEnd: &contentsEnd,
                for: NSRange(location: start, length: 0))
            guard next > contentsEnd, next <= target else { break }
            start = next
            line += 1
        }
        return line
    }
}
