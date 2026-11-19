import Foundation

/// Physical dimensions plus separate information, token and item-count axes.
/// Counts are deliberately not silently interchangeable with bytes or tokens.
public struct MetricDimension: Equatable, Sendable, Codable {
    public enum Axis: String, CaseIterable, Sendable {
        case length, mass, time, current, temperature, amount, luminosity, information, tokens,
            count
        var symbol: String {
            switch self {
            case .length: "m"
            case .mass: "kg"
            case .time: "s"
            case .current: "A"
            case .temperature: "K"
            case .amount: "mol"
            case .luminosity: "cd"
            case .information: "B"
            case .tokens: "tok"
            case .count: "count"
            }
        }
    }
    private var powers: [Axis: Int]
    private init(powers: [Axis: Int]) { self.powers = powers }
    public var exponents: [String: Int] {
        Dictionary(uniqueKeysWithValues: powers.map { ($0.key.rawValue, $0.value) })
    }
    public static let scalar = Self(powers: [:])
    public static func base(_ axis: Axis) -> Self { Self(powers: [axis: 1]) }
    public static let energy = Self(powers: [.mass: 1, .length: 2, .time: -2])
    public static let power = Self(powers: [.mass: 1, .length: 2, .time: -3])
    public static let frequency = Self(powers: [.time: -1])
    public static let informationRate = Self(powers: [.information: 1, .time: -1])
    public static let tokenRate = Self(powers: [.tokens: 1, .time: -1])

    public var canonicalUnit: String {
        switch self {
        case .scalar: return "1"
        case .energy: return "J"
        case .power: return "W"
        case .frequency: return "Hz"
        case .informationRate: return "B/s"
        case .tokenRate: return "tok/s"
        default:
            return Axis.allCases.compactMap { axis in
                guard let exponent = powers[axis] else { return nil }
                return axis.symbol + (exponent == 1 ? "" : "^\(exponent)")
            }.joined(separator: "·")
        }
    }
    public func multiplied(by other: Self) throws -> Self { try combining(other, sign: 1) }
    public func divided(by other: Self) throws -> Self { try combining(other, sign: -1) }
    private func combining(_ other: Self, sign: Int) throws -> Self {
        var result = powers
        for (axis, power) in other.powers {
            let exponent = (result[axis] ?? 0) + sign * power
            guard abs(exponent) <= 16 else { throw MetricQuantityError.exponentLimit }
            result[axis] = exponent == 0 ? nil : exponent
        }
        return Self(powers: result)
    }
    public init(from decoder: any Decoder) throws {
        let values = try decoder.singleValueContainer().decode([String: Int].self)
        var powers: [Axis: Int] = [:]
        for (key, value) in values {
            guard let axis = Axis(rawValue: key), (-16...16).contains(value) else {
                throw MetricQuantityError.exponentLimit
            }
            if value != 0 { powers[axis] = value }
        }
        self.powers = powers
    }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(exponents)
    }
}

public enum MetricQuantityError: Error, LocalizedError, Equatable {
    case unknownUnit(String)
    case incompatibleDimensions, nonFiniteValue, exponentLimit, divisionByZero
    public var errorDescription: String? {
        switch self {
        case .unknownUnit(let unit): "Unknown measurement unit: \(unit)."
        case .incompatibleDimensions:
            "Cannot combine or convert measurements with different dimensions."
        case .nonFiniteValue: "A measurement and its unit scale must be finite."
        case .exponentLimit: "Measurement dimension exponents must be between -16 and 16."
        case .divisionByZero: "Cannot divide a measurement by zero."
        }
    }
}

