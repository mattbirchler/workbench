import BenchKit
import Foundation

/// The work an agent does for Workbench out of sight, without a tab:
/// one-off questions (recaps, splitting a message into tasks), side
/// questions about a conversation, checking who's signed in, and what its
/// tokens cost. Each agent's command-line tool has its own flags and its
/// own output for these, so they're all here.
nonisolated protocol AgentBackground: Sendable {
    var agent: AgentID { get }
    /// The program to run, found on your PATH.
    var program: String { get }

    // MARK: One-off questions

    /// How to ask one question with no tools, no settings and no saved
    /// session, so it only reads what it's given and leaves nothing
    /// behind. The question goes in on standard input.
    func oneShot(instructions: String, model: BackgroundModel, profile: ClaudeProfile) -> BackgroundCommand
    /// The reply in what that printed. Nil when it isn't in the agent's
    /// own format, and the text is the reply as it stands.
    func oneShotReply(in output: String) -> BackgroundReply?
    /// Removes whatever a one-off question left behind, for an agent that
    /// can't be told to save nothing. `output` is what it printed, and
    /// `path` is the program that was run.
    func forgetOneShot(_ output: String, program path: String)

    // MARK: Deep reviews

    /// How to have one of the agent's models (its strongest, when none
    /// is named) review the code in the folder it's run from, reading
    /// any file but changing nothing and saving no session, then answer
    /// in one reply that `oneShotReply` reads. Instructions as for
    /// `oneShot`; the question goes in on standard input. Nil for an
    /// agent that can't be kept to reading.
    func deepReview(instructions: String, model: String?, profile: ClaudeProfile) -> BackgroundCommand?

    // MARK: Side questions

    /// How to ask a question about a session so far, in a copy of it that
    /// is thrown away, answered in one turn and streamed as it's written.
    func sideQuestion(_ prompt: String, sessionID: String, model: String?, profile: ClaudeProfile) -> BackgroundCommand
    /// What one line of that stream says.
    func sideQuestionEvent(in line: String) -> SideQuestionStream.Event?
    /// True for the line where the agent starts to use a tool, which is
    /// when a side question is stopped.
    func startsToolCall(_ line: String) -> Bool

    // MARK: The account

    /// Who's signed in, asked of the program at `path`. With a folder, the
    /// account kept there. Nil when the program can't say.
    func signInStatus(program path: String, folder: String?) -> ClaudeAccount.Status?
    /// Where plan limits come from, for an agent that has a plan.
    var planLimits: (any AgentPlanLimits)? { get }

    // MARK: Cost

    /// What a reply's token counts come to, at the model's prices.
    func tally(usage: [String: Any], model: String) -> UsageTally
}

/// Which model a background question wants, in the agent's own terms.
nonisolated enum BackgroundModel: Sendable {
    /// The agent's small, quick model, for a sentence or two.
    case small
    /// One you picked, by the name the agent knows it by.
    case named(String)
}

/// A program's arguments and the changes to make to its environment.
nonisolated struct BackgroundCommand: Sendable {
    var arguments: [String]
    /// Set after the removals.
    var environment: [String: String] = [:]
    /// Variables that must not be passed on.
    var removing: [String] = []
    /// What goes in on standard input for a question, when the agent
    /// wants it in a form of its own. Nil for the question as it stands.
    var input: (@Sendable (String) -> String)?
    /// The model to count the reply's tokens against, when what the
    /// agent prints doesn't say which one answered.
    var replyModel: String?

    func apply(to environment: inout [String: String]) {
        for key in environment.keys where key.hasPrefix("BENCH_") { environment[key] = nil }
        for key in removing { environment[key] = nil }
        environment.merge(self.environment) { _, new in new }
    }
}

nonisolated extension AgentPlanLimits {
    var followsAccounts: Bool { false }
}

nonisolated extension AgentBackground {
    func forgetOneShot(_ output: String, program path: String) {}
    func deepReview(instructions: String, model: String?, profile: ClaudeProfile) -> BackgroundCommand? { nil }
}

/// An agent's plan limits, from wherever it keeps them.
nonisolated protocol AgentPlanLimits: Sendable {
    /// True when the limits belong to an account in Settings, each of
    /// which is followed on its own (`PlanUsageMonitor`).
    var followsAccounts: Bool { get }
    /// The limits in the status line the agent passes its hooks.
    func limits(fromStatusLine limits: [String: Any]) -> [PlanLimit]
    /// Asks the account itself.
    func fetch(profile: ClaudeProfile) async -> PlanLimitsResult
}

nonisolated enum PlanLimitsResult: Sendable {
    case usage([PlanLimit])
    case rateLimited(retryAfter: TimeInterval?)
    /// Not signed in to a plan, or something else went wrong.
    case unavailable
}

extension Agents {
    /// An agent's background side. Claude's for one this version doesn't have.
    nonisolated static func background(_ id: AgentID) -> any AgentBackground {
        allBackgrounds.first { $0.agent == id } ?? ClaudeBackground()
    }

    /// Every agent's background side, in the order of `all`.
    nonisolated static var allBackgrounds: [any AgentBackground] { all.map(\.background) }

    /// The agent that does Workbench's own background work, like recaps:
    /// the one you chose for new tabs.
    nonisolated static var backgroundAgent: AgentID {
        let id = standardID()
        // An agent that's still being built can't do this work yet.
        return isHidden(id) ? .standard : id
    }
}
