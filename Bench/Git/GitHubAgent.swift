import BenchKit
import Foundation

/// Starts agents from a repo's GitHub page: on an issue, in a new
/// worktree on a branch named for it, or on a pull request, in a worktree
/// on the pull request's own branch.
enum GitHubAgent {
    /// Starts an agent on an issue with the project's usual setup, the way
    /// `bench agent --issue` does. Returns the new worktree's project.
    @discardableResult
    static func start(_ issue: GitHubIssue, parent: Project, select: Bool, store: AppStore, terminals: TerminalManager,
                      agent: AgentID? = nil) async throws -> UUID {
        let branch = await Worktrees.unusedBranch(issue.branch, repo: parent.url)
        let id = try await AgentLauncher.start(
            parent: parent, branch: branch, base: await AgentLauncher.preferredBase(repo: parent.url), prompt: issue.prompt,
            files: parent.setupFiles ?? Worktrees.suggestedSetupFiles(repo: parent.url), command: parent.setupCommand,
            select: select, savesSetup: false, store: store, terminals: terminals, agent: agent)
        store.setGitHub(GitHubLink(kind: .issue, number: issue.number, url: issue.url, title: issue.title), for: id)
        Analytics.capture(.agentStarted, ["kind": "single", "count": 1, "from_phone": false, "from_issue": true, "from_linear": false,
                                          "from_github_page": true, "agent": (agent ?? Agents.standard.id).rawValue])
        return id
    }

    /// Starts an agent on a pull request. Its branch gets a worktree,
    /// unless it's checked out somewhere already: then the agent starts
    /// there, in a new tab. A `task` in your own words takes the job's
    /// place. Returns the project the agent is in.
    @discardableResult
    static func start(_ pull: GitHubPullRequest, job: GitHubPullRequest.Job, saying task: String? = nil, parent: Project,
                      select: Bool, store: AppStore, terminals: TerminalManager, agent: AgentID? = nil) async throws -> UUID {
        let task = task?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let prompt = task.map(pull.prompt(saying:)) ?? pull.prompt(for: job)
        let id: UUID
        if let existing = await project(on: pull, parent: parent, store: store) {
            guard let tab = store.addTab(.agent, to: existing, prompt: prompt, agent: agent) else {
                throw Worktrees.Failure(message: "Couldn't open a tab for pull request #\(pull.number).")
            }
            if let project = store.project(existing) { _ = terminals.session(for: tab, in: project) }
            if select { store.selectedProjectID = existing }
            id = existing
        } else {
            if let path = await Worktrees.checkedOutBranches(repo: parent.url)[pull.branch] {
                throw Worktrees.Failure(message: "\(pull.branch) is checked out in \(path.abbreviatingWithTilde), which isn't in Workbench. Add that folder, or switch it to another branch.")
            }
            id = try await AgentLauncher.start(
                parent: parent, branch: pull.branch, base: pull.base, prompt: prompt,
                files: parent.setupFiles ?? Worktrees.suggestedSetupFiles(repo: parent.url), command: parent.setupCommand,
                select: select, savesSetup: false, store: store, terminals: terminals, agent: agent, pullRequest: pull.number)
            store.setGitHub(GitHubLink(kind: .pullRequest, number: pull.number, url: pull.url, title: pull.title), for: id)
        }
        Analytics.capture(.agentStarted, ["kind": "single", "count": 1, "from_phone": false, "from_issue": false, "from_linear": false,
                                          "from_pull_request": task == nil ? job.rawValue : "own", "agent": (agent ?? Agents.standard.id).rawValue])
        return id
    }

    /// The project already on a pull request's branch: the repo's own
    /// checkout or one of its worktrees.
    static func project(on pull: GitHubPullRequest, parent: Project, store: AppStore) async -> UUID? {
        guard let path = await Worktrees.checkedOutBranches(repo: parent.url)[pull.branch] else { return nil }
        let folder = WorktreeList.resolved(path)
        return store.projects.first { ($0.id == parent.id || $0.parentID == parent.id) && WorktreeList.resolved($0.path) == folder }?.id
    }

    // MARK: Who's on what

    /// The agents already working from a repo's issues and pull requests,
    /// by number, so the page can send you to one instead of starting a
    /// second. An issue's is known by the link saved when it started, or
    /// by a branch named for it; a pull request's by its link, its branch,
    /// or the pull request GitHub reports for a worktree's branch.
    struct Running: Equatable {
        var issues: [Int: UUID] = [:]
        var pulls: [Int: UUID] = [:]
    }

    @MainActor
    static func running(issues: [GitHubIssue], pulls: [GitHubPullRequest], parent: Project, store: AppStore,
                        pullRequests: PullRequests) -> Running {
        var result = Running()
        let worktrees = store.projects.filter { $0.parentID == parent.id }
        for worktree in worktrees {
            if let link = worktree.github {
                switch link.kind {
                case .issue: result.issues[link.number] = worktree.id
                case .pullRequest: result.pulls[link.number] = worktree.id
                }
            }
            if let branch = worktree.branch {
                // Someone's pull request for an issue is often on a branch
                // named for it, and an agent reading that isn't on the issue.
                if worktree.github?.kind != .pullRequest,
                   let issue = issues.first(where: { $0.named(branch: branch) }), result.issues[issue.number] == nil {
                    result.issues[issue.number] = worktree.id
                }
                if let pull = pulls.first(where: { $0.branch == branch }), result.pulls[pull.number] == nil {
                    result.pulls[pull.number] = worktree.id
                }
            }
            if let known = pullRequests.info[worktree.id], result.pulls[known.number] == nil,
               pulls.contains(where: { $0.number == known.number }) {
                result.pulls[known.number] = worktree.id
            }
        }
        return result
    }
}