/// Multiplicative units only; affine temperatures (°C/°F) are intentionally absent.
public struct MetricUnit: Equatable, Sendable {
    public let symbol: String
    public let dimension: MetricDimension
    public let scale: Double
    public static let ratio = Self(symbol: "1", dimension: .scalar, scale: 1)
    public static let percent = Self(symbol: "%", dimension: .scalar, scale: 0.01)
    public static let seconds = Self(symbol: "s", dimension: .base(.time), scale: 1)
    public static let bytes = Self(symbol: "B", dimension: .base(.information), scale: 1)
    public static let tokens = Self(symbol: "tok", dimension: .base(.tokens), scale: 1)
    public static let bytesPerSecond = Self(symbol: "B/s", dimension: .informationRate, scale: 1)
    public static let tokensPerSecond = Self(symbol: "tok/s", dimension: .tokenRate, scale: 1)
    public static let count = Self(symbol: "count", dimension: .base(.count), scale: 1)
    public static let joules = Self(symbol: "J", dimension: .energy, scale: 1)
    public static let watts = Self(symbol: "W", dimension: .power, scale: 1)
    public static let hertz = Self(symbol: "Hz", dimension: .frequency, scale: 1)

    public static func parse(_ text: String) throws -> Self {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.utf8.count <= 128 else { throw MetricQuantityError.unknownUnit(text) }
        if let known = atom(value) { return known }
        if value == "Ws" { return Self(symbol: value, dimension: .energy, scale: 1) }
        // A deliberately small grammar: unit[^integer] joined by *, · or /.
        // No guessed units or ambiguous case folding (B and b differ).
        let normalized = value.replacingOccurrences(of: "·", with: "*")
        var result = ratio, buffer = "", divide = false
        func term(_ raw: String) throws -> Self {
            let raw = raw.trimmingCharacters(in: .whitespaces)
            guard !raw.isEmpty else { throw MetricQuantityError.unknownUnit(text) }
            let parts = raw.split(separator: "^", omittingEmptySubsequences: false)
            guard let first = parts.first, let unit = atom(String(first)), parts.count <= 2 else {
                throw MetricQuantityError.unknownUnit(text)
            }
            let exponent: Int
            if parts.count == 2 {
                guard let parsed = Int(parts[1]), (-16...16).contains(parsed) else {
                    throw MetricQuantityError.exponentLimit
                }
                exponent = parsed
            } else {
                exponent = 1
            }
            var powered = ratio
            for _ in 0..<abs(exponent) {
                powered =
                    try exponent < 0 ? powered.divided(by: unit) : powered.multiplied(by: unit)
            }
            return powered
        }
        for character in normalized {
            if character == "*" || character == "/" {
                let next = try term(buffer)
                result = try divide ? result.divided(by: next) : result.multiplied(by: next)
                buffer = ""
                divide = character == "/"
            } else {
                buffer.append(character)
            }
        }
        let next = try term(buffer)
        result = try divide ? result.divided(by: next) : result.multiplied(by: next)
        return Self(symbol: value, dimension: result.dimension, scale: result.scale)
    }
    private static func atom(_ text: String) -> Self? {
        switch text {
        case "", "1", "ratio": return ratio
        case "%", "percent": return percent
        case "s", "second", "seconds": return seconds
        case "ms": return Self(symbol: text, dimension: seconds.dimension, scale: 0.001)
        case "min": return Self(symbol: text, dimension: seconds.dimension, scale: 60)
        case "h": return Self(symbol: text, dimension: seconds.dimension, scale: 3600)
        case "B", "byte", "bytes": return bytes
        case "b", "bit", "bits": return Self(symbol: text, dimension: bytes.dimension, scale: 0.125)
        case "tok", "token", "tokens": return tokens
        case "count": return count
        case "J": return joules
        case "W": return watts
        case "Hz": return hertz
        case "m": return Self(symbol: text, dimension: .base(.length), scale: 1)
        case "kg": return Self(symbol: text, dimension: .base(.mass), scale: 1)
        case "g": return Self(symbol: text, dimension: .base(.mass), scale: 0.001)
        case "A": return Self(symbol: text, dimension: .base(.current), scale: 1)
        case "K": return Self(symbol: text, dimension: .base(.temperature), scale: 1)
        case "mol": return Self(symbol: text, dimension: .base(.amount), scale: 1)
        case "cd": return Self(symbol: text, dimension: .base(.luminosity), scale: 1)
        default: break
        }
        let prefixes: [(String, Double)] = [
            ("Ki", 1024), ("Mi", 1_048_576), ("Gi", 1_073_741_824), ("Ti", 1_099_511_627_776),
            ("k", 1e3), ("K", 1e3), ("M", 1e6), ("G", 1e9), ("T", 1e12), ("m", 1e-3), ("u", 1e-6),
            ("µ", 1e-6),
        ]
        for (prefix, scale) in prefixes where text.hasPrefix(prefix) {
            let suffix = String(text.dropFirst(prefix.count))
            let unit: Self
            switch suffix {
            case "B": unit = bytes
            case "b": unit = Self(symbol: "b", dimension: bytes.dimension, scale: 0.125)
            case "J": unit = joules
            case "W": unit = watts
            case "Hz": unit = hertz
            default: continue
            }
            if prefix.hasSuffix("i"), suffix != "B", suffix != "b" { continue }
            if prefix == "K", suffix != "B", suffix != "b" { continue }
            return Self(symbol: text, dimension: unit.dimension, scale: unit.scale * scale)
        }
        return nil
    }
    public func multiplied(by other: Self) throws -> Self {
        try derived(
            symbol: symbol + "·" + other.symbol,
            dimension: dimension.multiplied(by: other.dimension), scale: scale * other.scale)
    }
    public func divided(by other: Self) throws -> Self {
        try derived(
            symbol: symbol + "/" + other.symbol, dimension: dimension.divided(by: other.dimension),
            scale: scale / other.scale)
    }
    private func derived(symbol: String, dimension: MetricDimension, scale: Double) throws -> Self {
        guard scale.isFinite, scale > 0 else { throw MetricQuantityError.nonFiniteValue }
        return Self(symbol: symbol, dimension: dimension, scale: scale)
    }
}

