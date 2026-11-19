import Foundation
import StingProtocol

/// Open identity at the UI/JSON boundary; feature code holds typed definitions.
public struct SettingID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

private enum SettingDiagnostic {
    static let duplicateID = "Duplicate setting ID"
    static let invalidID = "A setting ID must contain a namespace and name"
    static let invalidEdit = "This setting does not support that edit"
    static let unknownChoice = "Unknown setting choice"
    static let invalidNumber = "Setting value is outside its supported range"
}

public struct SettingGroup: Hashable, Sendable {
    public let id: SettingID
    public let title: String
    public let order: Int
    public let detail: String
    public init(id: SettingID, title: String, order: Int, detail: String = "") {
        self.id = id
        self.title = title
        self.order = order
        self.detail = detail
    }
    public static let general = SettingGroup(
        id: .init(rawValue: "settings.general"), title: "General", order: 0)
}
public struct SettingNumberControl: Sendable {
    public let range: ClosedRange<Double>
    public let step: Double
    public let unit: String
}
public enum SettingControl: Sendable {
    case toggle, choice
    case text(help: String)
    case number(SettingNumberControl)
    case action(CommandID)
}
public enum SettingEdit: Sendable {
    case toggle
    case select(String)
    case text(String)
    case adjust(Double)
    case reset
}
public struct SettingChoice: Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let selected: Bool
}
public struct SettingAccessory: Sendable {
    public let title: String
    public let command: CommandID
    public init(title: String, command: CommandID) {
        self.title = title
        self.command = command
    }
}
public struct SettingOption<Value: Sendable>: Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let value: Value
    public init(id: String, title: String, detail: String = "", value: Value) {
        self.id = id
        self.title = title
        self.detail = detail
        self.value = value
    }
}

/// A typed adapter into the existing document. Defaults come from UserSettings,
/// keeping the current file schema and migration behavior unchanged.
public struct SettingDefinition<Value: Codable & Equatable & Sendable>: Sendable {
    public let id: SettingID
    public let title: String
    public let searchAliases: [String]
    public let group: SettingGroup
    public let order: Int
    public let defaultValue: Value
    private let read: @Sendable (UserSettings) -> Value
    private let write: @Sendable (inout UserSettings, Value) -> Void
    private let validate: @Sendable (Value) throws -> Void

    public init(
        id: SettingID, title: String, group: SettingGroup = .general, order: Int = 0,
        searchAliases: [String] = [],
        read: @escaping @Sendable (UserSettings) -> Value,
        write: @escaping @Sendable (inout UserSettings, Value) -> Void,
        validate: @escaping @Sendable (Value) throws -> Void = { _ in }
    ) {
        self.id = id
        self.title = title
        self.group = group
        self.order = order
        self.searchAliases = searchAliases
        self.read = read
        self.write = write
        self.validate = validate
        defaultValue = read(UserSettings())
    }
    public func value(in settings: UserSettings) -> Value { read(settings) }
    public func set(_ value: Value, in settings: inout UserSettings) throws {
        try validate(value)
        write(&settings, value)
    }
    public func reset(in settings: inout UserSettings) throws {
        try set(defaultValue, in: &settings)
    }
    public func encodedValue(in settings: UserSettings) throws -> Data {
        try JSONEncoder().encode(read(settings))
    }
    public func setJSON(_ data: Data, in settings: inout UserSettings) throws {
        try set(JSONDecoder().decode(Value.self, from: data), in: &settings)
    }

