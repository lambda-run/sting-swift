import Foundation
import StingProtocol

/// A tool call becomes executable only after the provider finishes the whole turn.
public struct ToolStreamDecoder {
    private let style:ProxyStyle
    private var complete=false
    private var items:[Int:[String:Any]]=[:]
    private var arguments:[Int:String]=[:]
    private var closedBlocks=Set<Int>()
    private var finalItems:[[String:Any]]?
    private var byteCount=0
    public init(style:ProxyStyle) { self.style=style }
    public mutating func markDone() { if style == .openAI { complete=true } }
    public mutating func consume(_ data:Data) throws -> [ModelEvent] {
        byteCount += data.count
        guard byteCount<=8*1024*1024 else { throw WorkspaceError.invalid("Model stream exceeds 8 MiB") }
        let events=try ProxyModelProvider.decodeEvent(data,style:style)
        guard let event=try JSONSerialization.jsonObject(with:data) as? [String:Any] else { return events }
        switch style {
        case .responses:
            let type=event["type"] as? String ?? "", index=event["output_index"] as? Int ?? 0
            if ["response.output_item.added","response.output_item.done"].contains(type),let item=event["item"] as? [String:Any] { items[index]=item }
            if type == "response.function_call_arguments.delta" { arguments[index,default:""] += event["delta"] as? String ?? "" }
            if type == "response.function_call_arguments.done" { arguments[index]=event["arguments"] as? String ?? "" }
            if type == "response.completed" {
                complete=true
                if let response=event["response"] as? [String:Any] { finalItems=response["output"] as? [[String:Any]] }
            }
        case .openAI:
            for choice in event["choices"] as? [[String:Any]] ?? [] where (choice["index"] as? Int ?? 0)==0 {
                if let reason=choice["finish_reason"] as? String {
                    guard ["stop","tool_calls"].contains(reason) else { throw WorkspaceError.invalid("Model turn ended before completion: \(reason)") }
                    complete=true
                }
                if let delta=choice["delta"] as? [String:Any] {
                    for call in delta["tool_calls"] as? [[String:Any]] ?? [] {
                        guard let index=call["index"] as? Int,index>=0,index<32 else { throw WorkspaceError.invalid("Invalid tool-call index") }
                        var item=items[index] ?? [:]
                        if let id=call["id"] as? String { item["id"]=id }
                        if let function=call["function"] as? [String:Any] {
                            if let name=function["name"] as? String { item["name"]=(item["name"] as? String ?? "")+name }
                            arguments[index,default:""] += function["arguments"] as? String ?? ""
                        }
                        items[index]=item
                    }
                }
            }
        case .anthropic:
            let type=event["type"] as? String ?? "",index=event["index"] as? Int ?? 0
            if type == "content_block_start",let block=event["content_block"] as? [String:Any] { items[index]=block }
            if type == "content_block_delta",let delta=event["delta"] as? [String:Any] {
                switch delta["type"] as? String {
                case "input_json_delta": arguments[index,default:""] += delta["partial_json"] as? String ?? ""
                case "text_delta": append(delta["text"] as? String ?? "",field:"text",index:index)
                case "thinking_delta": append(delta["thinking"] as? String ?? "",field:"thinking",index:index)
                case "signature_delta": append(delta["signature"] as? String ?? "",field:"signature",index:index)
                default:break
                }
            }
            if type == "message_delta",let delta=event["delta"] as? [String:Any],let reason=delta["stop_reason"] as? String {
                guard ["end_turn","tool_use","stop_sequence"].contains(reason) else { throw WorkspaceError.invalid("Model turn ended before completion: \(reason)") }
            }
            if type == "content_block_stop" { closedBlocks.insert(index) }
            if type == "message_stop" { complete=true }
        }
        guard items.count<=32,arguments.values.allSatisfy({$0.utf8.count<=131_072}) else { throw WorkspaceError.invalid("Too many or oversized tool calls") }
        return events
    }
    private mutating func append(_ value:String,field:String,index:Int) {
        guard var item=items[index] else { return }; item[field]=(item[field] as? String ?? "")+value; items[index]=item
    }
    public func finish() throws -> [ModelEvent] {
        guard complete else { throw WorkspaceError.invalid("Model stream ended before a complete turn; no actions were executed.") }
        if style == .anthropic,items.contains(where:{$0.value["type"] as? String == "tool_use" && !closedBlocks.contains($0.key)}) {
            throw WorkspaceError.invalid("Claude tool block did not finish")
        }
        var native=finalItems ?? items.keys.sorted().compactMap { items[$0] }
        if finalItems==nil {
            for (offset,index) in items.keys.sorted().enumerated() {
                if let json=arguments[index],!json.isEmpty {
                    if style == .anthropic { native[offset]["input"]=try JSONSerialization.jsonObject(with:Data(json.utf8)) }
                    else { native[offset]["arguments"]=json }
                }
            }
        }
        var result:[ModelEvent]=[],seen=Set<String>()
        for item in native {
            let type=item["type"] as? String
            guard style == .openAI || type == "function_call" || type == "tool_use" else { continue }
            let id=item[style == .responses ? "call_id":"id"] as? String ?? ""
            let name=item["name"] as? String ?? ""
            guard !id.isEmpty,!name.isEmpty,seen.insert(id).inserted else { throw WorkspaceError.invalid("Missing or duplicate tool-call identity") }
            let value:Any
            if style == .anthropic { value=item["input"] ?? [:] }
            else {
                guard let json=item["arguments"] as? String,json.utf8.count<=131_072 else { throw WorkspaceError.invalid("Missing tool arguments") }
                value=try JSONSerialization.jsonObject(with:Data(json.utf8))
            }
            let data=try JSONSerialization.data(withJSONObject:value,options:.fragmentsAllowed)
            guard data.count<=131_072,case .object(let object)=try JSONDecoder().decode(ActionValue.self,from:data) else { throw WorkspaceError.invalid("Tool arguments must be a JSON object") }
            result.append(.toolCall(ActionCall(id:id,name:name,arguments:object)))
        }
        if style != .openAI,!native.isEmpty {
            let data=try JSONSerialization.data(withJSONObject:native)
            guard data.count<=4*1024*1024 else { throw WorkspaceError.invalid("Provider continuation exceeds 4 MiB") }
            result.append(.providerItems(format:style.rawValue,items:try JSONDecoder().decode([ActionValue].self,from:data)))
        }
        return result
    }
}
