import BenchKit
import Foundation

/// Antigravity run out of sight: `agy -p`. A hidden agent is never given
/// Workbench's own background work (`Agents.backgroundAgent`), and its
/// catalog has no side questions, so only the reading half is real so
/// far. Asking comes with the rest of the background support: `agy -p`
/// doesn't read a question from standard input, and saves every
/// conversation it has.
nonisolated struct AntigravityBackground: AgentBackground {
    var agent: AgentID { .antigravity }
    var program: String { "agy" }

    func oneShot(instructions: String, model: BackgroundModel, profile: ClaudeProfile) -> BackgroundCommand {
        BackgroundCommand(arguments: ["-p", instructions, "--output-format", "json"])
    }

    /// `agy -p --output-format json` prints one object:
    /// `{"conversation_id": …, "status": "SUCCESS", "response": …, "usage": {…}}`.
    func oneShotReply(in output: String) -> BackgroundReply? {
        guard let start = output.firstIndex(of: "{"),
              let reply = try? JSONSerialization.jsonObject(with: Data(output[start...].utf8)) as? [String: Any],
              let status = reply["status"] as? String else { return nil }
        let text = (reply["response"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return BackgroundReply(text: text, isError: status != "SUCCESS", model: nil, usage: reply["usage"] as? [String: Any])
    }

    /// `agy` can't ask about a copy of a conversation: `-p -r` adds to
    /// the real one. Its catalog has no side questions, so this isn't run.
    func sideQuestion(_ prompt: String, sessionID: String, model: String?, profile: ClaudeProfile) -> BackgroundCommand {
        BackgroundCommand(arguments: ["-p", prompt, "--output-format", "stream-json"])
    }

    func sideQuestionEvent(in line: String) -> SideQuestionStream.Event? { nil }
    func startsToolCall(_ line: String) -> Bool { false }

    /// `agy` has no command that says who's signed in, so it counts as
    /// signed in. It asks for a sign-in itself when it isn't.
    func signInStatus(program path: String, folder: String?) -> ClaudeAccount.Status? { nil }

    var planLimits: (any AgentPlanLimits)? { nil }

    /// `{"input_tokens", "output_tokens", "thinking_tokens", "cache_read_tokens"}`.
    /// No cost: most people use `agy` on a plan.
    func tally(usage: [String: Any], model: String) -> UsageTally {
        func int(_ key: String) -> Int { (usage[key] as? NSNumber)?.intValue ?? 0 }
        return UsageTally(requests: 1, input: int("input_tokens"), cacheWrite: 0, cacheRead: int("cache_read_tokens"),
                          output: int("output_tokens") + int("thinking_tokens"))
    }
}
