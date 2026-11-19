import Foundation
import StingProtocol

/// Headless inference has no Keychain dependency or refresh-token access.
public struct ChatGPTSessionProvider: ModelProvider {
    private let session: ChatGPTSession
    public init(session: ChatGPTSession) throws {
        guard !session.accessToken.isEmpty,
            !session.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            session.expiresAt > Date()
        else {
            throw WorkspaceError.invalid("Refresh the ChatGPT connection in Sting before sending")
        }
        self.session = session
    }
    public var supportsTools: Bool { true }
    public var modelID: String? { session.model }
    public func stream(_ messages: [ChatTurn]) -> AsyncThrowingStream<ModelEvent, Error> {
        stream(ModelRequest(messages: messages))
    }
    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, Error> {
        guard session.expiresAt > Date() else {
            return AsyncThrowingStream {
                $0.finish(
                    throwing: WorkspaceError.invalid(
                        "Refresh the ChatGPT connection in Sting before sending"))
            }
        }
        return ProxyModelProvider(
            endpoint: ProxyEndpoint(
                baseURL: "https://api.openai.com/v1", model: session.model, style: .responses,
                apiKey: session.accessToken)
        ).stream(request)
    }
}
