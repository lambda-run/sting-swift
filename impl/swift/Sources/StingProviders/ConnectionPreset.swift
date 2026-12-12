import Foundation
import StingProtocol

enum OfficialModelEndpoint {
    static let openAI = "https://api.openai.com/v1"
    static let anthropic = "https://api.anthropic.com/v1"
    static let gemini = "https://generativelanguage.googleapis.com/v1beta/openai"
    static let morph = "https://api.morphllm.com/v1"
}

/// Built-in connection choices; display labels are not routing identifiers.
public enum ConnectionPreset: String, CaseIterable, Sendable {
    case chatGPT, claude, gemini, grok, openRouter, morph, chatJimmy, custom
    public var title: String {
        switch self {
        case .chatGPT: "ChatGPT"
        case .claude: "Claude"
        case .gemini: "Gemini"
        case .grok: "Grok"
        case .openRouter: "OpenRouter"
        case .morph: "Morph"
        case .chatJimmy: LocalModel.title
        case .custom: "Custom"
        }
    }
    public var routingName: String { self == .chatJimmy ? LocalModel.route : title }
    public var format: ProviderFormat {
        switch self {
        case .claude: .anthropic
        case .morph: .responses
        case .chatJimmy: .chatJimmy
        default: .openAI
        }
    }
    public var suggestedModels: [String] {
        switch self {
        case .chatJimmy: ["llama3.1-8B"]
        default: []
        }
    }
    public var defaultModel: String? { suggestedModels.first }
    public var apiTitle: String { self == .chatGPT ? "OpenAI API" : title }
    public static func apiAccountTitle(routingName: String, baseURL: String) -> String {
        guard routingName == Self.custom.routingName else {
            return routingName == Self.chatGPT.routingName ? Self.chatGPT.apiTitle : routingName
        }
        guard let endpoint = URLComponents(string: baseURL), let host = endpoint.host, !host.isEmpty else {
            return "API endpoint"
        }
        if let preset = allCases.first(where: {
            $0.baseURL.flatMap { URLComponents(string: $0)?.host?.lowercased() } == host.lowercased()
        }) {
            return preset.apiTitle
        }
        guard let port = endpoint.port else { return host }
        return host + ":" + String(port)
    }

    public var baseURL: String? {
        switch self {
        case .chatGPT: OfficialModelEndpoint.openAI
        case .claude: OfficialModelEndpoint.anthropic
        case .openRouter: "https://openrouter.ai/api/v1"
        case .gemini: OfficialModelEndpoint.gemini
        case .grok: "https://api.x.ai/v1"
        case .morph: OfficialModelEndpoint.morph
        case .chatJimmy: "https://chatjimmy.ai/api"
        case .custom: nil
        }
    }
}

public extension ProxyEndpoint {
    var suggestedModelIDs: [String] {
        style == .chatJimmy ? ConnectionPreset.chatJimmy.suggestedModels : []
    }
}

public extension ProviderFormat {
    var shortTitle: String {
        switch self {
        case .openAI: "OpenAI"
        case .responses: "Responses"
        case .anthropic: "Anthropic"
        case .chatJimmy: LocalModel.title
        }
    }
    var title: String {
        switch self {
        case .openAI: "OpenAI Chat Completions"
        case .responses: "OpenAI Responses"
        case .anthropic: "Anthropic Messages"
        case .chatJimmy: LocalModel.title
        }
    }
}
