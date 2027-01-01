import BenchKit
import Foundation

/// Which agent and model write a pull request's reviews.
///
/// Each kind of review keeps its own choice, for every project. Left
/// alone, a basic review goes to the quick model of the agent you chose
/// for new tabs, and a deep review to that agent's smartest. You can
/// pick any model of any agent you have instead: a different company's
/// to check the one that wrote the code, or a cheaper one.
enum ReviewModels {
    nonisolated enum Kind: String, Sendable {
        case basic, deep

        /// Where the choice is kept, as "claude/opus". Empty or missing
        /// leaves it to Workbench.
        var key: String { "reviewModel.\(rawValue)" }
    }

    /// An agent that can write a kind of review, and its models,
    /// smartest first.
    nonisolated struct Candidate: Equatable, Sendable {
        var agent: AgentID
        /// "Claude".
        var name: String
        var models: [ModelChoice]
    }

    /// Who writes a review.
    nonisolated struct Reviewer: Equatable, Sendable {
        var agent: AgentID
        /// The model, by the name the agent knows it by. Nil for the
        /// agent's own pick: its quick one for a basic review.
        var model: String?
        /// "Claude Fable", or "Claude" with no model named.
        var name: String
        /// False for one Workbench picked.
        var isChosen = false
    }

    /// The agents you have that can write this kind of review. Only some
    /// can be kept to reading, which a deep review needs.
    static func candidates(for kind: Kind) -> [Candidate] {
        Agents.offered.compactMap { provider in
            if kind == .deep, provider.background.deepReview(instructions: "", model: nil, profile: .standard()) == nil { return nil }
            return Candidate(agent: provider.id, name: provider.name, models: provider.catalog.models)
        }
    }

    nonisolated static func value(agent: AgentID, model: String) -> String { "\(agent.rawValue)/\(model)" }

    /// Who writes the next review of this kind.
    static func reviewer(for kind: Kind, defaults: UserDefaults = .standard) -> Reviewer {
        reviewer(for: kind, saved: defaults.string(forKey: kind.key), candidates: candidates(for: kind),
                 automatic: Agents.backgroundAgent)
    }

    /// The same, for a view that follows the saved choice itself.
    static func reviewer(for kind: Kind, saved: String?) -> Reviewer {
        reviewer(for: kind, saved: saved, candidates: candidates(for: kind), automatic: Agents.backgroundAgent)
    }

    /// The saved choice while that agent still has that model, and
    /// Workbench's pick otherwise: `automatic` (or the standard agent,
    /// when that one can't write this kind), with its quick model for a
    /// basic review and its first for a deep one.
    nonisolated static func reviewer(for kind: Kind, saved: String?, candidates: [Candidate], automatic: AgentID) -> Reviewer {
        if let saved, let slash = saved.firstIndex(of: "/") {
            let agent = AgentID(String(saved[..<slash])), alias = String(saved[saved.index(after: slash)...])
            if !alias.isEmpty, let candidate = candidates.first(where: { $0.agent == agent }) {
                if let model = candidate.models.first(where: { $0.alias == alias }) {
                    return Reviewer(agent: agent, model: alias, name: "\(candidate.name) \(model.name)", isChosen: true)
                }
                // A list that hasn't been read yet can't say the model is gone.
                if candidate.models.isEmpty { return Reviewer(agent: agent, model: alias, name: candidate.name, isChosen: true) }
            }
        }
        guard let candidate = candidates.first(where: { $0.agent == automatic })
                ?? candidates.first(where: { $0.agent == .standard }) ?? candidates.first else {
            return Reviewer(agent: .standard, model: nil, name: "your agent")
        }
        guard kind == .deep, let model = candidate.models.first else {
            return Reviewer(agent: candidate.agent, model: nil, name: candidate.name)
        }
        return Reviewer(agent: candidate.agent, model: model.alias, name: "\(candidate.name) \(model.name)")
    }
}
