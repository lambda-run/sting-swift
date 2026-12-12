import Foundation
import StingLSP

private typealias Object = [String: Any]
private var documents: [String: JSONDocument] = [:]

try serve { message in
    let params = message["params"] as? Object ?? [:]
    let item = params["textDocument"] as? Object ?? [:]
    let uri = item["uri"] as? String ?? ""
    var result: Any = NSNull()
    switch message["method"] as? String {
    case "initialize":
        result = ["capabilities": ["positionEncoding": "utf-16", "textDocumentSync": 1,
            "hoverProvider": true, "completionProvider": [:] as Object,
            "semanticTokensProvider": ["full": true,
                "legend": ["tokenTypes": JSONDocument.legend, "tokenModifiers": [] as [String]]]] as Object]
    case "textDocument/didOpen", "textDocument/didChange":
        let changes = params["contentChanges"] as? [Object]
        if let text = item["text"] as? String ?? changes?.last?["text"] as? String {
            let comments = (item["languageId"] as? String).map { $0 == "jsonc" } ?? documents[uri]?.allowsComments ?? false
            let document = JSONDocument(text, allowsComments: comments)
            documents[uri] = document
            var report: Object = ["uri": uri, "diagnostics": document.diagnostics]
            report["version"] = item["version"]
            try send(["jsonrpc": "2.0", "method": "textDocument/publishDiagnostics", "params": report])
        }
    case "textDocument/didClose": documents.removeValue(forKey: uri)
    case "textDocument/semanticTokens/full": result = ["data": documents[uri]?.tokens ?? []]
    case "textDocument/hover", "textDocument/completion":
        if let document = documents[uri], let position = params["position"] as? Object,
            let line = position["line"] as? Int, let column = position["character"] as? Int {
            if message["method"] as? String == "textDocument/hover" {
                if let detail = document.hover(line: line, column: column) { result = ["contents": detail] }
            } else {
                result = document.completions(line: line, column: column).map { ["label": $0] }
            }
        }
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
