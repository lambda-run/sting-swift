import Foundation

/// Projects command output onto a plain-text screen. Replay the complete output
/// so escape sequences split between streaming updates remain unambiguous.
/// Styling is left to the transcript; cursor controls must never become text.
public enum TerminalText {
    public static func snapshot(_ output: String, columns: Int = 100) -> String {
        guard
            output.unicodeScalars.contains(where: {
                $0.value == 27 || $0.value == 8 || $0.value == 13
            })
        else { return output }
        let input = Array(output.unicodeScalars)
        var rows: [[Unicode.Scalar]] = [[]], row = 0, column = 0, saved = (0, 0), i = 0
        var primaryScreen: ([[Unicode.Scalar]], Int, Int, (Int, Int))?
        let columns = min(500, max(10, columns)), maximumRows = 10_000
        func ensureRow() {
            row = min(maximumRows - 1, max(0, row))
            while rows.count <= row { rows.append([]) }
        }
        func put(_ value: Unicode.Scalar) {
            if column >= columns {
                column = 0
                row += 1
            }
            ensureRow()
            while rows[row].count <= column { rows[row].append(" ") }
            rows[row][column] = value
            column += 1
        }
        func eraseLine(_ mode: Int) {
            ensureRow()
            switch mode {
            case 1:
                for index in 0..<min(column + 1, rows[row].count) { rows[row][index] = " " }
            case 2: rows[row] = []
            default: if column < rows[row].count { rows[row].removeSubrange(column...) }
            }
        }
        while i < input.count {
            let scalar = input[i]
            i += 1
            switch scalar.value {
            case 27:
                guard i < input.count else { break }
                let kind = input[i]
                i += 1
                if kind == "[" {
                    let start = i
                    while i < input.count, !(0x40...0x7e).contains(input[i].value) { i += 1 }
                    guard i < input.count else { break }
                    let final = input[i]
                    i += 1
                    let raw = String(String.UnicodeScalarView(input[start..<i - 1]))
                    let values = raw.split(separator: ";", omittingEmptySubsequences: false).map {
                        min(maximumRows, max(0, Int($0) ?? 0))
                    }
                    let mode = values.first ?? 0, amount = max(1, mode)
                    switch final {
                    case "H", "f":
                        row = min(maximumRows - 1, max(0, mode - 1))
                        column = min(columns - 1, max(0, (values.count > 1 ? values[1] : 1) - 1))
                    case "A": row = max(0, row - amount)
                    case "B": row = min(maximumRows - 1, row + amount)
                    case "C": column = min(columns - 1, column + amount)
                    case "D": column = max(0, column - amount)
                    case "E":
                        row = min(maximumRows - 1, row + amount)
                        column = 0
                    case "F":
                        row = max(0, row - amount)
                        column = 0
                    case "G", "`": column = min(columns - 1, amount - 1)
                    case "d": row = min(maximumRows - 1, amount - 1)
                    case "K": eraseLine(mode)
                    case "J":
                        ensureRow()
                        if mode == 2 || mode == 3 {
                            rows = Array(repeating: [], count: row + 1)
                        } else if mode == 1 {
                            for index in 0..<row { rows[index] = [] }
                            eraseLine(1)
                        } else {
                            eraseLine(0)
                            if row + 1 < rows.count { rows.removeSubrange((row + 1)...) }
                        }
                    case "s": saved = (row, column)
                    case "u": (row, column) = saved
                    case "h" where raw == "?1049" || raw == "?1047":
                        if primaryScreen == nil { primaryScreen = (rows, row, column, saved) }
                        rows = [[]]
                        row = 0
                        column = 0
                    case "l" where raw == "?1049" || raw == "?1047":
                        if let screen = primaryScreen {
                            (rows, row, column, saved) = screen
                            primaryScreen = nil
                        }
                    default: break  // SGR, cursor visibility and terminal modes.
                    }
                } else if kind == "]" || kind == "P" {
                    // OSC titles/hyperlinks and DCS payloads end at BEL or ST.
                    while i < input.count {
                        if input[i].value == 7 {
                            i += 1
                            break
                        }
                        if input[i].value == 27, i + 1 < input.count, input[i + 1] == "\\" {
                            i += 2
                            break
                        }
                        i += 1
                    }
                } else if kind == "(" || kind == ")" {
                    if i < input.count { i += 1 }
                } else if kind == "7" {
                    saved = (row, column)
                } else if kind == "8" {
                    (row, column) = saved
                } else if kind == "M" {
                    row = max(0, row - 1)
                } else if kind == "D" {
                    row = min(maximumRows - 1, row + 1)
                } else if kind == "E" {
                    row = min(maximumRows - 1, row + 1)
                    column = 0
                }
            case 13: column = 0
            case 10:
                row = min(maximumRows - 1, row + 1)
                column = 0
                ensureRow()
            case 8: column = max(0, column - 1)
            case 9:
                let spaces = 8 - column % 8
                for _ in 0..<spaces { put(" ") }
            case 0...31, 127: break
            default: put(scalar)
            }
        }
        return rows.map { String(String.UnicodeScalarView($0)) }.joined(separator: "\n")
    }
}
