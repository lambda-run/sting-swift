import Foundation
import StingProtocol

enum OfficialModelEndpoint {
    static let openAI = "https://api.openai.com/v1"
    static let anthropic = "https://api.anthropic.com/v1"
    static let morph = "https://api.morphllm.com/v1"
}

/// Built-in connection choices; display labels are not routing identifiers.
public enum ConnectionPreset: String, CaseIterable, Sendable {
    case chatGPT, claude, gemini, grok, openRouter, morph, custom
    public var title: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .grok: "Grok"
        case .openRouter: "OpenRouter"
        case .morph: "Morph"
        case .custom: "Custom"
        }
    }
    public var format: ProviderFormat {
        switch self {
        case .claude: .anthropic
        case .morph: .responses
        default: .openAI
        }
    }
    public var suggestedModels: [String] {
        self == .morph ? ["morph-kimik31", "morph-dsv41flash", "morph-dsv41flash-1017"] : []
    }
    public var defaultModel: String? { suggestedModels.first }
    public var apiTitle: String { self == .chatGPT ? "OpenAI API" : title }
    public var baseURL: String? {
        switch self {
        case .chatGPT: OfficialModelEndpoint.openAI
        case .claude: OfficialModelEndpoint.anthropic
        case .openRouter: "https://openrouter.ai/api/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .grok: "https://api.x.ai/v1"
        case .morph: OfficialModelEndpoint.morph
        case .custom: nil
        }
    }
}

public extension ProxyEndpoint {
    var suggestedModelIDs: [String] {
        guard style == .responses,
            baseURL.trimmingCharacters(in: .init(charactersIn: "/")) == OfficialModelEndpoint.morph
        else { return [] }
        return ConnectionPreset.morph.suggestedModels
    }
}

public extension ProviderFormat {
    var title: String {
        switch self {
        case .openAI: "OpenAI Chat Completions"
        case .responses: "OpenAI Responses"
        case .anthropic: "Anthropic Messages"
        }
    }
}
