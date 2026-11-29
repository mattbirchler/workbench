import BenchKit
import Foundation
import Observation

/// The Tickets page's state: your Linear tickets, the ones you ticked,
/// and the cards you check before any agent starts.
@MainActor
@Observable
final class PickUpTicketsModel {
    enum Step { case choose, matching, review, starting }

    var step = Step.choose
    var isConnected = true
    var issues: [LinearIssue] = []
    /// True until Linear has answered once.
    var isLoading = true
    /// Why Linear couldn't be asked.
    var loadProblem: String?
    /// Tickets that already have an agent, by identifier.
    var running: [String: UUID] = [:]
    /// The tickets you ticked, by identifier.
    var chosen: Set<String> = []
    var search = ""
    var tickets: [PickupTicket] = []
    var error: String?
    /// Why a ticket didn't start, by identifier.
    var startErrors: [String: String] = [:]
    var projects: [SplitProject] = []

    private var repos: [UUID: URL] = [:]
    /// Branches already in each project's repo.
    private var existing: [UUID: Set<String>] = [:]
    /// Projects whose branches are still being read.
    private var loading: Set<UUID> = []
    /// Bumped to drop a match whose answer is no longer wanted.
    private var generation = 0

    var shown: [LinearIssue] { issues.filter { $0.matches(search) } }

    /// What's shown, under its statuses in Linear's order.
    var groups: [LinearIssueGroup] { LinearIssue.grouped(shown) }

    /// True while the cards are up, to check or while agents start.
    var isReviewing: Bool { step == .review || step == .starting }

    /// The ticked tickets, in the list's order.
    var chosenIssues: [LinearIssue] { issues.filter { chosen.contains($0.identifier) && running[$0.identifier] == nil } }

    /// What blocks each ticket from starting, by identifier.
    var problems: [String: String] {
        LinearPickup.problems(tickets, existing: existing,
                              names: Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0.name) }))
    }

    /// Also waits for branch names to load, so a clash can't slip through.
    var canStart: Bool { !tickets.isEmpty && problems.isEmpty && loading.isEmpty }

    func load(from store: AppStore) async {
        projects = TaskSplitter.projects(in: store)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        repos = TaskSplitter.repos(in: store)
        isConnected = LinearAccount.shared.isConnected
        guard isConnected else {
            isLoading = false
            return
        }
        isLoading = true
        if issues.isEmpty { show(LinearIssues.cached, store: store) }
        switch await LinearIssues.load() {
        case .success(let loaded):
            show(loaded, store: store)
            loadProblem = nil
        case .failure(let failure): loadProblem = failure.message
        }
        isLoading = false
    }

    /// Looks again at which tickets have an agent, after one starts or
    /// its worktree goes away.
    func refreshRunning(store: AppStore) { show(issues, store: store) }

    func clearChosen() { chosen = [] }

    private func show(_ loaded: [LinearIssue], store: AppStore) {
        issues = loaded
        running = TicketPickup.running(loaded, in: store)
        chosen = chosen.filter { id in loaded.contains { $0.identifier == id } && running[id] == nil }
    }

    func toggle(_ issue: LinearIssue) {
        guard running[issue.identifier] == nil else { return }
        if !chosen.insert(issue.identifier).inserted { chosen.remove(issue.identifier) }
    }

    /// Works out each ticked ticket's project, then shows the cards.
    func match(store: AppStore) {
        let picked = chosenIssues
        guard !picked.isEmpty, step == .choose else { return }
        generation += 1
        let current = generation
        step = .matching
        error = nil
        Task {
            let cards = await TicketPickup.match(picked, store: store)
            guard current == generation else { return }
            tickets = cards
            startErrors = [:]
            existing = [:]
            step = .review
            for id in Set(cards.compactMap(\.projectID)) { loadBranches(id) }
        }
    }

    /// Back to the list, ticks intact.
    func chooseAgain() {
        generation += 1
        step = .choose
    }

    func remove(_ id: String) {
        tickets.removeAll { $0.id == id }
        chosen.remove(id)
        startErrors[id] = nil
        if tickets.isEmpty { step = .choose }
    }

    func setProject(_ projectID: UUID?, for id: String) {
        guard let index = tickets.firstIndex(where: { $0.id == id }) else { return }
        tickets[index].projectID = projectID
        tickets[index].unsure = nil
        if let projectID, existing[projectID] == nil { loadBranches(projectID) }
    }

    /// Drops a match still in flight. The page calls this when it closes.
    func cancel() { generation += 1 }

    /// Starts every ticket. Ones that fail stay, with their errors. True
    /// when all of them started.
    func start(store: AppStore, terminals: TerminalManager) async -> Bool {
        guard canStart, step == .review else { return false }
        step = .starting
        startErrors = [:]
        error = nil
        let failures = await TicketPickup.start(tickets, store: store, terminals: terminals)
        Analytics.capture(.agentStarted, ["kind": "linear_pickup", "count": tickets.count - failures.count, "from_phone": false, "from_linear": true])
        tickets.removeAll { failures[$0.id] == nil }
        startErrors = failures
        // The ones that started now show their agents in the list.
        refreshRunning(store: store)
        guard !failures.isEmpty else {
            step = .choose
            return true
        }
        // A failed start can leave a branch behind; read them again.
        for id in Set(tickets.compactMap(\.projectID)) { loadBranches(id) }
        step = .review
        return false
    }

    private func loadBranches(_ projectID: UUID) {
        guard let repo = repos[projectID], !loading.contains(projectID) else { return }
        loading.insert(projectID)
        Task {
            let branches = await TaskSplitter.existingBranches(repo: repo)
            existing[projectID] = branches
            loading.remove(projectID)
        }
    }
}
