import Foundation
import StingProtocol

extension WorkspaceEngine {
    func prepareTaskVM(provider: TaskVMProvider, root: String, replyID: String) async throws -> TaskVMLease {
        if root != replyID {
            guard let lease = taskVMs[root] else {
                throw WorkspaceError.taskVMUnavailable
            }
            return lease
        }
        try Task.checkCancellation()
        guard let client = taskVMClients[provider] else {
            throw WorkspaceError.vmProviderConnectionRequired(provider.title)
        }
        // Obtain the handle even if Stop arrives while creation is in flight.
        let lease: TaskVMLease
        do { lease = try await Task.detached { try await client.create(runID: root) }.value }
        catch {
            throw WorkspaceError.vmCreationFailed(provider: provider.title, name: root.lowercased(), detail: error.localizedDescription)
        }
        taskVMs[root] = lease
        try Task.checkCancellation()
        try await client.waitUntilReady(id: lease.id)
        return lease
    }

    func releaseTaskVM(root: String) async {
        guard let lease = taskVMs.removeValue(forKey: root) else { return }
        await cancelOwnedDelegations(of: root)
        do { try await Task.detached { try await lease.client.destroy(id: lease.id) }.value }
        catch {
            if let index = state.nodes.firstIndex(where: { $0.id == root }) {
                state.nodes[index].output += "\nCouldn’t delete \(lease.client.provider.title) VM \(lease.id). The provider’s timeout still applies. \(error.localizedDescription)"
                await publish()
            }
        }
    }

    func isolatedActionRegistry(
        _ lease: TaskVMLease, authorize: @escaping ActionRegistry.Authorizer
    ) async throws -> ActionRegistry {
        let registry = ActionRegistry(authorize: authorize)
        try await registerDelegationActions(in: registry)
        let command = ActionField.command.rawValue
        try await registry.register(
            ActionSpec(name: BuiltinAction.commandRun.rawValue,
                description: "Run a Linux shell command in this task’s \(lease.client.provider.title) VM. Each call starts a new shell in the guest’s home and has a 60-second timeout. The team shares the guest filesystem.",
                effect: .process, fields: [command: .string]),
            validate: { args, _ in
                guard let value = args[command]?.string, !value.isEmpty,
                    value.utf8.count <= 65_536, !value.contains("\0") else {
                    throw WorkspaceError.invalidVMCommand
                }
            }
        ) { args, _ in
            try await lease.client.execute(id: lease.id, command: args[command]!.string!)
        }
        return registry
    }
}
