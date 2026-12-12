import Foundation

/// Demand-driven UTF-8 framing. The last unterminated line is delivered at EOF;
/// oversized frames fail without accumulating unbounded input.
public struct AsyncPipeLines: AsyncSequence, Sendable {
    public typealias Element = String
    private let reader: AsyncPipeReader
    private let limit: Int
    public init(_ reader: AsyncPipeReader, maximumLineBytes: Int = 16 * 1024 * 1024) {
        self.reader = reader
        limit = maximumLineBytes
    }
    public func makeAsyncIterator() -> Iterator { Iterator(reader: reader, limit: limit) }
    public struct Iterator: AsyncIteratorProtocol {
        private let reader: AsyncPipeReader
        private let limit: Int
        private var buffer = Data()
        private var ended = false
        private var scanned = 0
        fileprivate init(reader: AsyncPipeReader, limit: Int) {
            self.reader = reader
            self.limit = limit
        }
        public mutating func next() async throws -> String? {
            while true {
                if let newline = buffer[buffer.index(buffer.startIndex, offsetBy: scanned)...]
                    .firstIndex(of: 10)
                {
                    guard buffer.distance(from: buffer.startIndex, to: newline) <= limit else {
                        throw AsyncPipeError.frameTooLarge
                    }
                    let line = String(decoding: buffer[..<newline], as: UTF8.self)
                    buffer.removeSubrange(...newline)
                    scanned = 0
                    return line
                }
                scanned = buffer.count
                guard buffer.count <= limit else { throw AsyncPipeError.frameTooLarge }
                if ended {
                    guard !buffer.isEmpty else { return nil }
                    defer {
                        buffer.removeAll()
                        scanned = 0
                    }
                    return String(decoding: buffer, as: UTF8.self)
                }
                if let chunk = try await reader.read() {
                    buffer.append(chunk)
                } else {
                    ended = true
                }
            }
        }
    }
}
