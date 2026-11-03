import Foundation
import StingProtocol

/// All side effects need host authorization based on our registration, never model-supplied flags.
public actor ActionRegistry {
    public typealias Handler=@Sendable ([String:ActionValue],ActionContext) async throws -> ActionValue
    public typealias Preflight=@Sendable ([String:ActionValue],ActionContext) async throws -> Void
    public typealias Authorizer=@Sendable (ActionSpec,ActionCall,ActionContext) async -> Bool
    private struct Entry:Sendable { let spec:ActionSpec; let preflight:Preflight; let handler:Handler }
    private var entries:[String:Entry]=[:]
    private let authorize:Authorizer
    private struct Pending:Sendable { let fingerprint:Data; let task:Task<ActionResult,Never> }
    private struct Completed:Sendable { let fingerprint:Data; let result:ActionResult }
    private var pending:[String:Pending]=[:]
    private var completed:[String:Completed]=[:]
    private var order:[String]=[]
    public init(authorize:@escaping Authorizer={ spec,_,_ in spec.effect == .read }) { self.authorize=authorize }
    public func register(_ spec:ActionSpec,validate:@escaping Preflight={_,_ in},handler:@escaping Handler) throws {
        guard !spec.name.isEmpty,spec.name.count<=64,spec.name.allSatisfy({$0.isASCII && ($0.isLetter || $0.isNumber || $0=="_")}),entries[spec.name]==nil else { throw WorkspaceError.invalid("Duplicate or invalid action name: \(spec.name)") }
        entries[spec.name]=Entry(spec:spec,preflight:validate,handler:handler)
    }
    public func catalog()->[ActionSpec] { entries.values.map(\.spec).sorted { $0.name<$1.name } }
    public func invoke(_ call:ActionCall,context:ActionContext) async -> ActionResult {
        let encoder=JSONEncoder(); encoder.outputFormatting=[.sortedKeys]
        guard let encoded=try? encoder.encode(call),!call.id.isEmpty else { return ActionResult(callID:call.id,content:.string("Invalid call ID or arguments"),isError:true) }
        let fingerprint=encoded+Data((context.workspaceID+"\0"+(context.ownerID ?? "")).utf8)
        if let value=completed[call.id] {
            return value.fingerprint==fingerprint ? value.result:ActionResult(callID:call.id,content:.string("Call ID reused with different arguments"),isError:true)
        }
        if let value=pending[call.id] {
            guard value.fingerprint==fingerprint else { return ActionResult(callID:call.id,content:.string("Call ID reused with different arguments"),isError:true) }
            return await withTaskCancellationHandler { await value.task.value } onCancel: { value.task.cancel() }
        }
        let task=Task { await execute(call,context:context) }
        pending[call.id]=Pending(fingerprint:fingerprint,task:task)
        let result=await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        pending.removeValue(forKey:call.id); completed[call.id]=Completed(fingerprint:fingerprint,result:result)
        order.append(call.id)
        if order.count>512 { completed.removeValue(forKey:order.removeFirst()) }
        return result
    }
    public func cancel(_ callID:String) { pending[callID]?.task.cancel() }
    private func execute(_ call:ActionCall,context:ActionContext) async -> ActionResult {
        do {
            guard let entry=entries[call.name] else { throw WorkspaceError.invalid("Unknown action: \(call.name)") }
            guard try JSONEncoder().encode(call.arguments).count<=131_072 else { throw WorkspaceError.invalid("Action arguments exceed 128 KiB.") }
            try entry.spec.validate(call.arguments)
            try Task.checkCancellation()
            try await entry.preflight(call.arguments,context)
            guard await authorize(entry.spec,call,context) else {
                try Task.checkCancellation()
                return ActionResult(callID:call.id,content:.string("User declined this action. Do not retry without a new user request."),isError:true,failure:.denied)
            }
            try Task.checkCancellation()
            try await entry.preflight(call.arguments,context)
            let result=try await entry.handler(call.arguments,context)
            guard try JSONEncoder().encode(result).count<=1_048_576 else { throw WorkspaceError.invalid("Action output exceeds 1 MiB.") }
            return ActionResult(callID:call.id,content:result)
        } catch { return ActionResult(callID:call.id,content:.string(error.localizedDescription),isError:true,failure:error is CancellationError ? .cancelled:.failed) }
    }
}