    public func choices(_ options: [SettingOption<Value>], detail: String = "")
        -> AnySettingDefinition
    {
        AnySettingDefinition(
            id: id, title: title, detail: detail, group: group, order: order,
            searchAliases: searchAliases,
            control: .choice, accessory: nil,
            label: { settings in options.first { $0.value == read(settings) }?.title ?? title },
            choices: { settings in
                options.map {
                    SettingChoice(
                        id: $0.id, title: $0.title, detail: $0.detail,
                        selected: $0.value == read(settings))
                }
            },
            edit: { edit, settings in
                switch edit {
                case .reset: try reset(in: &settings)
                case .select(let id):
                    guard let option = options.first(where: { $0.id == id }) else {
                        throw WorkspaceError.invalid(SettingDiagnostic.unknownChoice)
                    }
                    try set(option.value, in: &settings)
                case .toggle, .adjust, .text: throw WorkspaceError.invalid(SettingDiagnostic.invalidEdit)
                }
            })
    }
}

public extension SettingDefinition where Value == Bool {
    func toggle(on: String = "On", off: String = "Off", accessory: SettingAccessory? = nil, detail: String = "")
        -> AnySettingDefinition
    {
        AnySettingDefinition(
            id: id, title: title, detail: detail, group: group, order: order, searchAliases: searchAliases,
            control: .toggle, accessory: accessory,
            toggleValue: { read($0) },
            label: { read($0) ? on : off }, choices: { _ in [] },
            edit: { edit, settings in
                switch edit {
                case .toggle: try set(!read(settings), in: &settings)
                case .reset: try reset(in: &settings)
                case .select, .adjust, .text: throw WorkspaceError.invalid(SettingDiagnostic.invalidEdit)
                }
            })
    }
}

public extension SettingDefinition where Value == String {
    func text(help: String = "") -> AnySettingDefinition {
        AnySettingDefinition(
            id: id, title: title, group: group, order: order, searchAliases: searchAliases,
            control: .text(help: help), accessory: nil,
            label: { read($0) }, choices: { _ in [] },
            edit: { edit, settings in
                switch edit {
                case .reset: try reset(in: &settings)
                case .text(let value): try set(value, in: &settings)
                case .toggle, .select, .adjust:
                    throw WorkspaceError.invalid(SettingDiagnostic.invalidEdit)
                }
            })
    }
}

public extension SettingDefinition where Value == Double {
    func number(
        range: ClosedRange<Double>, step: Double, unit: String,
        format: @escaping @Sendable (Double) -> String
    ) -> AnySettingDefinition {
        let control = SettingNumberControl(range: range, step: step, unit: unit)
        return AnySettingDefinition(
            id: id, title: title, group: group, order: order, searchAliases: searchAliases,
            control: .number(control), accessory: nil,
            numberValue: { read($0) },
            label: { format(read($0)) }, choices: { _ in [] },
            edit: { edit, settings in
                switch edit {
                case .reset: try reset(in: &settings)
                case .adjust(let steps):
                    guard steps.isFinite, step.isFinite, step > 0 else {
                        throw WorkspaceError.invalid(SettingDiagnostic.invalidNumber)
                    }
                    let proposed = read(settings) + steps * step
                    let bounded = min(range.upperBound, max(range.lowerBound, proposed))
                    try set(bounded, in: &settings)
                case .toggle, .select, .text: throw WorkspaceError.invalid(SettingDiagnostic.invalidEdit)
                }
            })
    }
}

