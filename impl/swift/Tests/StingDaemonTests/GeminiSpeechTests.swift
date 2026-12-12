import Foundation
import StingProtocol
import StingProviders
import Testing

struct GeminiSpeechTests {
    @Test func sendsOnlyTheExcerptToTheDirectGeminiEndpoint() throws {
        var endpoint = ProxyEndpoint(baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            model: "gemini-chat-model", style: .openAI, apiKey: "fixture-key")
        let client = try #require(GeminiSpeechClient(endpoint: endpoint))
        let excerpt = "return math::answer;\n"
        let request = try client.request(for: excerpt)
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "fixture-key")

        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["store"] as? Bool == false)
        #expect(body["model"] as? String == "gemini-3.8-flash-tts")
        let input = try #require(body["input"] as? [[String: Any]])
        let content = try #require(input.first?["content"] as? [[String: Any]])
        #expect(content.compactMap { $0["text"] as? String } == [excerpt])
        endpoint.baseURL = "https://generativelanguage.googleapis.com.example/v1beta/openai"
        #expect(GeminiSpeechClient(endpoint: endpoint) == nil)
    }

    @Test func acceptsWAVFromTheModelOutput() throws {
        // One silent sample at 24 kHz.
        let wave = try #require(Data(base64Encoded: "UklGRiYAAABXQVZFZm10IBAAAAABAAEAwF0AAIC7AAACABAAZGF0YQIAAAAAAA=="))
        let body = Data("""
            {"steps":[{"type":"user_input","content":[{"type":"text","text":"hello"}]},
            {"type":"model_output","content":[{"type":"audio","data":"\(wave.base64EncodedString())"}]}]}
            """.utf8)
        #expect(try GeminiSpeechClient.decodeAudio(body) == wave)
        #expect(throws: (any Error).self) { try GeminiSpeechClient.decodeAudio(Data("{}".utf8)) }
    }
}
