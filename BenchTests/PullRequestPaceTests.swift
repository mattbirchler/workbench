import Foundation
import Testing
@testable import Bench

/// How often GitHub is asked about a branch: often while something is
/// about to change, and not at all once nothing will.
@MainActor
struct PullRequestPaceTests {
    private func pr(_ state: PullRequestInfo.State, _ checks: PullRequestInfo.Checks = .passing) -> PullRequestInfo {
        PullRequestInfo(number: 7, title: "Thing", url: URL(string: "https://github.com/o/r/pull/7")!,
                        state: state, checks: checks, headCommit: "abc")
    }

    private func pace(_ info: PullRequestInfo?, failed: Bool = false, pushed: String? = "abc", sinceChange: TimeInterval = 3600,
                      looking: Bool = true, comingBack: Bool = false) -> TimeInterval? {
        PullRequests.interval(info: info, failed: failed, pushed: pushed, sinceChange: sinceChange, looking: looking, comingBack: comingBack)
    }

    @Test func finishedOnesAreLeftAlone() {
        #expect(pace(pr(.merged)) == nil)
        #expect(pace(pr(.merged), comingBack: true) == nil)
        #expect(pace(pr(.closed)) == 1800)
        // The remote branch is deleted on merge, so nothing counts as pushed.
        #expect(pace(pr(.merged), pushed: nil) == nil)
        // Checks still running when it was merged don't keep it going.
        #expect(pace(pr(.merged, .pending)) == nil)
    }

    @Test func pushingToAMergedBranchLooksForANewOne() {
        #expect(pace(pr(.merged), pushed: "def", sinceChange: 10) == 15)
        #expect(pace(pr(.merged), pushed: "def") == 300)
    }

    @Test func branchesWithNoneAreCheckedNowAndThen() {
        #expect(pace(nil) == 300)
        #expect(pace(nil, comingBack: true) == 60)
        // Just pushed or switched to: one may be on its way.
        #expect(pace(nil, sinceChange: 10, looking: false) == 15)
        // Not knowing isn't the same as none.
        #expect(pace(nil, failed: true) == 60)
    }

    @Test func openOnesKeepTheirPace() {
        #expect(pace(pr(.open)) == 60)
        #expect(pace(pr(.draft)) == 60)
        #expect(pace(pr(.open), comingBack: true) == 30)
        #expect(pace(pr(.open), failed: true) == 60)
    }

    @Test func onlyRunningChecksAreFollowedWithNobodyLooking() {
        #expect(pace(pr(.open), looking: false) == nil)
        #expect(pace(nil, looking: false) == nil)
        #expect(pace(pr(.open, .pending), looking: false) == 15)
        #expect(pace(pr(.open, .none), sinceChange: 60, looking: false) == 15)
    }

    @Test func tellsNoPullRequestFromNoAnswer() {
        #expect(PullRequests.answer(toError: "no pull requests found for branch \"x\"") == .none)
        #expect(PullRequests.answer(toError: "no git remotes found") == .none)
        #expect(PullRequests.answer(toError: "none of the git remotes configured for this repository point to a known GitHub host.") == .none)
        #expect(PullRequests.answer(toError: "Post \"https://api.github.com/graphql\": dial tcp: connection refused") == .failed)
        #expect(PullRequests.answer(toError: "To get started with GitHub CLI, please run:  gh auth login") == .failed)
    }
}
