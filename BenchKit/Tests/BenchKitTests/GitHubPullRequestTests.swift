import Foundation
import Testing
@testable import BenchKit

private let listJSON = Data(#"""
[
  {"number": 231, "title": "Remember the window size per project", "url": "https://github.com/o/r/pull/231",
   "author": {"login": "sarah"}, "isDraft": false, "headRefName": "feat/window-size", "baseRefName": "main",
   "headRepositoryOwner": {"login": "o"}, "isCrossRepository": false,
   "labels": [{"name": "enhancement", "color": "a2eeef"}], "updatedAt": "2026-12-10T10:00:00Z",
   "reviewDecision": "REVIEW_REQUIRED",
   "statusCheckRollup": [{"__typename": "CheckRun", "name": "build", "status": "COMPLETED", "conclusion": "SUCCESS"},
                         {"__typename": "CheckRun", "name": "test", "status": "COMPLETED", "conclusion": "FAILURE"}],
   "reviewRequests": [{"__typename": "User", "login": "Matt"}, {"__typename": "Team", "name": "core"}],
   "additions": 120, "deletions": 14},
  {"number": 229, "title": "Fix a typo", "url": "https://github.com/o/r/pull/229",
   "author": {"login": "newcomer"}, "isDraft": true, "headRefName": "main",
   "headRepositoryOwner": {"login": "newcomer"}, "isCrossRepository": true, "labels": [],
   "reviewDecision": "", "statusCheckRollup": [{"context": "ci", "state": "PENDING"}], "reviewRequests": []},
  {"number": 228, "title": "No branch, so it's skipped", "url": "https://github.com/o/r/pull/228"}
]
"""#.utf8)

@Test func parsesThePullRequestList() {
    let pulls = GitHubPullRequest.parseList(listJSON)
    #expect(pulls.map(\.number) == [231, 229])
    let first = pulls[0]
    #expect(first.author == "sarah")
    #expect(first.head == "feat/window-size")
    #expect(first.base == "main")
    #expect(first.review == .required)
    #expect(first.checks == .failing)
    #expect(first.failingChecks == ["test"])
    #expect(first.reviewers == ["Matt"])
    #expect(first.labelColors == ["enhancement": "a2eeef"])
    #expect(first.additions == 120)
    #expect(!first.isFromFork)
}

@Test func aForksPullRequestGetsABranchOfItsOwn() {
    let fork = GitHubPullRequest.parseList(listJSON)[1]
    #expect(fork.isFromFork)
    #expect(fork.forkOwner == "newcomer")
    #expect(fork.isDraft)
    #expect(fork.checks == .pending)
    // Its branch is called main in the fork, which can't be checked out here.
    #expect(fork.branch == "pr-229")
    #expect(GitHubPullRequest.parseList(listJSON)[0].branch == "feat/window-size")
}

@Test func anythingElseIsNoPullRequests() {
    #expect(GitHubPullRequest.parseList(Data("no git remotes found".utf8)).isEmpty)
    #expect(GitHubPullRequest.parseOne(Data("{}".utf8)) == nil)
}

@Test func readsANumberHoweverItIsWritten() {
    #expect(GitHubPullRequest.number(from: "231") == 231)
    #expect(GitHubPullRequest.number(from: " #231 ") == 231)
    #expect(GitHubPullRequest.number(from: "https://github.com/o/r/pull/231") == 231)
    #expect(GitHubPullRequest.number(from: "https://github.com/o/r/pull/231/files") == 231)
    #expect(GitHubPullRequest.number(from: "https://github.com/o/r/issues/231") == nil)
    #expect(GitHubPullRequest.number(from: "feat/window-size") == nil)
}

@Test func knowsWhoseItIsAndWhoShouldReadIt() {
    let pr = GitHubPullRequest.parseList(listJSON)[0]
    #expect(pr.isBy("Sarah"))
    #expect(!pr.isBy("matt"))
    #expect(!pr.isBy(nil))
    #expect(pr.wantsReview(from: "matt"))
    #expect(!pr.wantsReview(from: "sarah"))
}

@Test func suggestsWhatAnAgentWouldDo() {
    var pr = GitHubPullRequest.parseList(listJSON)[0]
    // Someone else's is read, whatever state it's in.
    #expect(pr.suggestedJob(for: "matt") == .review)
    // Your own gets its checks fixed first, then its review answered.
    #expect(pr.suggestedJob(for: "sarah") == .checks)
    pr.checks = .passing
    pr.review = .changesRequested
    #expect(pr.suggestedJob(for: "sarah") == .comments)
    pr.review = .approved
    #expect(pr.suggestedJob(for: "sarah") == .review)
}

@Test func writesAPromptForEachJob() {
    let pr = GitHubPullRequest.parseList(listJSON)[0]
    let review = pr.prompt(for: .review)
    #expect(review.hasPrefix("Review pull request #231: Remember the window size per project\nhttps://github.com/o/r/pull/231\n"))
    #expect(review.contains("gh pr diff 231"))
    #expect(review.contains("don't post anything to GitHub unless I ask"))
    #expect(pr.prompt(for: .comments).hasPrefix("Address the review comments on pull request #231"))
    let checks = pr.prompt(for: .checks)
    #expect(checks.hasPrefix("Fix the failing checks on pull request #231"))
    #expect(checks.contains("See what failed (test) with `gh pr checks 231`"))
}

@Test func aJobOfYourOwnGoesUnderTheHeading() {
    let pr = GitHubPullRequest.parseList(listJSON)[0]
    let prompt = pr.prompt(saying: "  Rebase this on main and fix the conflicts.\n")
    #expect(prompt.hasPrefix("Work on pull request #231: Remember the window size per project\nhttps://github.com/o/r/pull/231\n"))
    #expect(prompt.hasSuffix("before you start.\n\nRebase this on main and fix the conflicts."))
}

@Test func searchMatchesNumberTitleAuthorBranchAndLabel() {
    let pr = GitHubPullRequest.parseList(listJSON)[0]
    #expect(pr.matches(""))
    #expect(pr.matches("#23"))
    #expect(pr.matches("window"))
    #expect(pr.matches("SARAH"))
    #expect(pr.matches("feat/"))
    #expect(pr.matches("enhance"))
    #expect(!pr.matches("sidebar"))
}

@Test func tellsWhyGitHubCouldNotBeAsked() {
    #expect(GitHubProblem.from(stderr: "To get started with GitHub CLI, please run:  gh auth login") == .signedOut)
    #expect(GitHubProblem.from(stderr: "no git remotes found") == .notOnGitHub)
    #expect(GitHubProblem.from(stderr: "none of the git remotes configured for this repository point to a known GitHub host") == .notOnGitHub)
    #expect(GitHubProblem.from(stderr: "the 'torvalds/linux' repository has disabled issues\n") == .issuesDisabled)
    #expect(GitHubProblem.from(stderr: "HTTP 502: Bad Gateway\nmore") == .other("HTTP 502: Bad Gateway"))
    #expect(GitHubProblem.from(stderr: "") == .other("The GitHub CLI didn't answer."))
}

@Test func readsARepoFromARemote() {
    #expect(GitHubRepoName(remote: "git@github.com:mattbirchler/workbench.git")?.slug == "mattbirchler/workbench")
    #expect(GitHubRepoName(remote: "https://github.com/mattbirchler/workbench")?.slug == "mattbirchler/workbench")
    #expect(GitHubRepoName(remote: "https://github.com/mattbirchler/workbench.git/")?.name == "workbench")
    #expect(GitHubRepoName(remote: "ssh://git@github.com/o/r.git")?.slug == "o/r")
    #expect(GitHubRepoName(remote: "https://gitlab.com/o/r.git") == nil)
    #expect(GitHubRepoName(remote: "https://github.com/only-owner") == nil)
    #expect(GitHubRepoName(slug: "o/r\n")?.url.absoluteString == "https://github.com/o/r")
}

@Test func listsTheGitHubRemotesOnce() {
    let listing = """
    origin\tgit@github.com:matt/workbench.git (fetch)
    origin\tgit@github.com:matt/workbench.git (push)
    upstream\thttps://github.com/mattbirchler/workbench.git (fetch)
    upstream\thttps://github.com/mattbirchler/workbench.git (push)
    backup\thttps://gitlab.com/matt/workbench.git (fetch)
    """
    let remotes = GitHubRepoName.remotes(in: listing)
    #expect(remotes.map(\.remote) == ["origin", "upstream"])
    #expect(remotes.map(\.repo.slug) == ["matt/workbench", "mattbirchler/workbench"])
}
