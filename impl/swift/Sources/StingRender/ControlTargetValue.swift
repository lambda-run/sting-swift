import Foundation

/// Local control addresses containing only non-failing Codable values (strings,
/// integers, and raw-value enums). Preserve sorted keys for stable hit identities.
/// Types with fallible custom encoders must not conform to this protocol.
public protocol ControlTargetValue: Codable {}

public extension ControlTargetValue {
    var encoded: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try! encoder.encode(self), as: UTF8.self)
    }
    static func decode(_ value: String) -> Self? {
        try? JSONDecoder().decode(Self.self, from: Data(value.utf8))
    }
}
