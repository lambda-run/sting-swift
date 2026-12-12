import Foundation
import StingProtocol

private enum LocalReplyDiagnostic {
    static let invalidEncoding = "LocalModel returned invalid UTF-8."
    static let stoppedBeforeOutput = "LocalModel stopped before generating any reply text."
    static let emptyReply = "LocalModel returned no reply text."
    static let truncated = "\n[Reply truncated at 8 KiB]"
}

enum ChatJimmyReply {
    private enum Stats: String {
        case prefillTokens = "prefill_tokens"
        case decodeTokens = "decode_tokens"
        case decodeRate = "decode_rate"
        static let startMarker = "<|stats|>"
        static let endMarker = "<|/stats|>"
    }
    struct Usage {
        var input = 0, output = 0, decodeSeconds = 0.0, measuredOutput = 0
    }

    static func decode(_ data: Data, request: ModelRequest, apiKey: String, usage: inout Usage,
        report: (ModelEvent) -> Void) throws -> [ModelEvent] {
        guard var reply = String(data: data, encoding: .utf8) else {
            throw WorkspaceError.invalid(LocalReplyDiagnostic.invalidEncoding)
        }
        var generatedTokens: Int?
        if let start = reply.range(of: Stats.startMarker, options: .backwards),
            let finish = reply.range(of: Stats.endMarker, range: start.upperBound..<reply.endIndex),
            reply[finish.upperBound...].allSatisfy(\.isWhitespace)
        {
            let metadata = Data(reply[start.upperBound..<finish.lowerBound].utf8)
            if let stats = try? JSONSerialization.jsonObject(with: metadata) as? [String: Any],
                let input = stats[Stats.prefillTokens.rawValue] as? Int, let output = stats[Stats.decodeTokens.rawValue] as? Int,
                input >= 0, output >= 0, input <= Int.max - usage.input, output <= Int.max - usage.output
            {
                generatedTokens = output
                if let rate = stats[Stats.decodeRate.rawValue] as? Double, rate.isFinite, rate > 0 {
                    usage.decodeSeconds += Double(output) / rate
                    usage.measuredOutput += output
                }
                usage.input += input
                usage.output += output
                if usage.output == usage.measuredOutput, usage.decodeSeconds > 0 {
                    report(.decodeRate(Double(usage.output) / usage.decodeSeconds))
                }
                report(.usage(input: usage.input, output: usage.output))
            }
            reply = String(reply[..<start.lowerBound])
        }
        guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if generatedTokens == 0 {
                throw WorkspaceError.invalid(LocalReplyDiagnostic.stoppedBeforeOutput)
            }
            throw WorkspaceError.invalid(LocalReplyDiagnostic.emptyReply)
        }
        do {
            return try LocalModelFunctions.events(reply, request: request)
        } catch let error as WorkspaceError {
            let redacted = apiKey.isEmpty ? reply : reply.replacingOccurrences(of: apiKey, with: ModelHTTP.redacted)
            let limit = 8_192
            var excerpt = String(decoding: redacted.utf8.prefix(limit), as: UTF8.self)
            if redacted.utf8.count > limit { excerpt += LocalReplyDiagnostic.truncated }
            throw ModelRequestFailure(message: error.localizedDescription, rejectedToolReply: excerpt)
        }
    }
}
