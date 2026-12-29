import BenchKit
import Foundation

/// Picks up your Linear tickets: lists them, works out which project each
/// belongs to, and starts an agent for each one you choose. The Pick Up
/// Tickets sheet and the iPhone both go through here.
@MainActor
enum TicketPickup {
    // MARK: Remembered projects

    private static var mappingsFile: URL { BenchPaths.support.appendingPathComponent("linear-projects.json") }

    /// Which project tickets from each Linear team or project went to
    /// last time, so the next one lands there without asking.
    static func mappings(file: URL? = nil) -> [String: UUID] {
        guard let data = try? Data(contentsOf: file ?? mappingsFile) else { return [:] }
        return (try? JSONDecoder().decode([String: UUID].self, from: data)) ?? [:]
    }

    static func remember(_ issue: LinearIssue, projectID: UUID, file: URL? = nil) {
        let file = file ?? mappingsFile
        var all = mappings(file: file)
        LinearPickup.remember(issue, projectID: projectID, in: &all)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: file, options: .atomic)
    }

    // MARK: Listing

    /// The agents already working on tickets, by ticket identifier.
    static func running(_ issues: [LinearIssue], in store: AppStore) -> [String: UUID] {
        let worktrees = store.projects.filter(\.isWorktree)
            .map { LinearPickup.Worktree(id: $0.id, branch: $0.branch, ticket: $0.linear?.identifier) }
        var result: [String: UUID] = [:]
        for issue in issues {
            if let id = LinearPickup.running(issue, in: worktrees) { result[issue.identifier] = id }
        }
        return result
    }

    /// A scope's tickets and which already have an agent, for another
    /// device, with the teams its menu of scopes offers. When Linear
    /// can't be asked, the last list goes with the reason.
    static func list(_ scope: LinearScope = .assigned, store: AppStore) async -> LinearTicketList {
        // The teams say where to look for tickets nobody has. Without
        // them the last ones known will do.
        var teams = LinearIssues.cachedTeams
        if case .success(let found) = await LinearIssues.teams() { teams = found }
        switch await LinearIssues.load(scope, teams: teams) {
        case .success(let loaded):
            return LinearTicketList(issues: loaded.issues, running: running(loaded.issues, in: store),
                                    scope: scope, teams: teams, hasMore: loaded.hasMore)
        case .failure(let failure):
            let last = LinearIssues.cached(scope)
            return LinearTicketList(issues: last.issues, running: running(last.issues, in: store), problem: failure.message,
                                    scope: scope, teams: teams, hasMore: last.hasMore)
        }
    }

    /// Cards for the tickets another device picked, by identifier, with
    /// what it needs to check them: the projects, and each one's branches.
    /// Only tickets from the list they were picked from count, and ones
    /// with an agent already are left out.
    static func match(identifiers: [String], scope: LinearScope = .assigned, store: AppStore) async -> TicketMatchResult {
        var mine = LinearIssues.cached(scope).issues
        if mine.isEmpty, case .success(let loaded) = await LinearIssues.load(scope, teams: LinearIssues.cachedTeams) { mine = loaded.issues }
        let busy = running(mine, in: store)
        let picked = mine.filter { identifiers.contains($0.identifier) && busy[$0.identifier] == nil }
        let projects = TaskSplitter.projects(in: store)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let repos = TaskSplitter.repos(in: store)
        let tickets = await match(picked, store: store)
        var existing: [UUID: [String]] = [:]
        // Every project's branches, so a ticket moved to another project
        // on the phone can be checked there too.
        for project in projects {
            if let repo = repos[project.id] { existing[project.id] = Array(await TaskSplitter.existingBranches(repo: repo)) }
        }
        return TicketMatchResult(tickets: tickets, projects: projects, existingBranches: existing)
    }

    // MARK: Matching

    /// The tickets as cards, each with its project: the one remembered
    /// for its team or Linear project, else Claude's guess. Claude is only
    /// asked when something isn't remembered, and if it can't be asked the
    /// cards simply ask you.
    static func match(_ issues: [LinearIssue], store: AppStore) async -> [PickupTicket] {
        let projects = TaskSplitter.projects(in: store)
        let mappings = mappings()
        let asking = LinearPickup.unmatched(issues, mappings: mappings, projects: projects)
        var guesses: [String: LinearPickup.Guess] = [:]
        if !asking.isEmpty {
            let profile = store.selectedProjectID.map { ClaudeAccounts.shared.profile(store.claudeAccountID(for: $0)) } ?? ClaudeAccounts.shared.main
            guesses = await guess(asking, projects: projects, profile: profile)
        }
        return LinearPickup.cards(for: issues, mappings: mappings, guesses: guesses, projects: projects)
    }

    private nonisolated static func guess(_ issues: [LinearIssue], projects: [SplitProject], profile: ClaudeProfile) async -> [String: LinearPickup.Guess] {
        let reply = await Task.detached(priority: .userInitiated) {
            AgentRunner.ask(LinearPickup.input(issues: issues, projects: projects),
                            instructions: LinearPickup.instructions, timeout: 60, profile: profile)
        }.value
        return reply.flatMap { try? LinearPickup.parse($0, projects: projects) } ?? [:]
    }

    // MARK: Brain Dump

    /// Ties Brain Dump tasks that name one of your tickets to it. With
    /// Linear not connected, or not answering, the tasks come back as
    /// they were.
    static func attachTickets(to tasks: [DraftTask], projects: Set<UUID>) async -> [DraftTask] {
        guard LinearAccount.shared.isConnected, !tasks.isEmpty else { return tasks }
        var issues = LinearIssues.cached
        if issues.isEmpty, case .success(let loaded) = await LinearIssues.load() { issues = loaded }
        return LinearPickup.attaching(issues, to: tasks, mappings: mappings(), projects: projects)
    }

    // MARK: Starting

    /// Starts an agent for each ticket, one at a time, without moving the
    /// selection. Returns why each failure failed, by ticket identifier;
    /// empty when everything started. Each ticket that starts teaches
    /// Workbench where tickets like it go. `anyones` lets tickets start
    /// that aren't assigned to you, as the Tickets page's wider lists do.
    static func start(_ tickets: [PickupTicket], anyones: Bool = false, store: AppStore, terminals: TerminalManager) async -> [String: String] {
        var failures: [String: String] = [:]
        for ticket in tickets {
            guard let projectID = ticket.projectID, let parent = store.project(projectID) else {
                failures[ticket.id] = "This project is no longer in Workbench."
                continue
            }
            do {
                let prepared = try await LinearAgent.prepare(ticket.issue.identifier, anyones: anyones)
                try await LinearAgent.start(prepared, parent: parent, branch: ticket.branch.trimmingCharacters(in: .whitespaces),
                                            base: await AgentLauncher.preferredBase(repo: parent.url),
                                            prompt: LinearTask.prompt(for: prepared.issue, adding: ticket.more),
                                            select: false, store: store, terminals: terminals)
                // From what Linear said, not what the card carried.
                remember(prepared.issue, projectID: projectID)
            } catch {
                failures[ticket.id] = error.localizedDescription
            }
        }
        return failures
    }
}