public extension WorkspaceEngine {
    func actionRegistry(authorize:@escaping ActionRegistry.Authorizer={ spec,_,_ in spec.effect == .read }) async throws -> ActionRegistry {
        let registry=ActionRegistry(authorize:authorize)
        let scope:ActionRegistry.Preflight={ args,context in
            guard let id=args[ActionField.resourceID.rawValue]?.string else { throw WorkspaceError.invalid("Missing resource ID") }
            _=try await self.scopedResource(id,workspace:context.workspaceID)
            if let owner=context.ownerID { _=try await self.scopedResource(owner,workspace:context.workspaceID) }
        }
        try await registry.register(ActionSpec(name:BuiltinAction.resourceRead.rawValue,description:"Read one resource within the active workspace.",effect:.read,fields:[ActionField.resourceID.rawValue:.string]),validate:scope) { args,context in
            let node=try await self.scopedResource(args[ActionField.resourceID.rawValue]!.string!,workspace:context.workspaceID)
            let text=try await self.openDocument(node.id)?.originalText ?? node.content.text
            return .object([ActionField.id.rawValue:.string(node.id),ActionField.title.rawValue:.string(node.title),ActionField.content.rawValue:.string(String(text.prefix(32_768))),ActionField.truncated.rawValue:.bool(text.count>32_768),ActionField.output.rawValue:.string(String(node.output.prefix(32_768))),ActionField.status.rawValue:.string(node.status.rawValue)])
        }
        try await registry.register(ActionSpec(name:BuiltinAction.resourceRename.rawValue,description:"Rename a resource without moving or editing its file.",effect:.workspaceWrite,commandID:.rename,fields:[ActionField.resourceID.rawValue:.string,ActionField.title.rawValue:.string]),validate:scope) { args,context in
            let node=try await self.scopedResource(args[ActionField.resourceID.rawValue]!.string!,workspace:context.workspaceID)
            _=try await self.send(.rename(id:node.id,title:args[ActionField.title.rawValue]!.string!))
            return .object([ActionField.renamed.rawValue:.string(node.id)])
        }
        try await registry.register(ActionSpec(name:BuiltinAction.resourceRemove.rawValue,description:"Remove saved chats, notes, or completed command history by exact resource IDs obtained from resource_list. Submit the whole selection in one call for one undo. Rejects files, machines, workspaces, running work, and the current conversation branch. Returns the actual removed items; undo is available in Sting.",effect:.workspaceWrite,commandID:.remove,fields:[ActionField.resourceIDs.rawValue:.stringArray]),validate:{ args,context in
            _=try await self.removalPlan(args,context:context)
        }) { args,context in
            try await self.removeSavedResources(args,context:context)
        }
        try await registry.register(ActionSpec(name:BuiltinAction.fileEdit.rawValue,description:"Replace a text file after checking its original contents. Requires approval and supports undo.",effect:.fileWrite,commandID:.save,fields:[ActionField.resourceID.rawValue:.string,ActionField.originalText.rawValue:.string,ActionField.replacement.rawValue:.string]),validate:scope) { args,context in
            let node=try await self.scopedResource(args[ActionField.resourceID.rawValue]!.string!,workspace:context.workspaceID)
            guard let document=try await self.openDocument(node.id),document.originalText==args[ActionField.originalText.rawValue]!.string! else { throw WorkspaceError.invalid("The file changed; read it again before editing.") }
            _=try await self.saveDocument(document,text:args[ActionField.replacement.rawValue]!.string!)
            return .object([ActionField.saved.rawValue:.string(node.id)])
        }
        try await registry.register(ActionSpec(name:BuiltinAction.sshConnect.rawValue,description:"Start a real SSH check against a configured machine. Returns an operation ID; read its status to confirm completion.",effect:.network,commandID:.connect,fields:[ActionField.resourceID.rawValue:.string]),validate:scope) { args,context in
            let node=try await self.scopedResource(args[ActionField.resourceID.rawValue]!.string!,workspace:context.workspaceID)
            guard case .machine(let host)=node.content,!host.isLocal else { throw WorkspaceError.invalid("Select an SSH machine first.") }
            let id=try await self.send(.run(parentID:context.ownerID ?? node.id,command:"printf 'Connected to '; hostname; uname -s",directory:".",executionTargetID:node.id))
            return .object([ActionField.operationID.rawValue:.string(id ?? ""),ActionField.status.rawValue:.string("started")])
        }
        try await registry.register(ActionSpec(name:BuiltinAction.resourceList.rawValue,description:"List immediate children of a resource in the active workspace.",effect:.read,fields:[ActionField.resourceID.rawValue:.string]),validate:scope) { args,context in
            let node=try await self.scopedResource(args[ActionField.resourceID.rawValue]!.string!,workspace:context.workspaceID)
            let children=await self.snapshot().children(of:node.id)
            return .object([ActionField.children.rawValue:.array(children.prefix(300).map { .object([ActionField.id.rawValue:.string($0.id),ActionField.title.rawValue:.string($0.title),ActionField.kind.rawValue:.string($0.content.kind.rawValue),ActionField.status.rawValue:.string($0.status.rawValue)]) }),ActionField.truncated.rawValue:.bool(children.count>300)])
        }
        try await registry.register(ActionSpec(name:BuiltinAction.commandRun.rawValue,description:"Start a shell command on the resource's machine. Directory paths belong to that machine; use '.' for an SSH home directory. Requires approval. Returns an operation ID; read its status and output before claiming success.",effect:.process,fields:[ActionField.resourceID.rawValue:.string,ActionField.command.rawValue:.string,ActionField.directory.rawValue:.string]),validate:scope) { args,context in
            let target=try await self.commandTarget(args[ActionField.resourceID.rawValue]!.string!)
            let id=try await self.send(.shell(parentID:context.ownerID ?? args[ActionField.resourceID.rawValue]!.string!,command:args[ActionField.command.rawValue]!.string!,directory:args[ActionField.directory.rawValue]!.string!,executionTargetID:target))
            return .object([ActionField.operationID.rawValue:.string(id ?? ""),ActionField.status.rawValue:.string("started")])
        }
        return registry
    }
    func commandTarget(_ id:String) throws -> String? {
        let snapshot=snapshot(),index=WorkspaceIndex(snapshot)
        return CommandLocation.resolve(resourceID:id,index:index,localFallback:FileManager.default.homeDirectoryForCurrentUser.path).targetID
    }
    func scopedResource(_ id:String,workspace:String) throws -> ResourceNode {
        let snapshot=snapshot()
        guard let node=snapshot.node(id),id==workspace || snapshot.ancestors(of:id).contains(where:{$0.id==workspace}) else { throw WorkspaceError.invalid("Resource is outside the active workspace.") }
        return node
    }
}

