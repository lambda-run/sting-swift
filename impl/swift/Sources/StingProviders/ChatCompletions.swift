import Foundation
import StingProtocol

private enum ChatCompletionsDiagnostic {
    static let invalidFunctionCall = "Expected a named function call with an ID and JSON object arguments."
}

/// Chat Completions and OpenRouter share this wire format. Responses uses a separate format.
enum ChatCompletions {
    enum Dialect: String, Codable {
        case gemini, morph

        init?(endpoint: ProxyEndpoint) {
            guard endpoint.style == .openAI else { return nil }
            switch endpoint.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) {
            case OfficialModelEndpoint.gemini: self = .gemini
            case OfficialModelEndpoint.morph: self = .morph
            default: return nil
            }
        }
    }

    struct Continuation: Codable {
        let dialect: Dialect
        let model: String
        var reasoning: String?
        var thoughtSignatures: [String: String]?

        init(dialect: Dialect, model: String) {
            self.dialect = dialect
            self.model = model
        }

        init?(turn: ModelTurn, dialect: Dialect, model: String) {
            guard turn.role == .assistant, turn.providerFormat == .openAI,
                let items = turn.providerItems, items.count == 1, let item = items.first,
                let continuation = try? JSONDecoder().decode(
                    Self.self, from: JSONEncoder().encode(item)),
                continuation.dialect == dialect, continuation.model == model
            else { return nil }
            self = continuation
        }
    }

    struct Tool: Encodable {
        struct Function: Encodable {
            let name: String, description: String, parameters: ActionValue
            let strict: Bool
        }
        let type = ModelItemType.function
        let function: Function

        init(_ spec: ActionSpec) {
            function = Function(name: spec.name, description: spec.description, parameters: spec.inputSchema, strict: spec.serverSchema == nil)
        }
    }

    struct Call: Codable {
        private enum CodingKeys: String, CodingKey {
            case id, type, function
            case extraContent = "extra_content"
        }

        struct Function: Codable {
            let name: String, arguments: String

            init(name: String, arguments: String) {
                self.name = name
                self.arguments = arguments
            }

            // Text connections can echo the schema's "parameters" label when calling a tool.
            // Normalize one argument source, then use the same validation and canonical history.
            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: ModelField.self)
                name = try fields.decode(String.self, forKey: .name)
                guard fields.contains(.arguments) != fields.contains(.parameters) else {
                    throw WorkspaceError.invalid(ChatCompletionsDiagnostic.invalidFunctionCall)
                }
                let key: ModelField = fields.contains(.arguments) ? .arguments : .parameters
                if key == .arguments, let encoded = try? fields.decode(String.self, forKey: key) {
                    arguments = encoded
                } else {
                    arguments = try ModelRequestBody.json(fields.decode([String: ActionValue].self, forKey: key))
                }
            }
        }
        let id: String
        let type: ModelItemType
        let function: Function
        var extraContent: [String: ActionValue]?

        init(id: String, name: String, arguments: String) {
            self.id = id
            type = .function
            function = Function(name: name, arguments: arguments)
        }

        init(_ call: ActionCall) throws {
            self.init(id: call.id, name: call.name, arguments: try ModelRequestBody.json(call.arguments))
        }

        func action() throws -> ActionCall {
            guard type == .function, !id.isEmpty, !function.name.isEmpty,
                function.arguments.utf8.count <= ActionCall.maximumArgumentBytes,
                let args = try? JSONDecoder().decode([String: ActionValue].self, from: Data(function.arguments.utf8))
            else { throw WorkspaceError.invalid(ChatCompletionsDiagnostic.invalidFunctionCall) }
            return ActionCall(id: id, name: function.name, arguments: args)
        }
    }

    struct Message: Codable {
        private enum CodingKeys: String, CodingKey {
            case role, content
            case toolCalls = "tool_calls"
            case toolCallID = "tool_call_id"
            case reasoningContent = "reasoning_content"
        }
        let role: MessageRole
        var content: String?
        var toolCalls: [Call]?
        var toolCallID: String?
        var reasoningContent: String?
    }
}
