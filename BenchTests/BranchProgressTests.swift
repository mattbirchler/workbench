import BenchKit
import Foundation
import Testing
@testable import Bench

struct BranchProgressTests {
    private func snapshot(branch: String = "feat/x", dirty: Int = 0, ahead: Int = 0, behind: Int = 0,
                          upstream: String? = "origin/feat/x", unpushed: Int = 0, unpulled: Int = 0) -> ChangesSnapshot {
        ChangesSnapshot(branch: branch, baseRef: "origin/main",
                        unstaged: (0..<dirty).map { FileChange(path: "\($0).swift", kind: .modified, additions: 1, deletions: 0, section: .unstaged) },
                        aheadOfBase: ahead, behindBase: behind, upstream: upstream,
                        unpushed: upstream == nil ? nil : unpushed, unpulled: upstream == nil ? nil : unpulled, branches: ["main"])
    }

    private func pullRequest(_ state: PullRequestInfo.State = .open, _ checks: PullRequestInfo.Checks = .passing,
                             passed: Int = 5, failing: [String] = []) -> PullRequestInfo {
        PullRequestInfo(number: 42, title: "Race control", url: URL(string: "https://example.com/42")!, state: state,
                        checks: checks, passedCount: passed, totalCount: 5, failingNames: failing)
    }

    private func states(_ progress: BranchProgress) -> [BranchProgress.State] { progress.steps.map(\.state) }

    @Test func itWalksFromCommitToPullRequest() {
        let commit = BranchProgress(snapshot: snapshot(dirty: 3, ahead: 5, unpushed: 2))
        #expect(commit.headline == "3 files to commit")
        #expect(commit.detail == "Then 2 commits to push")
        #expect(states(commit) == [.current, .upcoming, .upcoming, .upcoming])

        let push = BranchProgress(snapshot: snapshot(ahead: 6, unpushed: 1))
        #expect(push.headline == "1 commit to push")
        #expect(states(push) == [.done, .current, .upcoming, .upcoming])

        let open = BranchProgress(snapshot: snapshot(ahead: 6))
        #expect(open.headline == "Ready for a pull request")
        #expect(states(open) == [.done, .done, .current, .upcoming])
    }

    /// A branch that was never pushed has all of its commits to push.
    @Test func aBranchWithNoUpstreamIsToPush() {
        #expect(BranchProgress(snapshot: snapshot(ahead: 4, upstream: nil)).headline == "4 commits to push")
    }

    @Test func checksDecideTheMergeStep() {
        let running = BranchProgress(snapshot: snapshot(ahead: 6), pullRequest: pullRequest(.open, .pending, passed: 3))
        #expect(running.headline == "3 of 5 checks passed")
        #expect(states(running) == [.done, .done, .done, .checking(0.6)])
        let waiting = BranchProgress(snapshot: snapshot(ahead: 6), pullRequest: pullRequest(.open, .pending, passed: 3), isWaitingToMerge: true)
        #expect(waiting.headline == "Merging when checks pass")
        let failing = BranchProgress(snapshot: snapshot(ahead: 6), pullRequest: pullRequest(.open, .failing, passed: 4, failing: ["lint"]))
        #expect(failing.headline == "lint is failing")
        #expect(states(failing).last == .failing)
        let ready = BranchProgress(snapshot: snapshot(ahead: 6), pullRequest: pullRequest())
        #expect(ready.headline == "Ready to merge")
        #expect(states(ready).last == .current)
        // A draft can't be merged, so no step is lit.
        #expect(states(BranchProgress(snapshot: snapshot(ahead: 6), pullRequest: pullRequest(.draft))) == [.done, .done, .done, .upcoming])
    }

    /// GitHub deletes the branch as it merges, and a squash leaves its
    /// commits ahead of main for good. Neither is work left to push.
    @Test func aMergedBranchIsDone() {
        let deploy = DeployInfo(state: .deploying, prNumber: 42, prTitle: "Race control", environments: ["production"])
        let merged = BranchProgress(snapshot: snapshot(ahead: 6, behind: 1, upstream: nil), pullRequest: pullRequest(.merged), deploy: deploy)
        #expect(merged.headline == "Merged into main")
        #expect(merged.detail == "Deploying to production")
        #expect(states(merged) == [.done, .done, .done, .done])
        #expect(merged.notes.isEmpty)
        // New edits after the merge start it over.
        #expect(BranchProgress(snapshot: snapshot(dirty: 1, upstream: nil), pullRequest: pullRequest(.merged)).headline == "1 file to commit")
    }

    /// There's no pull request to open from main itself.
    @Test func theBaseBranchHasTwoSteps() {
        let dirty = BranchProgress(snapshot: snapshot(branch: "main", dirty: 1, upstream: "origin/main"))
        #expect(dirty.steps.map(\.step) == [.commit, .push])
        let clean = BranchProgress(snapshot: snapshot(branch: "main", upstream: "origin/main"))
        #expect(clean.headline == "Up to date")
        #expect(clean.steps.isEmpty)
        #expect(!clean.isToPull)
        let toPull = BranchProgress(snapshot: snapshot(branch: "main", upstream: "origin/main", unpulled: 2))
        #expect(toPull.headline == "2 commits to pull")
        #expect(toPull.isToPull)
        #expect(toPull.notes.isEmpty)
    }

    @Test func notesSayWhatElseMoved() {
        #expect(BranchProgress(snapshot: snapshot(dirty: 1, ahead: 1, behind: 3, unpulled: 1)).notes == ["1 to pull", "3 behind main"])
        #expect(!BranchProgress(snapshot: snapshot(dirty: 1, unpulled: 1)).isToPull)
    }

    /// An older Mac doesn't say what's pushed, so neither does this.
    @Test func anOlderMacClaimsNothingAboutPushing() {
        var old = snapshot(ahead: 6, upstream: nil)
        old.branches = nil
        let progress = BranchProgress(snapshot: old)
        #expect(progress.detail == "6 commits")
        #expect(states(progress) == [.done, .upcoming, .current, .upcoming])
    }
}
