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
        guard request.messages.allSatisfy({["system","developer","user","assistant","tool"].contains($0.role)}) else { throw WorkspaceError.invalid("Unsupported conversation role") }
        var body:[String:Any] = ["model":model,"stream":true]
        if let effort=request.options.effort {
            guard style != .anthropic else { throw WorkspaceError.invalid("This connection does not advertise thinking controls.") }
            if style == .responses { body["reasoning"]=["effort":effort.rawValue] }
            else { body["reasoning_effort"]=effort.rawValue }
        }
        if let speed=request.options.speed {
            guard style != .anthropic else { throw WorkspaceError.invalid("This connection does not advertise speed controls.") }
            body["service_tier"]=speed == .fast ? "fast":"default"
        }
        switch style {
        case .responses:
            var input:[[String:Any]]=[]
            for turn in request.messages {
                if turn.role == "tool" {
                    for result in turn.toolResults { input.append(["type":"function_call_output","call_id":result.callID,"output":try json(result)]) }
                } else if turn.providerFormat==style.rawValue,let items=turn.providerItems,!items.isEmpty {
                    input += try object(items) as? [[String:Any]] ?? []
                } else {
                    if !turn.content.isEmpty { input.append(["role":turn.role,"content":turn.content]) }
                    for call in turn.toolCalls { input.append(["type":"function_call","call_id":call.id,"name":call.name,"arguments":try json(call.arguments)]) }
                }
            }
            body["store"]=false; body["input"]=input
            if !request.tools.isEmpty {
                body["tools"]=try object(request.tools.map(ToolWireFormat.openAI))
                body["include"]=["reasoning.encrypted_content"]
            }
        case .openAI:
            var messages:[[String:Any]]=[]
            for turn in request.messages {
                if turn.role == "tool" {
                    for result in turn.toolResults { messages.append(["role":"tool","tool_call_id":result.callID,"content":try json(result)]) }
                } else {
                    var message:[String:Any]=["role":turn.role,"content":turn.content]
                    if !turn.toolCalls.isEmpty {
                        message["tool_calls"]=try turn.toolCalls.map { ["id":$0.id,"type":"function","function":["name":$0.name,"arguments":try json($0.arguments)]] as [String:Any] }
                    }
                    messages.append(message)
                }
            }
            body["messages"]=messages; body["stream_options"]=["include_usage":true]
            if !request.tools.isEmpty {
                body["tools"]=try request.tools.map { spec -> [String:Any] in
                    ["type":"function","function":["name":spec.name,"description":spec.description,"parameters":try object(spec.inputSchema),"strict":true]]
                }
            }
        case .anthropic:
            body["max_tokens"]=4096
            let system=request.messages.filter { $0.role == "system" || $0.role == "developer" }.map(\.content).joined(separator:"\n\n")
            if !system.isEmpty { body["system"]=system }
            var messages:[[String:Any]]=[]
            for turn in request.messages where !["system","developer"].contains(turn.role) {
                let role=turn.role == "tool" ? "user":turn.role
                var blocks:[[String:Any]]=[]
                if turn.role == "tool" {
                    blocks=try turn.toolResults.map { ["type":"tool_result","tool_use_id":$0.callID,"content":try json($0),"is_error":$0.isError] }
                } else if turn.providerFormat==style.rawValue,let items=turn.providerItems,!items.isEmpty {
                    blocks=try object(items) as? [[String:Any]] ?? []
                } else {
                    if !turn.content.isEmpty { blocks.append(["type":"text","text":turn.content]) }
                    for call in turn.toolCalls { blocks.append(["type":"tool_use","id":call.id,"name":call.name,"input":try object(call.arguments)]) }
                }
                if messages.last?["role"] as? String == role {
                    messages[messages.count-1]["content"]=(messages.last?["content"] as? [[String:Any]] ?? [])+blocks
                } else { messages.append(["role":role,"content":blocks]) }
            }
            body["messages"]=messages
            if !request.tools.isEmpty { body["tools"]=try object(request.tools.map(ToolWireFormat.claude)) }
        }
        let data=try JSONSerialization.data(withJSONObject:body)
        guard data.count<=8*1024*1024 else { throw WorkspaceError.invalid("Conversation exceeds the 8 MiB request limit. Start a new branch.") }
        return data
    }
}
