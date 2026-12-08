import Foundation
import Testing
@testable import Bench

/// The pull request lookup asks `gh pr list --head <branch>` so it also
/// finds pull requests opened from forks, and picks the branch's current
/// one out of the list — only a pull request from the repo the branch is
/// pushed to, since a branch name alone matches any fork's.
struct PullRequestLookupTests {
    private func entry(_ number: Int, state: String, owner: String, isDraft: Bool = false) -> [String: Any] {
        ["number": number, "title": "Thing", "url": "https://github.com/\(owner)/r/pull/\(number)",
         "state": state, "isDraft": isDraft, "headRepositoryOwner": ["login": owner]]
    }

    private func pick(_ entries: [[String: Any]], owner: String?) -> PullRequestInfo? {
        PullRequests.pick(from: entries, owner: owner)
    }

    @Test func picksTheOpenPullRequest() throws {
        let pr = try #require(pick([entry(8, state: "CLOSED", owner: "me"), entry(9, state: "OPEN", owner: "me")], owner: "me"))
        #expect(pr.number == 9)
        #expect(pr.state == .open)
    }

    @Test func fallsBackToTheLatestOfAnyState() throws {
        // A merged branch's last pull request is what merge detection needs.
        let pr = try #require(pick([entry(8, state: "MERGED", owner: "me"), entry(7, state: "CLOSED", owner: "me")], owner: "me"))
        #expect(pr.number == 8)
        #expect(pr.state == .merged)
    }

    @Test func skipsOtherForksWithTheSameBranchName() {
        let forks = [entry(9, state: "OPEN", owner: "someone-else"), entry(12, state: "MERGED", owner: "someone-else")]
        // My fork's matching pull request wins...
        #expect(pick([forks[0], entry(11, state: "OPEN", owner: "me")], owner: "me")?.number == 11)
        // ...and a stranger's never shows for my branch.
        #expect(pick(forks, owner: "me") == nil)
        // Owner matching is by login, whatever the case GitHub shows it in.
        #expect(pick([entry(11, state: "OPEN", owner: "Me")], owner: "me")?.number == 11)
    }

    @Test func nothingToPick() {
        #expect(pick([], owner: "me") == nil)
        #expect(pick([entry(9, state: "OPEN", owner: "me")], owner: nil) == nil)
        #expect(pick([entry(9, state: "OPEN", owner: "me")], owner: "someone-else") == nil)
        #expect(pick([["nope": 1]], owner: "me") == nil)
    }

    @Test func parsesForkPullRequestFields() throws {
        let json: [String: Any] = [
            "number": 11, "title": "Shortcut", "url": "https://github.com/mattbirchler/workbench/pull/11",
            "state": "OPEN", "isDraft": true, "headRefOid": "abc123",
            "mergeCommit": ["oid": "def456"], "mergedAt": "2026-11-25T12:00:00Z",
            "statusCheckRollup": [["name": "build", "status": "COMPLETED", "conclusion": "SUCCESS"]],
        ]
        let pr = try #require(PullRequests.parse(from: json))
        #expect(pr.state == .draft)
        #expect(pr.headCommit == "abc123")
        #expect(pr.mergeCommit == "def456")
        #expect(pr.mergedAt != nil)
        #expect(pr.checks == .passing)
        #expect(pr.totalCount == 1)
    }

    @Test func readsTheOwnerOutOfRemoteURLs() {
        #expect(PullRequests.remoteOwner(from: "https://github.com/owner/repo.git") == "owner")
        #expect(PullRequests.remoteOwner(from: "https://github.com/owner/repo") == "owner")
        #expect(PullRequests.remoteOwner(from: "ssh://git@github.com/owner/repo.git") == "owner")
        #expect(PullRequests.remoteOwner(from: "git@github.com:owner/repo.git") == "owner")
        // Not GitHub, or not a URL: nothing to match against.
        #expect(PullRequests.remoteOwner(from: "/Users/setu/Projects/workbench") == nil)
        #expect(PullRequests.remoteOwner(from: "") == nil)
    }
}
