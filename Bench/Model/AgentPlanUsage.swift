import BenchKit
import Foundation

/// Plan limits for the agents that aren't one of your Claude accounts
/// (those have `PlanUsageMonitor`), for the rings at the foot of the
/// sidebar while one of that agent's tabs is in front.
///
/// Each agent is asked (`AgentPlanLimits.fetch`) no more than once every
/// few minutes, and only while something is showing its limits.
@Observable
final class AgentPlanUsage {
    static let shared = AgentPlanUsage()

    private(set) var usage: [AgentID: PlanUsage] = [:]
    @ObservationIgnored private var checked: [AgentID: Date] = [:]
    @ObservationIgnored private var checking: Set<AgentID> = []

    static let interval: TimeInterval = 300
    /// How soon it can be asked again when you open the details.
    static let soon: TimeInterval = 60

    /// The agent whose limits these would be: one with a plan that isn't
    /// followed account by account. Nil for the others.
    static func source(for agent: AgentID?) -> AgentID? {
        guard let agent, let limits = Agents.background(agent).planLimits, !limits.followsAccounts else { return nil }
        return agent
    }

    /// Asks the agent again if it hasn't been asked in a while.
    func refresh(_ agent: AgentID, after wait: TimeInterval = AgentPlanUsage.interval) {
        guard let source = Agents.background(agent).planLimits, !checking.contains(agent),
              Date().timeIntervalSince(checked[agent] ?? .distantPast) >= wait else { return }
        checking.insert(agent)
        checked[agent] = .now
        Task {
            let result = await Task.detached(priority: .utility) { await source.fetch(profile: ClaudeProfile.standard(named: "")) }.value
            checking.remove(agent)
            if case .usage(let limits) = result { set(limits, for: agent) }
        }
    }

    func set(_ limits: [PlanLimit], for agent: AgentID, at date: Date = .now) {
        let next = PlanUsage(limits: limits, updated: date)
        if usage[agent]?.limits != next.limits || date.timeIntervalSince(usage[agent]?.updated ?? .distantPast) > 30 {
            usage[agent] = next
        }
    }
}
