import Foundation

public indirect enum ActionValue:Codable,Sendable,Equatable {
    case string(String), number(Double), bool(Bool), array([ActionValue]), object([String:ActionValue]), null
    public init(from decoder:any Decoder) throws {
        let value=try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let v=try? value.decode(Bool.self) { self = .bool(v) }
        else if let v=try? value.decode(String.self) { self = .string(v) }
        else if let v=try? value.decode(Double.self) { self = .number(v) }
        else if let v=try? value.decode([ActionValue].self) { self = .array(v) }
        else { self = .object(try value.decode([String:ActionValue].self)) }
    }
    public func encode(to encoder:any Encoder) throws {
        var value=encoder.singleValueContainer()
        switch self { case .null:try value.encodeNil(); case .string(let v):try value.encode(v); case .number(let v):try value.encode(v); case .bool(let v):try value.encode(v); case .array(let v):try value.encode(v); case .object(let v):try value.encode(v) }
    }
    public var string:String? { if case .string(let v)=self { v } else { nil } }
    public var strings:[String]? {
        guard case .array(let values)=self else { return nil }
        let result=values.compactMap(\.string)
        return result.count==values.count ? result:nil
    }
}
public enum ActionEffect:String,Codable,Sendable { case read,workspaceWrite,fileWrite,process,network,ui }
public struct ActionContext:Sendable {
    public enum Origin:Sendable { case keyboard,model,connector }
    public let workspaceID:String
    public let origin:Origin
    public let ownerID:String?
    public init(workspaceID:String,origin:Origin,ownerID:String?=nil) { self.workspaceID=workspaceID; self.origin=origin; self.ownerID=ownerID }
}
public struct ActionCall:Codable,Sendable,Equatable {
    public let id:String
    public let name:String
    public let arguments:[String:ActionValue]
    public init(id:String,name:String,arguments:[String:ActionValue]) { self.id=id; self.name=name; self.arguments=arguments }
}
public struct ActionResult:Codable,Sendable,Equatable {
    public enum Failure:String,Codable,Sendable { case denied,cancelled,failed }
    public let callID:String
    public let content:ActionValue
    public let isError:Bool
    public let failure:Failure?
    public init(callID:String,content:ActionValue,isError:Bool=false,failure:Failure?=nil) { self.callID=callID; self.content=content; self.isError=isError; self.failure=failure }
}
public struct ActionSpec:Codable,Sendable {
    public enum FieldType:String,Codable,Sendable { case string,number,boolean,stringArray }
    public let name:String
    public let description:String
    public let effect:ActionEffect
    public let commandID:CommandID?
    public let fields:[String:FieldType]
    public init(name:String,description:String,effect:ActionEffect,commandID:CommandID?=nil,fields:[String:FieldType]) {
        self.name=name; self.description=description; self.effect=effect; self.commandID=commandID; self.fields=fields
    }
    public var inputSchema:ActionValue {
        .object(["type":.string("object"),"properties":.object(fields.mapValues { type in
            type == .stringArray
                ? .object(["type":.string("array"),"items":.object(["type":.string("string")]),"minItems":.number(1),"maxItems":.number(1000)])
                : .object(["type":.string(type.rawValue)])
        }),"required":.array(fields.keys.sorted().map(ActionValue.string)),"additionalProperties":.bool(false)])
    }
    public func validate(_ values:[String:ActionValue]) throws {
        guard Set(values.keys)==Set(fields.keys) else { throw WorkspaceError.invalid("Arguments do not match the registered schema for \(name).") }
        for (key,type) in fields {
            let valid:Bool
            switch (type,values[key]) {
            case (.string,.string),(.number,.number),(.boolean,.bool):valid=true
            case (.stringArray,.array(let items)):
                valid = !items.isEmpty && items.count<=1000 && items.allSatisfy { $0.string?.isEmpty == false }
            default:valid=false
            }
            guard valid else { throw WorkspaceError.invalid("Wrong argument type: \(key).") }
        }
    }
}
