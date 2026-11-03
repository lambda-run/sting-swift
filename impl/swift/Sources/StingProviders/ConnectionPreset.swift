import StingProtocol

/// Built-in connection choices; display labels are not routing identifiers.
public enum ConnectionPreset:String,CaseIterable,Sendable {
    case chatGPT, claude, openRouter, custom
    public var title:String {
        switch self {
        case .chatGPT:"ChatGPT"
        case .claude:"Claude"
        case .openRouter:"OpenRouter"
        case .custom:"Custom"
        }
    }
    public var format:ProviderFormat { self == .claude ? .anthropic:.openAI }
    public var baseURL:String? {
        switch self {
        case .chatGPT:"https://api.openai.com/v1"
        case .claude:"https://api.anthropic.com/v1"
        case .openRouter:"https://openrouter.ai/api/v1"
        case .custom:nil
        }
    }
}

public extension ProviderFormat {
    var title:String {
        switch self {
        case .openAI:"OpenAI Chat Completions"
        case .responses:"OpenAI Responses"
        case .anthropic:"Anthropic Messages"
        }
    }
}
