import Foundation
import StingProtocol

/// The stored conversation stays portable; only this boundary knows provider wire shapes.
public enum ModelRequestBody {
    static func object<T:Encodable>(_ value:T) throws -> Any { try JSONSerialization.jsonObject(with:JSONEncoder().encode(value),options:.fragmentsAllowed) }
    static func json<T:Encodable>(_ value:T) throws -> String { String(decoding:try JSONEncoder().encode(value),as:UTF8.self) }
    public static func encode(_ messages:[ChatTurn],model:String,style:ProxyStyle) throws -> Data {
        try encode(ModelRequest(messages:messages),model:model,style:style)
    }
    public static func encode(_ request:ModelRequest,model:String,style:ProxyStyle) throws -> Data {
        var body:[String:Any] = [ModelField.model.rawValue:model,ModelField.stream.rawValue:true]
        if let effort=request.options.effort {
            guard style != .anthropic else { throw WorkspaceError.invalid("This connection does not advertise thinking controls.") }
            if style == .responses { body[ModelField.reasoning.rawValue]=[ModelField.effort.rawValue:effort.rawValue] }
            else { body[ModelField.reasoningEffort.rawValue]=effort.rawValue }
        }
        if let speed=request.options.speed {
            guard style != .anthropic else { throw WorkspaceError.invalid("This connection does not advertise speed controls.") }
            body[ModelField.serviceTier.rawValue]=speed == .fast ? InferenceSpeed.fast.rawValue:"default"
        }
        switch style {
        case .responses:
            var input:[[String:Any]]=[]
            for turn in request.messages {
                if turn.role == .tool {
                    for result in turn.toolResults { input.append([ModelField.type.rawValue:ModelItemType.functionCallOutput.rawValue,ModelField.callId.rawValue:result.callID,ModelField.output.rawValue:try json(result)]) }
                } else if turn.providerFormat==style,let items=turn.providerItems,!items.isEmpty {
                    input += try object(items) as? [[String:Any]] ?? []
                } else {
                    if !turn.content.isEmpty { input.append([ModelField.role.rawValue:turn.role.rawValue,ModelField.content.rawValue:turn.content]) }
                    for call in turn.toolCalls { input.append([ModelField.type.rawValue:ModelItemType.functionCall.rawValue,ModelField.callId.rawValue:call.id,ModelField.name.rawValue:call.name,ModelField.arguments.rawValue:try json(call.arguments)]) }
                }
            }
            body[ModelField.store.rawValue]=false; body[ModelField.input.rawValue]=input
            if !request.tools.isEmpty {
                body[ModelField.tools.rawValue]=try object(request.tools.map(ToolWireFormat.openAI))
                body[ModelField.include.rawValue]=["reasoning.encrypted_content"]
            }
        case .openAI:
            var messages:[[String:Any]]=[]
            for turn in request.messages {
                if turn.role == .tool {
                    for result in turn.toolResults { messages.append([ModelField.role.rawValue:MessageRole.tool.rawValue,ModelField.toolCallId.rawValue:result.callID,ModelField.content.rawValue:try json(result)]) }
                } else {
                    var message:[String:Any]=[ModelField.role.rawValue:turn.role.rawValue,ModelField.content.rawValue:turn.content]
                    if !turn.toolCalls.isEmpty {
                        message[ModelField.toolCalls.rawValue]=try turn.toolCalls.map { [ModelField.id.rawValue:$0.id,ModelField.type.rawValue:ModelItemType.function.rawValue,ModelField.function.rawValue:[ModelField.name.rawValue:$0.name,ModelField.arguments.rawValue:try json($0.arguments)]] as [String:Any] }
                    }
                    messages.append(message)
                }
            }
            body[ModelField.messages.rawValue]=messages; body[ModelField.streamOptions.rawValue]=[ModelField.includeUsage.rawValue:true]
            if !request.tools.isEmpty {
                body[ModelField.tools.rawValue]=try request.tools.map { spec -> [String:Any] in
                    [ModelField.type.rawValue:ModelItemType.function.rawValue,ModelField.function.rawValue:[ModelField.name.rawValue:spec.name,ModelField.description.rawValue:spec.description,ModelField.parameters.rawValue:try object(spec.inputSchema),ModelField.strict.rawValue:true]]
                }
            }
        case .anthropic:
            body[ModelField.maxTokens.rawValue]=4096
            let system=request.messages.filter { $0.role.isInstruction }.map(\.content).joined(separator:"\n\n")
            if !system.isEmpty { body[ModelField.system.rawValue]=system }
            var messages:[[String:Any]]=[]
            for turn in request.messages where !turn.role.isInstruction {
                let role:MessageRole=turn.role == .tool ? .user:turn.role
                var blocks:[[String:Any]]=[]
                if turn.role == .tool {
                    blocks=try turn.toolResults.map { [ModelField.type.rawValue:ModelItemType.toolResult.rawValue,ModelField.toolUseId.rawValue:$0.callID,ModelField.content.rawValue:try json($0),ModelField.isError.rawValue:$0.isError] }
                } else if turn.providerFormat==style,let items=turn.providerItems,!items.isEmpty {
                    blocks=try object(items) as? [[String:Any]] ?? []
                } else {
                    if !turn.content.isEmpty { blocks.append([ModelField.type.rawValue:ModelItemType.text.rawValue,ModelField.text.rawValue:turn.content]) }
                    for call in turn.toolCalls { blocks.append([ModelField.type.rawValue:ModelItemType.toolUse.rawValue,ModelField.id.rawValue:call.id,ModelField.name.rawValue:call.name,ModelField.input.rawValue:try object(call.arguments)]) }
                }
                if messages.last?[ModelField.role.rawValue] as? String == role.rawValue {
                    messages[messages.count-1][ModelField.content.rawValue]=(messages.last?[ModelField.content.rawValue] as? [[String:Any]] ?? [])+blocks
                } else { messages.append([ModelField.role.rawValue:role.rawValue,ModelField.content.rawValue:blocks]) }
            }
            body[ModelField.messages.rawValue]=messages
            if !request.tools.isEmpty { body[ModelField.tools.rawValue]=try object(request.tools.map(ToolWireFormat.claude)) }
        }
        let data=try JSONSerialization.data(withJSONObject:body)
        guard data.count<=8*1024*1024 else { throw WorkspaceError.invalid("Conversation exceeds the 8 MiB request limit. Start a new branch.") }
        return data
    }
}
