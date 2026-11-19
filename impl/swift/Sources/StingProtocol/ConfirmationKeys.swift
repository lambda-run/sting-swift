import Foundation

/// The host supplies explicit button indices, never inferred from translated labels.
public struct ConfirmationKeys: Sendable {
    public let affirmative: Int
    public let negative: Int
    public let affirmativeKey: String?
    public let negativeKey: String?
    public init(
        affirmative: Int, negative: Int, affirmativeKey: String? = "y", negativeKey: String? = "n"
    ) {
        self.affirmative = affirmative
        self.negative = negative
        self.affirmativeKey = affirmativeKey
        self.negativeKey = negativeKey
    }
    public func choice(for key: String, modified: Bool = false) -> Int? {
        guard !modified else { return nil }
        let key = key.lowercased()
        if key == "\u{1b}" { return negative }
        if key == affirmativeKey { return affirmative }
        if key == negativeKey { return negative }
        return nil
    }
}
