import BenchKit
import Foundation
import Testing
@testable import Bench

/// Whose plan limits the sidebar's rings show while another Mac's projects
/// are on screen.
struct ShownPlanTests {
    private func usage(_ percent: Double) -> PlanUsage {
        PlanUsage(limits: [PlanLimit(id: "five_hour", name: "5 hours", shortName: "5h", percent: percent,
                                     resetsAt: nil, window: PlanLimit.fiveHours)], updated: .now)
    }

    @Test func otherMacsLimitsReplaceThisMacs() {
        let theirs = usage(80)
        let plan = ShownPlan(remote: theirs, local: usage(5))
        #expect(plan.isRemote)
        #expect(plan.usage == theirs)
    }

    /// The Mac you control the other one from often has no limits of its own.
    @Test func otherMacsLimitsShowWithNoneHere() {
        let theirs = usage(80)
        #expect(ShownPlan(remote: theirs, local: nil).usage == theirs)
    }

    @Test func thisMacsStayWhenTheOtherSendsNone() {
        let ours = usage(5)
        for remote in [nil, PlanUsage(limits: [], updated: .now)] {
            let plan = ShownPlan(remote: remote, local: ours)
            #expect(!plan.isRemote)
            #expect(plan.usage == ours)
        }
    }
}
