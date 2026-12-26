import Foundation
import Testing
@testable import Bench

/// Reading a deploy's outcome from GitHub Deployments, including hosts
/// whose latest status is wrong.
struct DeploymentsTests {
    private func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    // What Railway posted for nono's PR #284: the merge commit's build
    // failed, a redeploy of the same commit went live, but the redeploy's
    // last status was "failure" too. The deploy before it was retired
    // three seconds later.
    private var railwayRedeploy: [Deployments.HistoryEntry] {
        [.init(id: 8392546321, state: "failure", at: nil),
         .init(id: 8392270892, state: "inactive", at: at("2026-12-08T22:00:40Z"))]
    }

    @Test func redeployThatRetiredThePreviousDeployIsLive() {
        let resolution = Deployments.resolveFailure(id: 8392546321, attemptStarted: at("2026-12-08T21:59:28Z"),
                                                    history: railwayRedeploy)
        #expect(resolution == .live)
    }

    @Test func failureBeforeThePreviousDeployWasRetiredStands() {
        // The first attempt: the previous deploy was still live when it failed.
        let history: [Deployments.HistoryEntry] = [
            .init(id: 2, state: "failure", at: nil),
            .init(id: 1, state: "success", at: at("2026-12-08T21:44:40Z")),
        ]
        #expect(Deployments.resolveFailure(id: 2, attemptStarted: at("2026-12-08T21:55:51Z"), history: history) == nil)
    }

    @Test func previousRetiredBeforeThisAttemptDoesNotCount() {
        let history: [Deployments.HistoryEntry] = [
            .init(id: 2, state: "failure", at: nil),
            .init(id: 1, state: "inactive", at: at("2026-12-08T21:00:00Z")),
        ]
        #expect(Deployments.resolveFailure(id: 2, attemptStarted: at("2026-12-08T21:55:51Z"), history: history) == nil)
    }

    @Test func olderFailuresAreSkippedToFindTheLiveDeploy() {
        let history: [Deployments.HistoryEntry] = [
            .init(id: 3, state: "failure", at: nil),
            .init(id: 2, state: "failure", at: at("2026-12-08T21:50:00Z")),
            .init(id: 1, state: "inactive", at: at("2026-12-08T22:00:40Z")),
        ]
        #expect(Deployments.resolveFailure(id: 3, attemptStarted: at("2026-12-08T21:59:28Z"), history: history) == .live)
    }

    @Test func newerSuccessfulDeployReplacesTheFailure() {
        let history: [Deployments.HistoryEntry] = [
            .init(id: 4, state: "success", at: at("2026-12-08T23:00:00Z")),
            .init(id: 3, state: "failure", at: nil),
            .init(id: 1, state: "success", at: at("2026-12-08T21:44:40Z")),
        ]
        #expect(Deployments.resolveFailure(id: 3, attemptStarted: at("2026-12-08T21:55:51Z"), history: history) == .replaced)
    }

    @Test func newerDeployStillRunningLeavesTheFailure() {
        let history: [Deployments.HistoryEntry] = [
            .init(id: 4, state: "in_progress", at: at("2026-12-08T23:00:00Z")),
            .init(id: 3, state: "failure", at: nil),
            .init(id: 1, state: "success", at: at("2026-12-08T21:44:40Z")),
        ]
        #expect(Deployments.resolveFailure(id: 3, attemptStarted: at("2026-12-08T21:55:51Z"), history: history) == nil)
    }

    @Test func liveFailureSummarizesAsDeployed() {
        var environment = Deployments.Environment(name: "Nono Game / production", state: "failure")
        environment.resolution = .live
        let deploy = Deployments.summarize([environment], prNumber: 284, prTitle: "Back arrows")
        #expect(deploy.state == .succeeded)
        #expect(deploy.failing.isEmpty)
    }

    @Test func plainFailureStillFails() {
        let environment = Deployments.Environment(name: "Nono Game / production", state: "failure")
        let deploy = Deployments.summarize([environment], prNumber: 284, prTitle: "Back arrows")
        #expect(deploy.state == .failed)
        #expect(deploy.failing == ["Nono Game / production"])
    }

    @Test func replacedEnvironmentDropsOutOfTheSummary() {
        var replaced = Deployments.Environment(name: "web / production", state: "failure")
        replaced.resolution = .replaced
        let other = Deployments.Environment(name: "worker / production", state: "success")
        let deploy = Deployments.summarize([replaced, other], prNumber: 1, prTitle: "")
        #expect(deploy.state == .succeeded)
        #expect(deploy.environments == ["worker / production"])
    }
}
