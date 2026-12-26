import BenchKit
import Foundation
import Testing
@testable import Bench

/// Which of a repo's issues and pull requests already have an agent.
@MainActor
struct GitHubAgentTests {
    private func store() throws -> (AppStore, Project) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("GitHubAgentTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = AppStore(fileURL: folder.appendingPathComponent("state.json"))
        let repo = folder.appendingPathComponent("recipes")
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        guard case .added(let project) = store.addProject(path: repo.path, source: .folderPicker) else { throw CancellationError() }
        return (store, project)
    }

    private func worktree(_ branch: String, in store: AppStore, parent: Project) -> UUID {
        store.addWorktree(parent: parent, path: parent.path + ".worktrees/" + branch.replacingOccurrences(of: "/", with: "-"),
                          branch: branch, base: nil, prompt: nil, setupCommand: nil, select: false)
    }

    private let issues = [
        GitHubIssue(number: 41, title: "Timer keeps running", url: URL(string: "https://github.com/o/r/issues/41")!),
        GitHubIssue(number: 43, title: "Crash when a recipe has no photo", url: URL(string: "https://github.com/o/r/issues/43")!),
    ]
    private let pulls = [
        GitHubPullRequest(number: 51, title: "Fix the no photo crash", url: URL(string: "https://github.com/o/r/pull/51")!, head: "fix/43-no-photo-crash"),
        GitHubPullRequest(number: 48, title: "Fix typos", url: URL(string: "https://github.com/o/r/pull/48")!, head: "main", forkOwner: "kim"),
    ]

    @Test func anIssuesAgentIsKnownByItsLinkOrItsBranch() throws {
        let (store, parent) = try store()
        let linked = worktree("timer-fix", in: store, parent: parent)
        store.setGitHub(GitHubLink(kind: .issue, number: 41, url: issues[0].url), for: linked)
        let running = GitHubAgent.running(issues: issues, pulls: [], parent: parent, store: store, pullRequests: PullRequests())
        #expect(running.issues == [41: linked])

        let named = worktree("fix/43-no-photo", in: store, parent: parent)
        let both = GitHubAgent.running(issues: issues, pulls: [], parent: parent, store: store, pullRequests: PullRequests())
        #expect(both.issues == [41: linked, 43: named])
    }

    @Test func anAgentReadingAPullRequestIsNotOnTheIssueItsBranchIsNamedFor() throws {
        let (store, parent) = try store()
        let reviewing = worktree("fix/43-no-photo-crash", in: store, parent: parent)
        store.setGitHub(GitHubLink(kind: .pullRequest, number: 51, url: pulls[0].url), for: reviewing)
        let running = GitHubAgent.running(issues: issues, pulls: pulls, parent: parent, store: store, pullRequests: PullRequests())
        #expect(running.pulls == [51: reviewing])
        #expect(running.issues.isEmpty)
    }

    @Test func aPullRequestsAgentIsKnownByItsBranchOrWhatGitHubSaysOfIt() throws {
        let (store, parent) = try store()
        // A fork's pull request is checked out under a name of its own.
        let fork = worktree("pr-48", in: store, parent: parent)
        // A branch renamed since: GitHub still says which pull request it is.
        let renamed = worktree("no-photo", in: store, parent: parent)
        let known = PullRequests()
        known.setInfoForTesting(PullRequestInfo(number: 51, title: "", url: pulls[0].url, state: .open, checks: .none), for: renamed)
        let running = GitHubAgent.running(issues: issues, pulls: pulls, parent: parent, store: store, pullRequests: known)
        #expect(running.pulls == [48: fork, 51: renamed])
    }

    @Test func anotherReposWorktreesDoNotCount() throws {
        let (store, parent) = try store()
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("GitHubAgentTests-other-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        guard case .added(let stranger) = store.addProject(path: other.path, source: .folderPicker) else { throw CancellationError() }
        _ = worktree("fix/41-timer", in: store, parent: stranger)
        let running = GitHubAgent.running(issues: issues, pulls: pulls, parent: parent, store: store, pullRequests: PullRequests())
        #expect(running == GitHubAgent.Running())
    }
}

/// The issue or pull request an agent was started from, kept with its project.
struct GitHubLinkTests {
    @Test func aProjectRemembersItsIssue() throws {
        var project = Project(path: "/tmp/acme/fix-41")
        project.github = GitHubLink(kind: .issue, number: 41, url: URL(string: "https://github.com/o/r/issues/41")!)
        let saved = try JSONEncoder().encode(project)
        #expect(try JSONDecoder().decode(Project.self, from: saved).github == project.github)
    }

    @Test func aLinkSavedBeforeTitlesWereKeptStillLoads() throws {
        let old = Data(#"{"id":"11111111-1111-4111-8111-111111111111","path":"/tmp/acme","tabs":[],"github":{"kind":"issue","number":41,"url":"https://github.com/o/r/issues/41"},"linear":{"identifier":"ENG-412","url":"https://linear.app/acme/issue/ENG-412/x"}}"#.utf8)
        let project = try JSONDecoder().decode(Project.self, from: old)
        #expect(project.github?.number == 41)
        #expect(project.github?.title == nil)
        #expect(project.linear?.identifier == "ENG-412")
        #expect(project.linear?.title == nil)
    }

    @Test func aLinkKeepsItsTitle() throws {
        var project = Project(path: "/tmp/acme/fix-41")
        project.github = GitHubLink(kind: .issue, number: 41, url: URL(string: "https://github.com/o/r/issues/41")!, title: "Timer keeps running")
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(project))
        #expect(back.github?.title == "Timer keeps running")
    }

    @Test func projectsSavedBeforeGitHubStillLoad() throws {
        let old = Data(#"{"id":"11111111-1111-4111-8111-111111111111","path":"/tmp/acme","tabs":[]}"#.utf8)
        #expect(try JSONDecoder().decode(Project.self, from: old).github == nil)
    }

    @Test func aGitHubTabIsSavedAndReadBack() throws {
        let tab = TabRecord(kind: .github)
        #expect(tab.title == "GitHub")
        let back = try JSONDecoder().decode(TabRecord.self, from: JSONEncoder().encode(tab))
        #expect(back.kind == .github)
    }
}
