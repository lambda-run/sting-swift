import Foundation
import StingProtocol

/// Execution evidence only. Tool output is deliberately excluded from host instructions.
/// This prompts a reassessment; it does not pretend to infer semantic progress from tool names.
struct AgentProgress {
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

    mutating func record(calls: [ActionCall], results: [ActionResult]) {
        rounds += 1
        actions += calls.count
        failures = results.filter(\.isError).count
        repeated = false
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for call in calls {
            // IDs vary between attempts and must not hide an unchanged retry.
            struct Signature: Encodable {
                let name: String
                let arguments: [String: ActionValue]
            }
            if let key = try? encoder.encode(Signature(name: call.name, arguments: call.arguments))
            {
                fingerprints[key, default: 0] += 1
                repeated = repeated || fingerprints[key, default: 0] > 1
            }
        }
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