/// Canonical values plus dimensions make equivalent units compare identically.
/// Arithmetic rejects incompatible sums and supports dimension cancellation.
public struct MetricQuantity: Equatable, Sendable, Codable {
    public let canonicalValue: Double
    public let dimension: MetricDimension
    public var canonicalUnit: String { dimension.canonicalUnit }
    public init(_ value: Double, unit: MetricUnit) throws {
        try self.init(canonicalValue: value * unit.scale, dimension: unit.dimension)
    }
    public init(_ value: Double, unit: String) throws {
        try self.init(value, unit: MetricUnit.parse(unit))
    }
    private init(canonicalValue: Double, dimension: MetricDimension) throws {
        guard canonicalValue.isFinite else { throw MetricQuantityError.nonFiniteValue }
        self.canonicalValue = canonicalValue
        self.dimension = dimension
    }
    public func value(in unit: MetricUnit) throws -> Double {
        guard dimension == unit.dimension else { throw MetricQuantityError.incompatibleDimensions }
        let result = canonicalValue / unit.scale
        guard result.isFinite else { throw MetricQuantityError.nonFiniteValue }
        return result
    }
    public func value(in unit: String) throws -> Double { try value(in: MetricUnit.parse(unit)) }
    public func adding(_ other: Self) throws -> Self {
        guard dimension == other.dimension else { throw MetricQuantityError.incompatibleDimensions }
        return try Self(canonicalValue: canonicalValue + other.canonicalValue, dimension: dimension)
    }
    public func multiplied(by other: Self) throws -> Self {
        try Self(
            canonicalValue: canonicalValue * other.canonicalValue,
            dimension: dimension.multiplied(by: other.dimension))
    }
    public func divided(by other: Self) throws -> Self {
        guard other.canonicalValue != 0 else { throw MetricQuantityError.divisionByZero }
        return try Self(
            canonicalValue: canonicalValue / other.canonicalValue,
            dimension: dimension.divided(by: other.dimension))
    }
    private enum CodingKeys: String, CodingKey { case canonicalValue, dimension }
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            canonicalValue: container.decode(Double.self, forKey: .canonicalValue),
            dimension: container.decode(MetricDimension.self, forKey: .dimension))
    }
}
