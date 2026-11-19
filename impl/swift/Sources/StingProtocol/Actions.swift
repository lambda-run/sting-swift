import Foundation

public indirect enum ActionValue: Codable, Sendable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([ActionValue])
    case object([String: ActionValue])
    case null
    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            self = .null
        } else if let v = try? value.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? value.decode(String.self) {
            self = .string(v)
        } else if let v = try? value.decode(Double.self) {
            self = .number(v)
        } else if let v = try? value.decode([ActionValue].self) {
            self = .array(v)
        } else {
            self = .object(try value.decode([String: ActionValue].self))
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .string(let v): try value.encode(v)
        case .number(let v): try value.encode(v)
        case .bool(let v): try value.encode(v)
        case .array(let v): try value.encode(v)
        case .object(let v): try value.encode(v)
        }
    }
    public var string: String? { if case .string(let v) = self { v } else { nil } }
    public var strings: [String]? {
        guard case .array(let values) = self else { return nil }
        let result = values.compactMap(\.string)
        return result.count == values.count ? result : nil
    }
}
public enum ActionEffect: String, Codable, Sendable {
    case read, workspaceWrite, fileWrite, process, network, ui
}
public struct ActionContext: Codable, Sendable {
    public enum Origin: String, Codable, Sendable { case keyboard, model, connector }
    public let workspaceID: String
    public let origin: Origin
    public let ownerID: String?
    /// Captured when the turn starts; a workspace-level tool argument must not
    /// accidentally move an SSH conversation back to the local machine.
    public let executionTargetID: String?
    public let approvalMode: ApprovalMode?
    public let conversationParentID: String?
    public init(
        workspaceID: String, origin: Origin, ownerID: String? = nil,
        executionTargetID: String? = nil, approvalMode: ApprovalMode? = nil,
        conversationParentID: String? = nil
    ) {
        self.workspaceID = workspaceID
        self.origin = origin
        self.ownerID = ownerID
        self.executionTargetID = executionTargetID
        self.approvalMode = approvalMode
        self.conversationParentID = conversationParentID
    }
}
public struct ActionCall: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let arguments: [String: ActionValue]
    public init(id: String, name: String, arguments: [String: ActionValue]) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}
public struct ActionResult: Codable, Sendable, Equatable {
    public enum Failure: String, Codable, Sendable { case denied, cancelled, failed }
    public let callID: String
    public let content: ActionValue
    public let isError: Bool
    public let failure: Failure?
    public init(
        callID: String, content: ActionValue, isError: Bool = false, failure: Failure? = nil
    ) {
        self.callID = callID
        self.content = content
        self.isError = isError
        self.failure = failure
    }
}
public struct ActionSpec: Codable, Sendable {
    public enum FieldType: String, Codable, Sendable { case string, number, boolean, stringArray }
    public let name: String
    public let description: String
    public let effect: ActionEffect
    public let commandID: CommandID?
    public let fields: [String: FieldType]
    public let optionalFields: [String: FieldType]?
    public init(
        name: String, description: String, effect: ActionEffect, commandID: CommandID? = nil,
        fields: [String: FieldType], optionalFields: [String: FieldType] = [:]
    ) {
        self.name = name
        self.description = description
        self.effect = effect
        self.commandID = commandID
        self.fields = fields
        self.optionalFields = optionalFields.isEmpty ? nil : optionalFields
    }
    public var inputSchema: ActionValue {
        var properties =
            fields.mapValues { type in
                type == .stringArray
                    ? .object([
                        "type": .string("array"), "items": .object(["type": .string("string")]),
                        "minItems": .number(1), "maxItems": .number(1000),
                    ])
                    : .object(["type": .string(type.rawValue)])
            } as [String: ActionValue]
        for (key, type) in optionalFields ?? [:] {
            var schema: [String: ActionValue] = [
                "type": .array([
                    .string(type == .stringArray ? "array" : type.rawValue), .string("null"),
                ])
            ]
            if type == .stringArray {
                schema["items"] = .object(["type": .string("string")])
                schema["minItems"] = .number(1)
                schema["maxItems"] = .number(1000)
            }
            properties[key] = .object(schema)
        }
        // Strict providers require every property, with null for optional values.
        return .object([
            "type": .string("object"), "properties": .object(properties),
            "required": .array(properties.keys.sorted().map(ActionValue.string)),
            "additionalProperties": .bool(false),
        ])
    }
    public func validate(_ values: [String: ActionValue]) throws {
        let optional = optionalFields ?? [:]
        guard Set(fields.keys).isSubset(of: Set(values.keys)),
            Set(values.keys).isSubset(of: Set(fields.keys).union(optional.keys))
        else {
            throw WorkspaceError.invalid(
                "Arguments do not match the registered schema for \(name).")
        }
        for (key, type) in fields.merging(optional, uniquingKeysWith: { required, _ in required }) {
            if optional[key] != nil, fields[key] == nil, values[key] == nil || values[key] == .null
            {
                continue
            }
            let valid: Bool
            switch (type, values[key]) {
            case (.string, .string), (.number, .number), (.boolean, .bool): valid = true
            case (.stringArray, .array(let items)):
                valid =
                    !items.isEmpty && items.count <= 1000
                    && items.allSatisfy { $0.string?.isEmpty == false }
            default: valid = false
            }
            guard valid else { throw WorkspaceError.invalid("Wrong argument type: \(key).") }
        }
    }
}
