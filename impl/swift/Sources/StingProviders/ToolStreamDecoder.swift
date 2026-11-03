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
            let type=(event[ModelField.type.rawValue] as? String).flatMap(ModelStreamEvent.init(rawValue:)), index=event[ModelField.outputIndex.rawValue] as? Int ?? 0
            if (type == .responseOutputItemAdded || type == .responseOutputItemDone),let item=event[ModelField.item.rawValue] as? [String:Any] { items[index]=item }
            if type == .responseFunctionCallArgumentsDelta { arguments[index,default:""] += event[ModelField.delta.rawValue] as? String ?? "" }
            if type == .responseFunctionCallArgumentsDone { arguments[index]=event[ModelField.arguments.rawValue] as? String ?? "" }
            if type == .responseCompleted {
                complete=true
                if let response=event[ModelField.response.rawValue] as? [String:Any] { finalItems=response[ModelField.output.rawValue] as? [[String:Any]] }
            }
        case .openAI:
            for choice in event[ModelField.choices.rawValue] as? [[String:Any]] ?? [] where (choice[ModelField.index.rawValue] as? Int ?? 0)==0 {
                if let reason=choice[ModelField.finishReason.rawValue] as? String {
                    guard [ModelStopReason.stop,.toolCalls].contains(where: { $0.rawValue == reason }) else { throw WorkspaceError.invalid("Model turn ended before completion: \(reason)") }
                    complete=true
                }
                if let delta=choice[ModelField.delta.rawValue] as? [String:Any] {
                    for call in delta[ModelField.toolCalls.rawValue] as? [[String:Any]] ?? [] {
                        guard let index=call[ModelField.index.rawValue] as? Int,index>=0,index<32 else { throw WorkspaceError.invalid("Invalid tool-call index") }
                        var item=items[index] ?? [:]
                        if let id=call[ModelField.id.rawValue] as? String { item[ModelField.id.rawValue]=id }
                        if let function=call[ModelField.function.rawValue] as? [String:Any] {
                            if let name=function[ModelField.name.rawValue] as? String { item[ModelField.name.rawValue]=(item[ModelField.name.rawValue] as? String ?? "")+name }
                            arguments[index,default:""] += function[ModelField.arguments.rawValue] as? String ?? ""
                        }
                        items[index]=item
                    }
                }
            }
        case .anthropic:
            let type=(event[ModelField.type.rawValue] as? String).flatMap(ModelStreamEvent.init(rawValue:)),index=event[ModelField.index.rawValue] as? Int ?? 0
            if type == .contentBlockStart,let block=event[ModelField.contentBlock.rawValue] as? [String:Any] { items[index]=block }
            if type == .contentBlockDelta,let delta=event[ModelField.delta.rawValue] as? [String:Any] {
                switch (delta[ModelField.type.rawValue] as? String).flatMap(ModelStreamEvent.init(rawValue:)) {
                case .inputJsonDelta: arguments[index,default:""] += delta[ModelField.partialJson.rawValue] as? String ?? ""
                case .textDelta: append(delta[ModelField.text.rawValue] as? String ?? "",field:.text,index:index)
                case .thinkingDelta: append(delta[ModelField.thinking.rawValue] as? String ?? "",field:.thinking,index:index)
                case .signatureDelta: append(delta[ModelField.signature.rawValue] as? String ?? "",field:.signature,index:index)
                default:break
                }
            }
            if type == .messageDelta,let delta=event[ModelField.delta.rawValue] as? [String:Any],let reason=delta[ModelField.stopReason.rawValue] as? String {
                guard [ModelStopReason.endTurn,.toolUse,.stopSequence].contains(where: { $0.rawValue == reason }) else { throw WorkspaceError.invalid("Model turn ended before completion: \(reason)") }
            }
            if type == .contentBlockStop { closedBlocks.insert(index) }
            if type == .messageStop { complete=true }
        }
        guard items.count<=32,arguments.values.allSatisfy({$0.utf8.count<=131_072}) else { throw WorkspaceError.invalid("Too many or oversized tool calls") }
        return events
    }
    private mutating func append(_ value:String,field:ModelField,index:Int) {
        guard var item=items[index] else { return }; item[field.rawValue]=(item[field.rawValue] as? String ?? "")+value; items[index]=item
    }
    public func finish() throws -> [ModelEvent] {
        guard complete else { throw WorkspaceError.invalid("Model stream ended before a complete turn; no actions were executed.") }
        if style == .anthropic,items.contains(where:{($0.value[ModelField.type.rawValue] as? String).flatMap(ModelItemType.init(rawValue:)) == .toolUse && !closedBlocks.contains($0.key)}) {
            throw WorkspaceError.invalid("Claude tool block did not finish")
        }
        var native=finalItems ?? items.keys.sorted().compactMap { items[$0] }
        if finalItems==nil {
            for (offset,index) in items.keys.sorted().enumerated() {
                if let json=arguments[index],!json.isEmpty {
                    if style == .anthropic { native[offset][ModelField.input.rawValue]=try JSONSerialization.jsonObject(with:Data(json.utf8)) }
                    else { native[offset][ModelField.arguments.rawValue]=json }
                }
            }
        }
        var result:[ModelEvent]=[],seen=Set<String>()
        for item in native {
            let type=(item[ModelField.type.rawValue] as? String).flatMap(ModelItemType.init(rawValue:))
            guard style == .openAI || type == .functionCall || type == .toolUse else { continue }
            let id=item[style == .responses ? ModelField.callId.rawValue:ModelField.id.rawValue] as? String ?? ""
            let name=item[ModelField.name.rawValue] as? String ?? ""
            guard !id.isEmpty,!name.isEmpty,seen.insert(id).inserted else { throw WorkspaceError.invalid("Missing or duplicate tool-call identity") }
            let value:Any
            if style == .anthropic { value=item[ModelField.input.rawValue] ?? [:] }
            else {
                guard let json=item[ModelField.arguments.rawValue] as? String,json.utf8.count<=131_072 else { throw WorkspaceError.invalid("Missing tool arguments") }
                value=try JSONSerialization.jsonObject(with:Data(json.utf8))
            }
            let data=try JSONSerialization.data(withJSONObject:value,options:.fragmentsAllowed)
            guard data.count<=131_072,case .object(let object)=try JSONDecoder().decode(ActionValue.self,from:data) else { throw WorkspaceError.invalid("Tool arguments must be a JSON object") }
            result.append(.toolCall(ActionCall(id:id,name:name,arguments:object)))
        }
        if style != .openAI,!native.isEmpty {
            let data=try JSONSerialization.data(withJSONObject:native)
            guard data.count<=4*1024*1024 else { throw WorkspaceError.invalid("Provider continuation exceeds 4 MiB") }
            result.append(.providerItems(format:style,items:try JSONDecoder().decode([ActionValue].self,from:data)))
        }
        return result
    }
}