/// Type erasure belongs at the generic UI boundary, not in feature consumers.
public struct AnySettingDefinition: Sendable {
    public let detail: String
    public let id: SettingID
    public let title: String
    public let searchAliases: [String]
    public let group: SettingGroup
    public let order: Int
    public let control: SettingControl
    public let accessory: SettingAccessory?
    private let label: @Sendable (UserSettings) -> String
    private let options: @Sendable (UserSettings) -> [SettingChoice]
    private let edit: @Sendable (SettingEdit, inout UserSettings) throws -> Void
    private let readToggle: (@Sendable (UserSettings) -> Bool)?
    private let readNumber: (@Sendable (UserSettings) -> Double)?
    fileprivate init(
        id: SettingID, title: String, detail: String = "", group: SettingGroup, order: Int,
        searchAliases: [String], control: SettingControl, accessory: SettingAccessory?,
        toggleValue: (@Sendable (UserSettings) -> Bool)? = nil,
        numberValue: (@Sendable (UserSettings) -> Double)? = nil,
        label: @escaping @Sendable (UserSettings) -> String,
        choices: @escaping @Sendable (UserSettings) -> [SettingChoice],
        edit: @escaping @Sendable (SettingEdit, inout UserSettings) throws -> Void
    ) {
        self.detail = detail
        self.id = id
        self.title = title
        self.group = group
        self.order = order
        self.searchAliases = searchAliases
        self.control = control
        self.accessory = accessory
        self.label = label
        options = choices
        self.edit = edit
        readToggle = toggleValue
        readNumber = numberValue
    }
    /// A system action has live status, not a value persisted in settings.json.
    public static func action(
        id: SettingID, title: String, detail: String, group: SettingGroup,
        order: Int, searchAliases: [String], command: CommandID,
        label: String
    ) -> Self {
        Self(
            id: id, title: title, detail: detail, group: group, order: order,
            searchAliases: searchAliases, control: .action(command), accessory: nil,
            label: { _ in label }, choices: { _ in [] },
            edit: { _, _ in
                throw WorkspaceError.invalid(SettingDiagnostic.invalidEdit)
            })
    }

    public func matches(_ query: String) -> Bool {
        SearchQuery(query).score(
            title: title, keywords: [group.title, id.rawValue] + searchAliases) != nil
    }
    public func label(in settings: UserSettings) -> String { label(settings) }
    public func toggleValue(in settings: UserSettings) -> Bool? { readToggle?(settings) }
    public func numberValue(in settings: UserSettings) -> Double? { readNumber?(settings) }
    public func choices(in settings: UserSettings) -> [SettingChoice] { options(settings) }
    public func apply(_ edit: SettingEdit, in settings: inout UserSettings) throws {
        try self.edit(edit, &settings)
    }
}

/// Registry order is presentation order. Extensions may contribute descriptors;
/// loading arbitrary executable plugins is deliberately not implemented here.
public struct SettingsRegistry: Sendable {
    public let definitions: [AnySettingDefinition]
    public let groups: [SettingGroup]
    private let indexed: [SettingID: AnySettingDefinition]
    public init(_ definitions: [AnySettingDefinition]) throws {
        var indexed: [SettingID: AnySettingDefinition] = [:]
        for definition in definitions {
            let parts = definition.id.rawValue.split(
                separator: ".", omittingEmptySubsequences: false)
            guard parts.count >= 2, parts.allSatisfy({ !$0.isEmpty }) else {
                throw WorkspaceError.invalid(SettingDiagnostic.invalidID)
            }
            guard indexed[definition.id] == nil else {
                throw WorkspaceError.invalid(SettingDiagnostic.duplicateID)
            }
            indexed[definition.id] = definition
        }
        groups = Array(Set(definitions.map(\.group))).sorted {
            $0.order == $1.order ? $0.id.rawValue < $1.id.rawValue : $0.order < $1.order
        }
        self.definitions = definitions.enumerated().sorted {
            if $0.element.group.order != $1.element.group.order {
                return $0.element.group.order < $1.element.group.order
            }
            if $0.element.order != $1.element.order { return $0.element.order < $1.element.order }
            return $0.offset < $1.offset
        }.map(\.element)
        self.indexed = indexed
    }
    public subscript(id: SettingID) -> AnySettingDefinition? { indexed[id] }
    /// A query searches every category; clearing it restores the chosen category.
    public func definitions(in group: SettingGroup?, matching text: String = "")
        -> [AnySettingDefinition]
    {
        let query = SearchQuery(text)
        return definitions.filter { definition in
            if query.isEmpty { return group == nil || definition.group == group }
            return query.score(
                title: definition.title,
                keywords: [definition.group.title, definition.id.rawValue]
                    + definition.searchAliases) != nil
        }
    }
    public func accessory(for command: CommandID) -> SettingAccessory? {
        definitions.compactMap(\.accessory).first { $0.command == command }
    }
}
