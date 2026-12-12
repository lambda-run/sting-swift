import Foundation
import StingProtocol
import StingProviders

private enum ProgressDiagnostic {
    static let maximumBudget = " The run reached its maximum budget."
    static let startNewMessage = " Start a new message to continue."
    static let reviewUnavailable = " The decision model could not review an increase."
    static let repeating = "The decision model stopped the run after detecting repeated actions without new results. Action results are saved."
    static let drifting = "The decision model stopped the run after detecting work drifting from the request. Action results are saved."
    static let stoppedAtReview = "The run stopped after a progress review."
    static let insufficientEvidence = " The decision model found insufficient evidence to continue."
    static func roundLimit(_ count: Int) -> String {
        "Stopped after \(count) model rounds."
    }
    static func callLimit(_ count: Int) -> String {
        "Stopped before exceeding \(count) tool calls."
    }
}

/// Execution evidence only. Tool output is deliberately excluded from host instructions.
/// This prompts a reassessment; it does not pretend to infer semantic progress from tool names.
struct AgentProgress: Sendable {
    static let instructions = """
        Keep the user's requested outcome and observable completion criteria in view.
        Before acting, identify the uncertainty or blocker the next action will resolve.
        Prefer the smallest action that supplies decisive evidence or delivers the outcome.
        Ask yourself: does this advance the goal, or is it easier adjacent work? Is another
        read, retry, optimization, or test likely to change a decision? If not, change strategy.
        Separate required work from optional improvements. Do not expand scope to avoid a blocker.
        When blocked, distinguish a missing permission from a technical obstacle. Respect all
        existing authorization boundaries. Delegate only if authorized and genuinely independent.
        Before finishing, compare the requested outcome with verified evidence and name remaining
        gaps. Give concise decisions and evidence, not private chain-of-thought. A checkpoint is
        a request to reassess, not proof that the preceding work was wasteful.
        """
    private(set) var rounds = 0
    private(set) var actions = 0
    private(set) var failures = 0
    private var fingerprints: [Data: Int] = [:]
    private var repeated = false
    private var recent: [Observation] = []
    private var previousOutcomes: [Int: String] = [:]
    private var latestUpdate = ""
    private let collectsReviewEvidence: Bool

    init(collectsReviewEvidence: Bool = true) {
        self.collectsReviewEvidence = collectsReviewEvidence
    }

    private struct Observation: Sendable {
        let name: String
        let action: Int
        let outcome: String
        let resultChanged: Bool?
        let status: String
    }

    mutating func record(calls: [ActionCall], results: [ActionResult], update: String = "") {
        rounds += 1
        actions += calls.count
        failures = results.filter(\.isError).count
        repeated = false
        if !update.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            latestUpdate = String(update.prefix(1200))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for (call, result) in zip(calls, results) {
            // IDs vary between attempts and must not hide an unchanged retry.
            struct Signature: Encodable {
                let name: String
                let arguments: [String: ActionValue]
            }
            let signature = Signature(name: call.canonical.name, arguments: call.arguments)
            guard let key = try? encoder.encode(signature) else { continue }
            let previous = fingerprints[key]
            let action = previous ?? fingerprints.count + 1
            fingerprints[key] = action
            repeated = repeated || previous != nil
            guard collectsReviewEvidence else { continue }
            var content = result.content
            if case .object(var fields) = content, BuiltinAction.resolve(call.name) == .commandRun {
                // Starting the same command again creates a fresh operation receipt.
                fields.removeValue(forKey: ActionField.operationID.rawValue)
                content = .object(fields)
            }
            guard let output = try? encoder.encode(content) else { continue }
            let status = result.failure?.rawValue ?? (result.isError ? "failed" : "returned")
            let outcome = status + ":" + ContentDigest.sha256Hex(output)
            let changed = previousOutcomes.updateValue(outcome, forKey: action).map { $0 != outcome }
            recent.append(Observation(
                name: String(call.name.prefix(80)), action: action, outcome: outcome,
                resultChanged: changed, status: status))
        }
        if recent.count > 16 { recent.removeFirst(recent.count - 16) }
    }

    var cycleLength: Int? {
        for length in 1...4 where recent.count >= length * 3 {
            let start = recent.count - length * 3
            if (start..<(recent.count - length)).allSatisfy({ index in
                recent[index].action == recent[index + length].action
                    && recent[index].outcome == recent[index + length].outcome
            }) { return length }
        }
        return nil
    }

