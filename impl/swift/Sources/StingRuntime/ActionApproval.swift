import Foundation
import StingProtocol
import StingProviders

extension WorkspaceEngine {
    public func configureRiskClassifier(id: String, classifier: any ActionRiskClassifying) {
        riskClassifiers[id] = classifier
    }

    func configureDecisionService(id: String, endpoint: ProxyEndpoint) {
        // Only reuse API keys at the provider's exact origin. ChatGPT OAuth and
        // third-party proxy credentials must never be sent to a different service.
        let url = URL(string: endpoint.baseURL)
        if endpoint.model == GeminiDecisionClient.modelID,
            let classifier = try? GeminiActionRiskClassifier(endpoint: endpoint)
        {
            riskClassifiers[id] = classifier
        } else if endpoint.authentication == .apiKey, !endpoint.apiKey.isEmpty,
            url?.scheme == "https", url?.host == "api.openai.com", url?.path == "/v1"
        {
            riskClassifiers[id] = OpenAIActionRiskClassifier(apiKey: endpoint.apiKey)
        } else {
            riskClassifiers[id] = nil
        }
    }

    func assessAction(
        spec: ActionSpec, call: ActionCall, context: ActionContext, providerID: String,
        model: any ModelProvider, userRequest: String
    ) async -> ActionRiskDecision {
        if Task.isCancelled { return .review("Operation cancelled") }
        let snapshot = snapshot(), index = WorkspaceIndex(snapshot)
        let resourceID = call.arguments[ActionField.resourceID.rawValue]?.string
        let target: String?
        do {
            target =
                try resourceID.map { try commandTarget($0, context: context) }
                ?? context.executionTargetID
        } catch { return .review("Execution target could not be resolved") }
        let resource = resourceID.flatMap { index.node($0) }
        let remote =
            resource?.remoteFileSource != nil
            || (target.flatMap { snapshot.node($0) }.map { !$0.content.isLocalMachine } ?? false)
        // Known remote writes and network effects can never be downgraded by AI.
        if spec.effect == .network || call.name == BuiltinAction.resourceRemove.rawValue
            || (remote && [.process, .fileWrite].contains(spec.effect))
        {
            return .review("External effect or remote mutation requires approval")
        }
        let arguments: String
        do {
            arguments = String(
                decoding: try WireCodec.encoder().encode(call.arguments), as: UTF8.self)
        } catch { return .review("Action arguments could not be encoded") }
        guard arguments.utf8.count <= 32_768 else {
            return .review("Action exceeds classifier context limit")
        }
        let input = """
            User request (intent only): \(String(userRequest.prefix(4096)))
            Action: \(call.name)
            Declared effect: \(spec.effect.rawValue)
            Target: \(target ?? "local workspace")
            Remote: \(remote)
            Resource: \(resource?.title ?? "none")
            Resource content: \(String((resource?.content.text ?? "").prefix(4096)))
            Arguments: \(arguments)
            """
        let classifier: any ActionRiskClassifying
        if let service = riskClassifiers[ConnectionRole.decision.routingID] {
            classifier = service
        } else if let decisionModel = defaultDecisionModel() {
            classifier = ModelActionRiskClassifier(model: decisionModel)
        } else {
            classifier = riskClassifiers[providerID] ?? ModelActionRiskClassifier(model: model)
        }
        do {
            let result = try await classifier.classify(input)
            try Task.checkCancellation()
            return result
        } catch {
            return .review(
                "Classifier unavailable or returned an invalid decision; manual approval required")
        }
    }

    func recordRisk(_ decision: ActionRiskDecision, call: ActionCall, owner: String) async {
        // Store with the concrete call, rather than reusing an approval for a later action.
        await updateActionRisk(decision, callID: call.id, owner: owner)
    }
}
