import BenchKit
import Foundation
import Observation

/// The Linear tab's state: the tickets in the scope you chose, how
/// they're laid out and filtered, the one whose details are open, the ones
/// you ticked, and the cards you check before any agent starts. Changes
/// to a ticket show at once and go back if Linear turns them down.
@MainActor
@Observable
final class PickUpTicketsModel {
    enum Step { case choose, matching, review, starting }

    var step = Step.choose
    var isConnected = true
    var issues: [LinearIssue] = []
    /// Whose tickets the list shows. It's remembered between launches.
    private(set) var scope: LinearScope
    /// How the list is ordered. It's remembered between launches.
    private(set) var sort: LinearSort
    /// The teams you're on, for the scope's menu.
    var teams: [LinearTeam] = []
    /// True when Linear has more tickets in this scope than the list holds.
    var hasMore = false
    /// True until Linear has answered once.
    var isLoading = true
    /// Why Linear couldn't be asked.
    var loadProblem: String?
    /// Tickets that already have an agent, by identifier.
    var running: [String: UUID] = [:]
    /// The tickets you ticked, by identifier.
    var chosen: Set<String> = []
    var search = ""
    /// Only tickets with one of these labels, when any are chosen.
    var labelFilter: Set<String> = []
    /// Only tickets in one of these Linear projects, when any are chosen.
    /// `Self.noProject` stands for tickets in none.
    var projectFilter: Set<String> = []
    /// A board of columns, or a list. It's remembered between launches.
    private(set) var layout: LinearLayout
    /// The ticket whose details are open beside the list, by identifier.
    var openIssue: String?
    /// The open ticket in full, once Linear has sent it.
    var detail: LinearTicket?
    var isLoadingDetail = false
    var detailProblem: String?
    /// Tickets with a change on its way to Linear, by identifier.
    var saving: Set<String> = []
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
    /// Bumped to drop a list asked for before the scope changed.
    private var loadGeneration = 0

    private static let scopeKey = "linearTicketsScope"

    /// The scope chosen last time, or every ticket in your teams.
    static var savedScope: LinearScope {
        UserDefaults.standard.data(forKey: scopeKey).flatMap { try? JSONDecoder().decode(LinearScope.self, from: $0) } ?? .all
    }

    private static let sortKey = "linearTicketsSort"
    private static let layoutKey = "linearTicketsLayout"

    /// The layout chosen last time, or the board.
    static var savedLayout: LinearLayout {
        UserDefaults.standard.string(forKey: layoutKey).flatMap(LinearLayout.init(rawValue:)) ?? .board
    }

    /// What the project filter calls tickets in no Linear project.
    static let noProject = "\u{0}none"

    /// The order chosen last time, or Linear's own, under statuses.
    static var savedSort: LinearSort {
        UserDefaults.standard.string(forKey: sortKey).flatMap(LinearSort.init(rawValue:)) ?? .status
    }

    init(scope: LinearScope = PickUpTicketsModel.savedScope, sort: LinearSort = PickUpTicketsModel.savedSort,
         layout: LinearLayout = PickUpTicketsModel.savedLayout) {
        self.scope = scope
        self.sort = sort
        self.layout = layout
    }

    /// The scopes on offer: everything, yours, nobody's, then each team
    /// you're on. The one showing stays in the list even if its team has gone.
    var scopes: [LinearScope] {
        let all = [.all, .assigned, .unassigned] + teams.map(\.scope)
        return all.contains(scope) ? all : all + [scope]
    }

    /// How many scopes come before the teams, which sit under a line.
    static let fixedScopes = 3

    func setLayout(_ new: LinearLayout) {
        layout = new
        UserDefaults.standard.set(new.rawValue, forKey: Self.layoutKey)
    }

    /// Shows another scope's tickets, and unticks the ones from the last.
    func setScope(_ new: LinearScope, store: AppStore) {
        guard new != scope, step == .choose else { return }
        scope = new
        if let data = try? JSONEncoder().encode(new) { UserDefaults.standard.set(data, forKey: Self.scopeKey) }
        issues = []
        chosen = []
        labelFilter = []
        projectFilter = []
        hasMore = false
        loadProblem = nil
        Task { await load(from: store) }
    }

    /// Orders the list another way. A list too long to hold everything
    /// asks Linear again, since the newest tickets and the ones changed
    /// last aren't the same ones.
    func setSort(_ new: LinearSort, store: AppStore) {
        guard new != sort, step == .choose else { return }
        sort = new
        UserDefaults.standard.set(new.rawValue, forKey: Self.sortKey)
        if hasMore { Task { await load(from: store) } }
    }

