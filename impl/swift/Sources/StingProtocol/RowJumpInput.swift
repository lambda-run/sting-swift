import Foundation

/// A short command prompt, never an editor mode. Unknown keys return to navigation.
public struct RowJumpInput: Sendable {
    public enum Result: Equatable {
        case editing
        case jump(Int)
        case cancelled, pass
    }
    public private(set) var digits: String?
    public var isActive: Bool { digits != nil }
    public var label: String { digits.map { "gt " + $0 + " ↵" } ?? "" }
    public init() {}
    public mutating func begin() { digits = "" }
    public mutating func cancel() { digits = nil }
    public mutating func consume(_ key: String) -> Result {
        guard var value = digits else { return .pass }
        if NamedKey(rawValue: key) == .escape {
            cancel()
            return .cancelled
        }
        if NamedKey(rawValue: key) == .return {
            cancel()
            return Int(value).flatMap { $0 > 0 ? .jump($0 - 1) : nil } ?? .cancelled
        }
        if NamedKey(rawValue: key) == .backspace {
            if !value.isEmpty { value.removeLast() }
        } else if key.count == 1, key.first?.isNumber == true {
            if value.count < 6 { value += key }
        } else {
            cancel()
            return .pass
        }
        digits = value
        return .editing
    }
}
