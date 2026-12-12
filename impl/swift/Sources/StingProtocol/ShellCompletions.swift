import Foundation

public struct ShellCompletions: Codable, Sendable, Equatable {
    public let start: Int
    public let length: Int
    public let replacement: String?
    public let candidates: [String]
    public init(start: Int, length: Int, replacement: String?, candidates: [String]) {
        self.start = start
        self.length = length
        self.replacement = replacement
        self.candidates = candidates
    }
}
