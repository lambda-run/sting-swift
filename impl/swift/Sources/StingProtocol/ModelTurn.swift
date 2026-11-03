import Foundation

/// Portable turns, with optional provider-owned continuation items that are never rendered as text.
public struct ModelTurn:Codable,Sendable,Equatable {
    public let role:MessageRole
    public let content:String
    public let toolCalls:[ActionCall]
    public let toolResults:[ActionResult]
    public let providerFormat:ProviderFormat?
    public let providerItems:[ActionValue]?
    public init(role:MessageRole,content:String="",toolCalls:[ActionCall]=[],toolResults:[ActionResult]=[],providerFormat:ProviderFormat?=nil,providerItems:[ActionValue]?=nil) {
        self.role=role; self.content=content; self.toolCalls=toolCalls; self.toolResults=toolResults
        self.providerFormat=providerFormat; self.providerItems=providerItems
    }
}

public enum ResourceViewKind:String,CaseIterable,Codable,Sendable { case automatic,text,markdown,image,hex,chart }

public struct HostRequest:Codable,Sendable,Identifiable {
    public enum Kind:Codable,Sendable {
        case approval(spec:ActionSpec,call:ActionCall,workspaceID:String)
        case present(resourceID:String,view:ResourceViewKind)
    }
    public let id:String
    public let operationID:String
    public let kind:Kind
    public init(id:String=UUID().uuidString,operationID:String,kind:Kind) { self.id=id; self.operationID=operationID; self.kind=kind }
}
