import Foundation
import StingProtocol
#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

package struct GeminiSpeechClient: Sendable {
    private let apiKey: String

    package init?(endpoint: ProxyEndpoint) {
        guard let key = endpoint.geminiAPIKey else { return nil }
        apiKey = key
    }

    package func request(for text: String) throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!)
        request.httpMethod = ModelHTTP.post
        request.timeoutInterval = 45
        request.setValue(ModelHTTP.json, forHTTPHeaderField: ModelHTTP.contentType)
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": "gemini-3.8-flash-tts",
            "store": false,
            "input": [["type": "user_input", "content": [[
                "type": "text", "text": text,
                "annotations": [["type": "speech_metadata", "style": "Natural, clear, unhurried read-aloud delivery."]]
            ]]]],
            "response_format": ["type": "audio", "mime_type": "audio/wav"],
            "generation_config": ["speech_config": [["voice": "Sulafat"]]]
        ])
        return request
    }

    package func synthesize(_ text: String) async throws -> Data {
        let transport = ModelHTTPStream(request: try request(for: text), configuration: .ephemeral)
        defer { transport.cancel() }
        var body = Data()
        for try await event in transport.events {
            switch event {
            case .response(let response):
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status) else {
                    throw WorkspaceError.invalid("Gemini speech returned HTTP \(status).")
                }
            case .data(let chunk):
                body.append(chunk)
            }
        }
        try Task.checkCancellation()
        return try Self.decodeAudio(body)
    }

    package static func decodeAudio(_ body: Data) throws -> Data {
        struct Interaction: Decodable {
            struct Step: Decodable {
                struct Content: Decodable {
                    let type: String
                    let data: String?
                }
                let type: String
                let content: [Content]?
            }
            let steps: [Step]?
        }
        let response = try? JSONDecoder().decode(Interaction.self, from: body)
        let output = response?.steps?.last { $0.type == "model_output" && $0.content?.contains { $0.type == "audio" } == true }
        guard let encoded = output?.content?.last(where: { $0.type == "audio" })?.data,
            let audio = Data(base64Encoded: encoded), audio.count > 44,
            audio.starts(with: "RIFF".utf8), audio[8..<12].elementsEqual("WAVE".utf8)
        else { throw WorkspaceError.invalid("Gemini did not return playable speech.") }
        return audio
    }
}
