import Foundation

/// Portable request preferences; adapters translate these, never the UI.
public struct InferenceOptions:Codable,Equatable,Sendable {
    public var effort:ReasoningEffort?
    public var speed:InferenceSpeed?
    public init(effort:ReasoningEffort?=nil,speed:InferenceSpeed?=nil) { self.effort=effort; self.speed=speed }
}
public enum ReasoningEffort:String,Codable,CaseIterable,Sendable {
    case none,minimal,low,medium,high,xhigh,max
    public var title:String { switch self { case .xhigh:"Extra high"; default:rawValue.capitalized } }
}
public enum InferenceSpeed:String,Codable,CaseIterable,Sendable {
    case standard,fast
    public var title:String { rawValue.capitalized }
}