    /// What the filters leave, in the order chosen.
    var shown: [LinearIssue] {
        let matching = issues.filter { issue in
            issue.matches(search)
                && (labelFilter.isEmpty || issue.labels.contains(where: labelFilter.contains))
                && (projectFilter.isEmpty || projectFilter.contains(issue.project ?? Self.noProject))
        }
        return sort == .newest ? LinearIssue.newestFirst(matching) : matching
    }

    /// True when a filter or a search hides some tickets.
    var isFiltered: Bool { !search.isEmpty || !labelFilter.isEmpty || !projectFilter.isEmpty }

    func clearFilters() {
        search = ""
        labelFilter = []
        projectFilter = []
    }

    /// Every label on the tickets, by name, with its color.
    var labels: [(name: String, color: String?)] {
        var found: [String: String?] = [:]
        for issue in issues {
            for label in issue.labels where found[label] == nil { found[label] = issue.labelColors?[label] }
        }
        // A label filtered on stays in the menu, so it can be cleared.
        for label in labelFilter where found[label] == nil { found[label] = .some(nil) }
        return found.map { ($0.key, $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Every Linear project the tickets are in, by name.
    var linearProjects: [String] {
        let found = Set(issues.compactMap(\.project)).union(projectFilter.subtracting([Self.noProject]))
        return found.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// True when some ticket is in no Linear project.
    var hasTicketsWithoutProject: Bool { issues.contains { $0.project == nil } }

    func toggleLabel(_ name: String) {
        if !labelFilter.insert(name).inserted { labelFilter.remove(name) }
    }

    func toggleProject(_ name: String) {
        if !projectFilter.insert(name).inserted { projectFilter.remove(name) }
    }

    /// The board's columns: each of your teams' statuses, with what's shown.
    var columns: [LinearColumn] { LinearColumn.board(shown, teams: teams) }

    /// The statuses a ticket can move to: its team's, in board order.
    func states(for issue: LinearIssue) -> [LinearState] {
        teams.first { $0.key == issue.teamKey }?.states?.filter { $0.type != "triage" && $0.type != "duplicate" } ?? []
    }

    /// A ticket on the list by identifier.
    func issue(_ identifier: String?) -> LinearIssue? {
        guard let identifier else { return nil }
        return issues.first { $0.identifier == identifier }
    }

    // MARK: Changing tickets

    /// Moves a ticket to a board column: its team's status there.
    func move(_ identifier: String, to column: LinearColumn) {
        guard let issue = issue(identifier), issue.state != column.name || issue.stateType != column.type else { return }
        guard let state = column.state(forTeam: issue.teamKey) else {
            Toasts.shared.show("\(issue.teamName.isEmpty ? issue.teamKey : issue.teamName) has no “\(column.name)” status",
                               subtitle: "\(identifier) stays where it is.", tone: .warning)
            return
        }
        change(issue, .state(state))
    }

    /// Assigns a ticket to you, or takes it off whoever has it.
    func assign(_ issue: LinearIssue, toMe: Bool) {
        Task {
            if toMe, LinearIssues.viewerID == nil { _ = await LinearIssues.teams() }
            guard !toMe || LinearIssues.viewerID != nil else {
                Toasts.shared.show("Couldn't assign \(issue.identifier)", subtitle: "Linear didn't say who you are. Try again.", tone: .error)
                return
            }
            change(issue, .assignee(id: toMe ? LinearIssues.viewerID : nil, name: toMe ? LinearAccount.shared.name : nil, isMe: toMe))
        }
    }

    /// Makes a change, showing it straight away. If Linear turns it down
    /// the ticket goes back the way it was and a note says why.
    func change(_ issue: LinearIssue, _ change: LinearChange) {
        guard let at = issues.firstIndex(where: { $0.identifier == issue.identifier }) else { return }
        let before = issues[at]
        issues[at] = change.applied(to: before)
        if detail?.issue.identifier == issue.identifier { detail?.issue = issues[at] }
        saving.insert(issue.identifier)
        Task {
            let result = await LinearIssues.update(before, change)
            saving.remove(issue.identifier)
            guard let now = issues.firstIndex(where: { $0.identifier == issue.identifier }) else { return }
            switch result {
            case .success(var changed):
                // A list of your own doesn't say whose each ticket is.
                if issues[now].isMine == nil, before.isMine == nil, changed.isMine == true { changed.isMine = nil }
                issues[now] = changed
            case .failure(let failure):
                issues[now] = before
                Toasts.shared.show("Couldn't change \(issue.identifier)", subtitle: failure.message, tone: .error, for: .seconds(8))
            }
            if detail?.issue.identifier == issue.identifier { detail?.issue = issues[now] }
        }
    }

    /// Takes a change Linear has, made here or by an agent starting.
    func took(_ changed: LinearIssue) {
        guard !saving.contains(changed.identifier), let at = issues.firstIndex(where: { $0.identifier == changed.identifier }) else { return }
        var changed = changed
        // A list of your own doesn't say whose each ticket is.
        if issues[at].isMine == nil, changed.isMine == true { changed.isMine = nil }
        issues[at] = changed
        if detail?.issue.identifier == changed.identifier { detail?.issue = changed }
    }

    // MARK: Details

    /// Opens a ticket's details beside the list, and asks Linear for the
    /// rest of it: the description and comments.
    func showDetails(_ identifier: String?) {
        openIssue = identifier
        detailProblem = nil
        guard let identifier, let issue = issue(identifier) else {
            detail = nil
            return
        }
        // What the list has, until the rest comes.
        if detail?.issue.identifier != identifier { detail = LinearTicket(issue: issue) }
        isLoadingDetail = true
        Task {
            let result = await LinearIssues.ticket(identifier, anyones: true)
            guard openIssue == identifier else { return }
            isLoadingDetail = false
            switch result {
            case .success(var ticket):
                // The list's copy is the one changes are made to.
                if let current = self.issue(identifier) { ticket.issue = current }
                detail = ticket
            case .failure(let failure): detailProblem = failure.message
            }
        }
    }

    /// Adds a comment to the open ticket. True when Linear took it.
    func addComment(_ text: String) async -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let issue = detail?.issue else { return false }
        switch await LinearIssues.comment(on: issue, text) {
        case .success(let comment):
            if detail?.issue.identifier == issue.identifier { detail?.comments.append(comment) }
            return true
        case .failure(let failure):
            Toasts.shared.show("Couldn't comment on \(issue.identifier)", subtitle: failure.message, tone: .error, for: .seconds(8))
            return false
        }
    }

    /// Checks one ticket's project and branch, then shows its card, the
    /// same way picking up ticked tickets does.
    func pickUp(_ issue: LinearIssue, store: AppStore) {
        guard running[issue.identifier] == nil, step == .choose else { return }
        chosen = [issue.identifier]
        match(store: store)
    }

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
        loadGeneration += 1
        let current = loadGeneration
        isLoading = true
        if issues.isEmpty { show(LinearIssues.cached(scope, sort: sort), store: store) }
        if teams.isEmpty { teams = LinearIssues.cachedTeams }
        // The teams fill the menu, and say where to look for tickets
        // nobody has. The list is still worth showing without them.
        if scope == .unassigned || scope == .all {
            if case .success(let found) = await LinearIssues.teams() { teams = found }
            guard current == loadGeneration else { return }
        } else {
            Task { if case .success(let found) = await LinearIssues.teams() { teams = found } }
        }
        let result = await LinearIssues.load(scope, teams: teams, sort: sort)
        guard current == loadGeneration else { return }
        switch result {
        case .success(let loaded):
            show(loaded, store: store)
            loadProblem = nil
        case .failure(let failure): loadProblem = failure.message
        }
        isLoading = false
    }

    /// Looks again at which tickets have an agent, after one starts or
    /// its worktree goes away.
    func refreshRunning(store: AppStore) { show(LinearIssues.Scoped(issues: issues, hasMore: hasMore), store: store) }

    func clearChosen() { chosen = [] }

    private func show(_ loaded: LinearIssues.Scoped, store: AppStore) {
        issues = loaded.issues
        hasMore = loaded.hasMore
        running = TicketPickup.running(loaded.issues, in: store)
        chosen = chosen.filter { id in loaded.issues.contains { $0.identifier == id } && running[id] == nil }
        // Changes still on their way keep showing.
        if let open = openIssue, let fresh = issue(open), detail?.issue.identifier == open { detail?.issue = fresh }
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
        let failures = await TicketPickup.start(tickets, anyones: scope != .assigned, store: store, terminals: terminals)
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

/// How the Linear tab lays tickets out.
enum LinearLayout: String, CaseIterable {
    /// Columns by status, the way Linear's board is.
    case board
    /// One line each, under statuses or newest first.
    case list

    var title: String {
        switch self {
        case .board: "Board"
        case .list: "List"
        }
    }

    var symbol: String {
        switch self {
        case .board: "rectangle.split.3x1"
        case .list: "list.bullet"
        }
    }
}
