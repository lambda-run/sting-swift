import Foundation

/// Source positions and selections use the UTF-16 offsets shared by TextKit and the LSP.
public struct SourceTextNavigation {
    private enum WordKind: Equatable { case whitespace, identifier, punctuation }

    private let text: NSString
    public init(_ text: String) { self.text = text as NSString }

    public func offset(for motion: SourceMotion, from origin: Int, count: Int = 1) -> Int {
        var position = boundary(origin)
        let repetitions = max(1, count)
        switch motion {
        case .lineStart: return line(at: position).location
        case .firstNonblank:
            let line = line(at: position)
            position = line.location
            let end = contentEnd(of: line)
            while position < end, kind(at: position, wide: false) == .whitespace { position = next(position) }
            return position < end ? position : lastCharacter(of: line)
        case .lineEnd:
            for _ in 1..<repetitions {
                let row = line(at: position)
                let following = line(at: NSMaxRange(row))
                if following.location == row.location { break }
                position = following.location
            }
            return lastCharacter(of: line(at: position))
        default:
            for _ in 0..<repetitions {
                let destination = wordMotion(motion, from: position)
                if destination == position { break }
                position = destination
            }
            return position
        }
    }

    public func editRange(_ target: SourceEditTargetRange, operation: SourceEditOperation, from origin: Int, count: Int) -> NSRange {
        let start = boundary(origin)
        let repetitions = max(1, count)
        switch target {
        case .insideWord, .aroundWord:
            return wordObject(target, at: start, count: repetitions)
        case .motion(let motion):
            var end: Int
            switch motion {
            case .nextWord, .nextWORD:
                let wide = motion == .nextWORD
                if operation == .change, start < text.length, kind(at: start, wide: wide) != .whitespace {
                    let last = repetitions > 1 ? offset(for: motion, from: start, count: repetitions - 1) : start
                    end = skipWord(from: last, wide: wide)
                } else {
                    let prior = repetitions > 1 ? offset(for: motion, from: start, count: repetitions - 1) : start
                    end = offset(for: motion, from: start, count: repetitions)
                    if prior < text.length, kind(at: prior, wide: wide) != .whitespace,
                        end >= NSMaxRange(line(at: prior))
                    { end = contentEnd(of: line(at: prior)) }
                }
            case .wordEnd, .WORDEnd:
                end = next(offset(for: motion, from: start, count: repetitions))
            case .lineEnd:
                let destination = offset(for: motion, from: start, count: repetitions)
                end = contentEnd(of: line(at: destination))
            default:
                end = offset(for: motion, from: start, count: repetitions)
            }
            return NSRange(location: min(start, end), length: abs(end - start))
        }
    }

    public enum Selection: Equatable, Sendable { case character, line, block }

    public func match(_ query: String, from origin: Int, backward: Bool = false, count: Int = 1) -> NSRange? {
        guard !query.isEmpty else { return nil }
        let options: String.CompareOptions = backward ? [.backwards, .literal] : [.literal]
        let entireSource = NSRange(location: 0, length: text.length)
        var focus = boundary(origin)
        var result: NSRange?
        for _ in 0..<max(1, count) {
            let after = next(focus)
            let portion = backward ? NSRange(location: 0, length: focus)
                : NSRange(location: after, length: text.length - after)
            var range = text.range(of: query, options: options, range: portion)
            if range.location == NSNotFound { range = text.range(of: query, options: options, range: entireSource) }
            guard range.location != NSNotFound else { return nil }
            if range.location == focus { return range }
            result = range
            focus = range.location
        }
        return result
    }

    public func selection(_ kind: Selection, anchor: Int, focus: Int, focusColumn: Int? = nil) -> [NSRange] {
        let a = boundary(anchor), b = boundary(focus)
        let start = min(a, b), end = max(a, b)
        switch kind {
        case .character:
            return [NSRange(location: start, length: next(end) - start)]
        case .line:
            let first = line(at: start).location
            return [NSRange(location: first, length: NSMaxRange(line(at: end)) - first)]
        case .block:
            let anchorColumn = column(at: a), focusColumn = focusColumn ?? column(at: b)
            let left = min(anchorColumn, focusColumn), right = max(anchorColumn, focusColumn) + 1
            let lastLine = line(at: end).location
            var row = line(at: start)
            var ranges: [NSRange] = []
            while row.location <= lastLine {
                let first = offset(in: row, column: left), last = offset(in: row, column: right)
                if first < last { ranges.append(NSRange(location: first, length: last - first)) }
                let following = NSMaxRange(row)
                if following <= row.location || following > lastLine { break }
                row = line(at: following)
            }
            return ranges.isEmpty ? [NSRange(location: b, length: 0)] : ranges
        }
    }

    public func movingVertically(from origin: Int, by delta: Int, preservingColumn preferredColumn: Int? = nil) -> Int {
        var row = line(at: origin)
        let column = preferredColumn ?? column(at: origin)
        for _ in 0..<abs(delta) {
            let neighbor = delta < 0 ? previous(row.location) : NSMaxRange(row)
            let target = line(at: neighbor)
            if target.location == row.location { break }
            row = target
        }
        return offset(in: row, column: column)
    }

