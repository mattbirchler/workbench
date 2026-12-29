import BenchKit
import Foundation

/// Names a new agent's branch by asking an agent's small model what the
/// prompt is about, so a long, spoken prompt gets "feat/hide-sidebar-sections"
/// and not its first few words (`BranchNames.suggest`, which is what's
/// used when the agent can't be asked or takes too long).
enum BranchNamer {
    /// A name for the work in `prompt`, or nil when the prompt is too
    /// short to need one, or the agent didn't give one within `timeout`.
    /// The name may be taken: see `BranchNames.unused`.
    nonisolated static func name(for prompt: String, agent: AgentID = Agents.backgroundAgent, timeout: TimeInterval = 20) async -> String? {
        guard BranchNames.isWorthAsking(prompt) else { return nil }
        return await Task.detached(priority: .userInitiated) {
            AgentRunner.ask(BranchNames.namingInput(for: prompt), instructions: BranchNames.namingInstructions,
                            timeout: timeout, profile: ClaudeAccounts.mainProfile, agent: agent)
                .flatMap(BranchNames.name(inReply:))
        }.value
    }

    /// A name for an agent started without the sheet, where nobody sees
    /// the name before it's used: the agent's, waited on only briefly, or
    /// one from the prompt's first words.
    nonisolated static func suggest(from prompt: String, agent: AgentID = Agents.backgroundAgent) async -> String {
        await name(for: prompt, agent: agent, timeout: 8) ?? BranchNames.suggest(from: prompt)
    }
}
