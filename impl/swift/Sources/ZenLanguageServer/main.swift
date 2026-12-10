import Foundation
import ZenLanguage

private let tokenTypes = ["comment", "string", "number", "keyword", "type", "function", "operator"]
private var documents: [URL: ZenDocument] = [:]
private var workspace: URL?
private let compiler = CompilerDiagnostics()
private let input = FileHandle.standardInput
private var buffer = Data()
private let delimiter = Data("\r\n\r\n".utf8)

private func send(_ value: Object) throws {
    let body = try JSONSerialization.data(withJSONObject: value)
    var frame = Data("Content-Length: \(body.count)\r\n\r\n".utf8)
    frame.append(body)
    try FileHandle.standardOutput.write(contentsOf: frame)
}

@MainActor private func readDocument(_ file: URL) -> ZenDocument? {
    if let doc = documents[file] { return doc }
    return (try? String(contentsOf: file, encoding: .utf8)).map(ZenDocument.init)
}

@MainActor private func definition(file: URL, document: ZenDocument, position: Object) -> Object? {
    guard let line = position["line"] as? Int, let column = position["character"] as? Int,
        let ref = document.reference(line: line, character: column) else { return nil }
    func find(_ target: URL) -> Object? {
        guard let doc = readDocument(target), let range = doc.definition(ref.name) else { return nil }
        return ["uri": target.absoluteString, "range": doc.location(range)]
    }
    if let range = document.definition(ref.name, at: ref.offset) {
        if range.location != ref.offset && !NSLocationInRange(ref.offset, range) {
            return ["uri": file.absoluteString, "range": document.location(range)]
        }
    }
    let ext = file.pathExtension
    let pairedExtensions = ext == "zh" ? ["z", "zen"] : ["zh"]
    for ext in pairedExtensions {
        if let found = find(file.deletingPathExtension().appendingPathExtension(ext)) { return found }
    }
    if let module = document.module(importing: ref.name) {
        for folder in CompilerDiagnostics.interfaceDirectories(for: file, root: workspace) {
            let target = folder.appendingPathComponent(module.replacingOccurrences(of: ".", with: "/")).appendingPathExtension("zh")
            if let found = find(target) { return found }
        }
    }
    return find(file)
}

private func semanticTokens(_ document: ZenDocument) -> [Int] {
    let source = document.source as NSString
    var result: [Int] = [], previousLine = 0, previousColumn = 0
    for token in document.tokens {
        guard let type = tokenTypes.firstIndex(of: token.type) else { continue }
        var offset = token.range.location
        while offset < NSMaxRange(token.range) {
            var end = 0, contentsEnd = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            let length = min(contentsEnd, NSMaxRange(token.range)) - offset
            if length > 0 {
                let pos = document.position(offset)
                result += [pos.line - previousLine, pos.character - (pos.line == previousLine ? previousColumn : 0), length, type, 0]
                previousLine = pos.line
                previousColumn = pos.character
            }
            offset = end
        }
    }
    return result
}

@MainActor private func dispatch(_ message: Object) throws -> Bool {
    let method = message["method"] as? String, params = message["params"] as? Object ?? [:]
    let item = params["textDocument"] as? Object ?? [:]
    let file = (item["uri"] as? String).flatMap(URL.init(string:)).flatMap { $0.isFileURL ? $0.standardizedFileURL : nil }
    var result: Any = NSNull()
    switch method {
    case "initialize":
        workspace = (params["rootUri"] as? String).flatMap(URL.init(string:))
        result = ["capabilities": ["positionEncoding": "utf-16", "textDocumentSync": 1,
            "definitionProvider": true, "semanticTokensProvider": ["full": true,
                "legend": ["tokenTypes": tokenTypes, "tokenModifiers": [] as [String]]]] as Object]
    case "textDocument/didOpen", "textDocument/didChange":
        let changes = params["contentChanges"] as? [Object]
        if let file, let text = item["text"] as? String ?? changes?.last?["text"] as? String {
            let document = ZenDocument(text)
            documents[file] = document
            var diagnostics: Object = ["uri": file.absoluteString,
                "diagnostics": compiler.check(file, document: document, open: documents, root: workspace)]
            diagnostics["version"] = item["version"]
            try send(["jsonrpc": "2.0", "method": "textDocument/publishDiagnostics", "params": diagnostics])
        }
    case "textDocument/didClose":
        if let file { documents.removeValue(forKey: file) }
    case "textDocument/definition":
        if let file, let document = documents[file], let pos = params["position"] as? Object {
            result = definition(file: file, document: document, position: pos) as Any? ?? NSNull()
        }
    case "textDocument/semanticTokens/full":
        result = ["data": file.flatMap { documents[$0] }.map(semanticTokens) ?? []]
    case "initialized", "shutdown": break
    case "exit": return false
    default:
        if let id = message["id"] {
            try send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Unsupported method"] as Object])
        }
        return true
    }
    if let id = message["id"] { try send(["jsonrpc": "2.0", "id": id, "result": result]) }
    return true
}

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
        guard let message = try JSONSerialization.jsonObject(with: buffer[start..<(start + size)]) as? Object else { break outer }
        buffer.removeSubrange(..<(start + size))
        if try !dispatch(message) { break outer }
    }
    if buffer.range(of: delimiter) == nil && buffer.count > 8192 { break }
}