    public func movingHorizontally(from origin: Int, by delta: Int) -> Int {
        var position = boundary(origin)
        let row = line(at: position), end = contentEnd(of: row)
        for _ in 0..<abs(delta) {
            let destination = delta < 0 ? max(row.location, previous(position)) : min(end, next(position))
            if destination == position { break }
            position = destination
        }
        return position
    }

    public func column(at position: Int) -> Int {
        let end = boundary(position)
        var index = line(at: end).location, column = 0
        while index < end {
            index = next(index)
            column += 1
        }
        return column
    }

    private func offset(in row: NSRange, column: Int) -> Int {
        let end = contentEnd(of: row)
        var position = row.location
        for _ in 0..<column {
            if position >= end { break }
            position = next(position)
        }
        return position
    }

    private func wordMotion(_ motion: SourceMotion, from position: Int) -> Int {
        let wide = motion == .nextWORD || motion == .previousWORD || motion == .WORDEnd
        switch motion {
        case .previousWord, .previousWORD:
            var cursor = previous(position)
            while cursor > 0, kind(at: cursor, wide: wide) == .whitespace { cursor = previous(cursor) }
            let target = kind(at: cursor, wide: wide)
            while cursor > 0, kind(at: previous(cursor), wide: wide) == target { cursor = previous(cursor) }
            return cursor
        case .nextWord, .nextWORD:
            var cursor = position
            if kind(at: cursor, wide: wide) != .whitespace { cursor = skipWord(from: cursor, wide: wide) }
            while cursor < text.length, kind(at: cursor, wide: wide) == .whitespace { cursor = next(cursor) }
            return cursor
        case .wordEnd, .WORDEnd:
            var cursor = next(position)
            while cursor < text.length, kind(at: cursor, wide: wide) == .whitespace { cursor = next(cursor) }
            return cursor == text.length ? position : previous(skipWord(from: cursor, wide: wide))
        default: return position
        }
    }

    private func wordObject(_ target: SourceEditTargetRange, at position: Int, count: Int) -> NSRange {
        let row = line(at: position), endOfLine = contentEnd(of: row)
        var start = position
        while start < endOfLine, kind(at: start, wide: false) == .whitespace { start = next(start) }
        guard start < endOfLine else { return NSRange(location: position, length: 0) }
        let word = kind(at: start, wide: false)
        while start > row.location, kind(at: previous(start), wide: false) == word { start = previous(start) }
        let last = count > 1 ? offset(for: .nextWord, from: start, count: count - 1) : start
        var end = skipWord(from: last, wide: false)
        if case .aroundWord = target {
            let endOfLastLine = contentEnd(of: line(at: last))
            let wordEnd = end
            while end < endOfLastLine, kind(at: end, wide: false) == .whitespace { end = next(end) }
            if end == wordEnd {
                while start > row.location, kind(at: previous(start), wide: false) == .whitespace { start = previous(start) }
            }
        }
        return NSRange(location: start, length: end - start)
    }

    private func skipWord(from start: Int, wide: Bool) -> Int {
        guard start < text.length else { return text.length }
        let word = kind(at: start, wide: wide)
        var position = next(start)
        while position < text.length, kind(at: position, wide: wide) == word { position = next(position) }
        return position
    }

    private func kind(at offset: Int, wide: Bool) -> WordKind {
        guard offset < text.length else { return .whitespace }
        let character = text.substring(with: text.rangeOfComposedCharacterSequence(at: offset))
        if character.unicodeScalars.allSatisfy({ CharacterSet.whitespacesAndNewlines.contains($0) }) { return .whitespace }
        if wide || character == "_" || character.unicodeScalars.first.map({ CharacterSet.alphanumerics.contains($0) }) == true {
            return .identifier
        }
        return .punctuation
    }

    private func boundary(_ value: Int) -> Int {
        let offset = min(text.length, max(0, value))
        return offset == text.length ? offset : text.rangeOfComposedCharacterSequence(at: offset).location
    }

    private func next(_ offset: Int) -> Int {
        offset >= text.length ? text.length : NSMaxRange(text.rangeOfComposedCharacterSequence(at: offset))
    }

    private func previous(_ offset: Int) -> Int {
        offset == 0 ? 0 : text.rangeOfComposedCharacterSequence(at: offset - 1).location
    }

    private func line(at offset: Int) -> NSRange {
        text.lineRange(for: NSRange(location: boundary(offset), length: 0))
    }

    private func contentEnd(of line: NSRange) -> Int {
        var end = NSMaxRange(line)
        while end > line.location,
            text.substring(with: text.rangeOfComposedCharacterSequence(at: end - 1)).unicodeScalars.allSatisfy({
                CharacterSet.newlines.contains($0)
            }) { end = previous(end) }
        return end
    }

    private func lastCharacter(of line: NSRange) -> Int {
        max(line.location, previous(contentEnd(of: line)))
    }
}
