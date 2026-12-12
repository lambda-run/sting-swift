import Foundation
import StingProtocol

public enum LineNumberSurface: Sendable { case workspace, editor, chat }

public enum LineNumberMode: String, Codable, CaseIterable, Sendable {
    case off, absolute, relative
    public var title: String { rawValue.capitalized }
    public func label(row: Int, active: Int) -> String {
        switch self {
        case .off: ""
        case .absolute: String(row + 1)
        case .relative: String(row == active ? row + 1 : abs(row - active))
        }
    }
}

public struct TranscriptLine: Sendable {
    public var y: Double
    public var height: Double
    public var text: String
    public var x: Double
    public var size: Double
    public var mono: Bool
    public init(
        y: Double, height: Double, text: String = "", x: Double = 18, size: Double = 13,
        mono: Bool = false
    ) {
        self.y = y
        self.height = height
        self.text = text
        self.x = x
        self.size = size
        self.mono = mono
    }
}

public struct TranscriptCursor: Sendable {
    public var rootID: String
    public var row: Int
    public var column: Int
    public init(rootID: String, row: Int = 0, column: Int = 0) {
        self.rootID = rootID
        self.row = row
        self.column = column
    }
    public mutating func move(rows: Int = 0, columns: Int = 0, in lines: [TranscriptLine]) {
        guard !lines.isEmpty else {
            row = 0
            column = 0
            return
        }
        row = min(lines.count - 1, max(0, row + rows))
        column = min(lines[row].text.count, max(0, column + columns))
    }
    public mutating func go(to requested: Int, in lines: [TranscriptLine]) {
        row = min(max(0, lines.count - 1), max(0, requested))
        column = 0
    }
}
