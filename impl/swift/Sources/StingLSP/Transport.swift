import Foundation

package func send(_ value: [String: Any]) throws {
    let body = try JSONSerialization.data(withJSONObject: value)
    var frame = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
    frame.append(body)
    try FileHandle.standardOutput.write(contentsOf: frame)
}

/// Read bounded LSP frames from stdin, until EOF or an exit notification.
@MainActor package func serve(_ dispatch: ([String: Any]) throws -> Bool) throws {
    let input = FileHandle.standardInput
    var buffer = Data()
    let delimiter = Data("\r\n\r\n".utf8)

    outer: while true {
        let bytes = input.availableData
        if bytes.isEmpty { break }
        buffer.append(bytes)
        while let header = buffer.range(of: delimiter) {
            guard header.lowerBound - buffer.startIndex <= 8192,
                let fields = String(data: buffer[..<header.lowerBound], encoding: .ascii),
                let lengthField = fields.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("content-length:") }),
                let size = Int(lengthField.dropFirst(15).trimmingCharacters(in: .whitespaces)), (0...16*1024*1024).contains(size) else { break outer }
            let start = header.upperBound
            guard buffer.endIndex - start >= size else { break }
            guard let message = try JSONSerialization.jsonObject(with: buffer[start..<(start + size)]) as? [String: Any] else { break outer }
            buffer.removeSubrange(..<(start + size))
            if try !dispatch(message) { break outer }
        }
        if buffer.range(of: delimiter) == nil && buffer.count > 8192 { break }
    }
}
