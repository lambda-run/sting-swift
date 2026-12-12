import Foundation
import StingProtocol

/// One action schema translated at each provider boundary.
public enum ToolWireFormat {
    public static func openAI(_ spec: ActionSpec) -> ActionValue {
        .object([
            ModelField.type.rawValue: .string(ModelItemType.function.rawValue),
            ModelField.name.rawValue: .string(spec.name),
            ModelField.description.rawValue: .string(spec.description),
            ModelField.parameters.rawValue: spec.inputSchema,
            ModelField.strict.rawValue: .bool(spec.serverSchema == nil),
        ])
    }
    public static func claude(_ spec: ActionSpec) -> ActionValue {
        .object([
            ModelField.name.rawValue: .string(spec.name),
            ModelField.description.rawValue: .string(spec.description),
            ModelField.inputSchema.rawValue: spec.inputSchema,
        ])
    }
    public static func mcp(_ spec: ActionSpec) -> ActionValue {
        .object([
            ModelField.name.rawValue: .string(spec.name),
            ModelField.description.rawValue: .string(spec.description),
            ModelField.mcpInputSchema.rawValue: spec.inputSchema,
        ])
    }
}