    func reviewInput(
        goal: String, trigger: String, modelRounds: Int, proposed: [ActionCall]
    ) throws -> String {
        struct ActionEvidence: Encodable {
            let action: Int
            let tool, status: String
            let resultChanged: Bool?
        }
        struct Evidence: Encodable {
            let goal, trigger, agentUpdate: String
            let modelRounds, completedCalls, proposedCallCount: Int
            let cycleLength: Int?
            let recentActions: [ActionEvidence]
            let proposedTools: [String]
        }
        let value = Evidence(
            goal: String(goal.prefix(3500)), trigger: trigger, agentUpdate: latestUpdate,
            modelRounds: modelRounds, completedCalls: actions, proposedCallCount: proposed.count,
            cycleLength: cycleLength, recentActions: recent.map {
                ActionEvidence(action: $0.action, tool: $0.name, status: $0.status,
                               resultChanged: $0.resultChanged)
            }, proposedTools: proposed.prefix(12).map { String($0.name.prefix(80)) })
        return String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
    }

    var checkpoint: String? {
        guard rounds > 0, failures > 0 || repeated || rounds.isMultiple(of: 3) else { return nil }
        return """
            Progress checkpoint (host execution counters): \(rounds) tool rounds, \(actions) actions;
            \(failures) failures in the last round; unchanged action repeated: \(repeated).
            Recheck the user's requested outcome against the evidence already obtained. Identify
            the current blocker and choose the next action that most directly resolves it.
            Repeated reads or status polls may be justified, but do not repeat a failed approach
            without new evidence. Defer optional side work. Briefly explain a material strategy
            change to the user. These counters alone do not establish success or lack of progress.
            """
    }

    func requestMessages(_ history: [ModelTurn]) -> [ModelTurn] {
        var messages = history
        let note = Self.instructions + (checkpoint.map { "\n\n" + $0 } ?? "")
        // Fold into the host system turn so tool-call/result adjacency is preserved.
        if let index = messages.firstIndex(where: { $0.role == .system }) {
            let original = messages[index]
            messages[index] = ModelTurn(
                role: .system, content: original.content + "\n\n" + note,
                toolCalls: original.toolCalls, toolResults: original.toolResults,
                providerFormat: original.providerFormat, providerItems: original.providerItems)
        } else {
            messages.insert(ModelTurn(role: .system, content: note), at: 0)
        }
        return messages
    }
}

struct AgentRunBudget {
    private static let maximumRounds = 24
    private static let maximumCalls = 64
    private var roundLimit = 12
    private var callLimit = 32
    private var lastReviewAt: Int?
    private(set) var rounds = 0

    mutating func startRound() { rounds += 1 }

    mutating func review(
        _ progress: AgentProgress, goal: String, model: (any ModelProvider)?,
        proposed: [ActionCall]? = nil
    ) async throws {
        let roundLimitReached = proposed == nil && rounds >= roundLimit
        let nextCallCount = progress.actions + (proposed?.count ?? 0)
        let callLimitReached = nextCallCount > callLimit
        let atLimit = roundLimitReached || callLimitReached
        let cycleDetected = proposed == nil && progress.cycleLength != nil
            && (lastReviewAt.map { progress.actions - $0 >= 4 } ?? true)
        guard atLimit || cycleDetected else { return }

        let limitReason = roundLimitReached
            ? ProgressDiagnostic.roundLimit(rounds)
            : ProgressDiagnostic.callLimit(callLimit)
        if (roundLimitReached && rounds >= Self.maximumRounds) || nextCallCount > Self.maximumCalls {
            throw WorkspaceError.invalid(limitReason + ProgressDiagnostic.maximumBudget)
        }
        guard let model else {
            if atLimit { throw WorkspaceError.invalid(limitReason + ProgressDiagnostic.startNewMessage) }
            return
        }

        lastReviewAt = progress.actions
        let decision: AgentProgressReview
        do {
            let trigger: String
            if roundLimitReached {
                trigger = "round budget"
            } else if callLimitReached {
                trigger = "tool call budget"
            } else {
                trigger = "repeated sequence"
            }
            let input = try progress.reviewInput(
                goal: goal, trigger: trigger, modelRounds: rounds, proposed: proposed ?? [])
            decision = try await AgentProgressReview.evaluate(input, model: model)
            try Task.checkCancellation()
        } catch {
            try Task.checkCancellation()
            if atLimit {
                throw WorkspaceError.invalid(limitReason + ProgressDiagnostic.reviewUnavailable)
            }
            return
        }
        switch decision {
        case .extend:
            if atLimit {
                roundLimit = min(Self.maximumRounds, roundLimit + 4)
                callLimit = min(Self.maximumCalls, max(callLimit + 8, nextCallCount))
            }
        case .cycle:
            throw WorkspaceError.invalid(ProgressDiagnostic.repeating)
        case .runaway:
            throw WorkspaceError.invalid(ProgressDiagnostic.drifting)
        case .stop:
            let reason = atLimit ? limitReason : ProgressDiagnostic.stoppedAtReview
            throw WorkspaceError.invalid(reason + ProgressDiagnostic.insufficientEvidence)
        }
    }
}
