import Foundation
import StingProtocol

/// One action schema translated at each provider boundary.
public enum ToolWireFormat {
    public static func openAI(_ spec:ActionSpec)->ActionValue {
        .object(["type":.string("function"),"name":.string(spec.name),"description":.string(spec.description),"parameters":spec.inputSchema,"strict":.bool(true)])
    }
    public static func claude(_ spec:ActionSpec)->ActionValue {
        .object(["name":.string(spec.name),"description":.string(spec.description),"input_schema":spec.inputSchema])
    }
    public static func mcp(_ spec:ActionSpec)->ActionValue {
        .object(["name":.string(spec.name),"description":.string(spec.description),"inputSchema":spec.inputSchema])
    }
}