private extension WorkspaceEngine {
    func removalPlan(_ args:[String:ActionValue],context:ActionContext) throws -> RemovalSelection {
        guard let ids=args[ActionField.resourceIDs.rawValue]?.strings else { throw WorkspaceError.invalid("Missing resource IDs.") }
        for id in ids { _=try scopedResource(id,workspace:context.workspaceID) }
        if let owner=context.ownerID { _=try scopedResource(owner,workspace:context.workspaceID) }
        let plan=try RemovalSelection(ids:ids,snapshot:snapshot())
        guard plan.nodes.count<=10_000 else { throw WorkspaceError.invalid("Select a smaller group to remove.") }
        guard !plan.nodes.contains(where:{$0.id==context.ownerID}) else { throw WorkspaceError.invalid("Cannot remove the conversation branch performing this action.") }
        for node in plan.nodes {
            guard node.status != .running else { throw WorkspaceError.invalid("Stop running work before removing it.") }
            switch node.content {
            case .workspace,.machine,.artifact,.textFile,.project,.directory:
                throw WorkspaceError.invalid("This action only removes saved chats, notes and inactive history. Use the workspace controls for files and machines.")
            default:break
            }
        }
        return plan
    }
    /// Validation and mutation share one actor turn, including after approval.
    func removeSavedResources(_ args:[String:ActionValue],context:ActionContext) throws -> ActionValue {
        try Task.checkCancellation()
        let plan=try removalPlan(args,context:context)
        let receipt:ActionValue = .object([
            ActionField.removed.rawValue:.array(plan.roots.map { .object([ActionField.id.rawValue:.string($0.id),ActionField.title.rawValue:.string($0.title),ActionField.kind.rawValue:.string($0.content.kind.rawValue)]) }),
            ActionField.totalCount.rawValue:.number(Double(plan.nodes.count)),ActionField.undoable.rawValue:.bool(true)
        ])
        _=try send(.removeMany(ids:Array(plan.selectedIDs)))
        return receipt
    }
}
