import Foundation
import StingProtocol

private enum ColumnAction {
    static let description = """
        Add or replace a live column on a resource. definitionJSON is a JSON object with id, title, unit, display (number, sparkline or text), and source. Columns are shown in insertion order after the resource name; replacing an ID preserves its position.
        Text cell example: {"id":"greeting","title":"Greeting","unit":"","display":"text","source":{"text":{"value":"hello"}}}. This displays hello alongside the resource name without renaming it.
        Scripted text example: {"id":"branch","title":"Branch","unit":"","display":"text","source":{"collector":{"machineID":"EXACT_MACHINE_ID","script":"git branch --show-current","intervalSeconds":5}}}. Text stdout is capped at 4096 bytes and displayed on one line. Use an explicit directory in your script when inspecting a resource directory.
        Source examples: {"metric":{"column":"tokens","scope":"subtree"}} sums existing token usage on a branch;
        {"metric":{"column":"tps","scope":"subtree"}} shows current total tokens/second;
        {"sum":{"columnID":"gpu"}} sums descendant source columns with that ID and compatible units, converting their scales without counting intermediate sums twice;
        {"collector":{"machineID":"EXACT_MACHINE_ID","script":"printf 42","intervalSeconds":5}} runs a script on that machine and samples its one finite numeric stdout value for number/sparkline displays, or its text for text displays. For directory size use a real filesystem command and report the correct unit; never invent the value.
        Complete example: {"id":"gpu","title":"GPU","unit":"%","display":"sparkline","source":{"collector":{"machineID":"EXACT_MACHINE_ID","script":"GPU_READ_COMMAND","intervalSeconds":5}}}
        Recognized units have dimensions: W=J/s, Ws=W*s=J, Hz=1/s, B/s and tok/s are distinct rates, and percent scales to a dimensionless ratio. SI prefixes and binary byte prefixes convert automatically. A metric source cannot be labeled with a recognized incompatible unit. Opaque custom units such as USD, users, or containers are allowed and sum only with the identical label. Inspect the real machine first to choose a supported command; do not invent readings. Collectors run repeatedly until removed or the daemon stops; creating one requires process authorization. Definitions persist, but collectors pause on restart until explicitly reapplied. Use column_remove to stop/remove one. Read resource_read to inspect definitions, samples, errors and dimensional measurement reports.
        """
    static func definition(_ arguments: [String: ActionValue]) throws -> ComputedColumn {
        guard let json = arguments[ActionField.definitionJSON.rawValue]?.string else {
            throw WorkspaceError.invalid("Missing column definition.")
        }
        let column = try JSONDecoder().decode(ComputedColumn.self, from: Data(json.utf8))
        try column.validate()
        return column
    }
}

extension WorkspaceEngine {
    static func isPassiveColumnCall(_ call: ActionCall) -> Bool {
        guard call.name == BuiltinAction.columnSet.rawValue,
            let column = try? ColumnAction.definition(call.arguments)
        else { return false }
        if case .collector = column.source { return false }
        return true
    }
    func registerColumnActions(in registry: ActionRegistry) async throws {
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.columnSet.rawValue, description: ColumnAction.description,
                effect: .process,
                fields: [
                    ActionField.resourceID.rawValue: .string,
                    ActionField.definitionJSON.rawValue: .string,
                ]),
            validate: { args, context in
                guard let id = args[ActionField.resourceID.rawValue]?.string else {
                    throw WorkspaceError.invalid("Missing resource ID")
                }
                _ = try await self.scopedResource(id, workspace: context.workspaceID)
                let column = try ColumnAction.definition(args)
                if case .collector(let machineID, _, _) = column.source {
                    _ = try await self.scopedResource(machineID, workspace: context.workspaceID)
                }
            }
        ) { args, _ in
            let column = try ColumnAction.definition(args)
            let id = args[ActionField.resourceID.rawValue]!.string!
            try await self.configureColumn(column, resourceID: id)
            return .object([
                ActionField.resourceID.rawValue: .string(id),
                ActionField.columnID.rawValue: .string(column.id),
            ])
        }
        try await registry.register(
            ActionSpec(
                name: BuiltinAction.columnRemove.rawValue,
                description:
                    "Stop and remove one configured column by exact resource ID and column ID.",
                effect: .workspaceWrite,
                fields: [
                    ActionField.resourceID.rawValue: .string,
                    ActionField.columnID.rawValue: .string,
                ]),
            validate: { args, context in
                _ = try await self.scopedResource(
                    args[ActionField.resourceID.rawValue]!.string!, workspace: context.workspaceID)
            }
        ) { args, _ in
            try await self.removeColumn(
                args[ActionField.columnID.rawValue]!.string!,
                resourceID: args[ActionField.resourceID.rawValue]!.string!)
            return .object([
                ActionField.removed.rawValue: .string(args[ActionField.columnID.rawValue]!.string!)
            ])
        }
    }
}
