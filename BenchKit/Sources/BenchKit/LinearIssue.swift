import Foundation

/// One of your Linear tickets, as Linear's API reports it. An agent can
/// start from one: the ticket names its branch and is handed to the agent
/// as a file. The Mac's Linear tab can also change one (see LinearWrite).
public struct LinearIssue: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// The ticket's short name, like "ENG-412".
    public var identifier: String
    public var title: String
    public var url: URL
    /// The branch name Linear suggests. A branch with the ticket's
    /// identifier in it is what Linear's GitHub integration links up.
    public var branchName: String
    /// 0 for none, then 1 (urgent) to 4 (low), as Linear numbers them.
    public var priority: Int
    /// The status's name in its team, like "In Progress".
    public var state: String
    /// Which kind of status that is: "backlog", "unstarted", "started",
    /// "completed", "canceled", "triage" or "duplicate".
    public var stateType: String
    /// The team's key, the letters in the identifier.
    public var teamKey: String
    public var teamName: String
    /// The Linear project the ticket is in, if any.
    public var project: String?
    public var labels: [String]
    /// The status's color in Linear, as hex ("#f2c94c"). Nil from a Mac
    /// that doesn't ask for it.
    public var stateColor: String?
    /// Each label's color in Linear, as hex, by the label's name.
    public var labelColors: [String: String]?
    public var updated: Date?
    /// When it was made. Nil from a Mac that doesn't ask for it.
    public var created: Date?
    /// Whether it's assigned to whoever the key belongs to. Nil when the
    /// answer didn't say, as in the list of your own tickets.
    public var isMine: Bool?
    /// Who it's assigned to, by name. Nil for nobody, and when the answer
    /// didn't say.
    public var assignee: String?
    /// Linear's own id for the ticket, its status and its team, which
    /// changing it takes. Nil from a Mac that doesn't ask for them.
    public var linearID: String?
    public var stateID: String?
    public var teamID: String?

    public var id: String { identifier }

    public init(identifier: String, title: String, url: URL, branchName: String, priority: Int = 0, state: String = "",
                stateType: String = "", teamKey: String = "", teamName: String = "", project: String? = nil,
                labels: [String] = [], stateColor: String? = nil, labelColors: [String: String]? = nil,
                updated: Date? = nil, created: Date? = nil, isMine: Bool? = nil, assignee: String? = nil,
                linearID: String? = nil, stateID: String? = nil, teamID: String? = nil) {
        self.identifier = identifier
        self.title = title
        self.url = url
        self.branchName = branchName
        self.priority = priority
        self.state = state
        self.stateType = stateType
        self.teamKey = teamKey
        self.teamName = teamName
        self.project = project
        self.labels = labels
        self.stateColor = stateColor
        self.labelColors = labelColors
        self.updated = updated
        self.created = created
        self.isMine = isMine
        self.assignee = assignee
        self.linearID = linearID
        self.stateID = stateID
        self.teamID = teamID
    }

    /// The status kinds a ticket you could pick up is in. Finished,
    /// cancelled and untriaged tickets are left out.
    public static let openStateTypes = ["backlog", "unstarted", "started"]

    /// Already being worked on, by Linear's reckoning.
    public var isStarted: Bool { stateType == "started" }

    /// What Linear calls each priority, or nil for none.
    public var priorityName: String? {
        switch priority {
        case 1: "Urgent"
        case 2: "High"
        case 3: "Medium"
        case 4: "Low"
        default: nil
        }
    }

    /// Where a status kind sits in a list grouped the way Linear groups
    /// one: work under way first, then what's next, then the backlog.
    public static func stateRank(_ type: String) -> Int {
        switch type {
        case "started": 0
        case "unstarted": 1
        case "backlog": 2
        case "triage": 3
        case "completed": 4
        default: 5
        }
    }

    /// Tickets under their statuses, in Linear's order. Within a status
    /// they keep the order they came in, and statuses of one kind (say
    /// "In Progress" and "In Review") keep the order they first appear.
    public static func grouped(_ issues: [LinearIssue]) -> [LinearIssueGroup] {
        var groups: [LinearIssueGroup] = []
        for issue in issues {
            if let index = groups.firstIndex(where: { $0.state == issue.state && $0.stateType == issue.stateType }) {
                groups[index].issues.append(issue)
            } else {
                groups.append(LinearIssueGroup(state: issue.state, stateType: issue.stateType, stateColor: issue.stateColor, issues: [issue]))
            }
        }
        return groups.enumerated()
            .sorted { (stateRank($0.element.stateType), $0.offset) < (stateRank($1.element.stateType), $1.offset) }
            .map(\.element)
    }

    /// Tickets in one list, the newest made first, whatever their status.
    /// Ones with no date go last, and ties keep the order they came in.
    public static func newestFirst(_ issues: [LinearIssue]) -> [LinearIssue] {
        issues.enumerated()
            .sorted { a, b in
                let (first, second) = (a.element.created ?? .distantPast, b.element.created ?? .distantPast)
                return first == second ? a.offset < b.offset : first > second
            }
            .map(\.element)
    }

    /// "In Progress · Mac app · Bug, Sidebar", for a line under the title:
    /// the status, then the Linear project or else the team, then labels.
    public var summaryLine: String {
        var parts: [String] = []
        if !state.isEmpty { parts.append(state) }
        if let place = project ?? (teamName.isEmpty ? nil : teamName) { parts.append(place) }
        if !labels.isEmpty { parts.append(labels.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    /// The ticket named by "ENG-412", "eng-412" or a ticket's web address,
    /// in capitals as Linear writes it.
    public static func identifier(from text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: text), url.scheme != nil {
            let parts = url.pathComponents
            guard let at = parts.firstIndex(of: "issue"), parts.indices.contains(at + 1) else { return nil }
            text = parts[at + 1]
        }
        let halves = text.split(separator: "-", omittingEmptySubsequences: false)
        guard halves.count == 2, let key = halves.first, let number = halves.last,
              let first = key.first, first.isLetter, key.count <= 10,
              key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              !number.isEmpty, number.count <= 9, number.allSatisfy({ $0.isASCII && $0.isNumber }), Int(number) != 0
        else { return nil }
        return key.uppercased() + "-" + number
    }

    /// Whether a search matches: by identifier ("ENG-412", "412"), title,
    /// label, team or Linear project.
    public func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespaces)
        if query.isEmpty { return true }
        if identifier.localizedCaseInsensitiveContains(query) { return true }
        return title.localizedCaseInsensitiveContains(query)
            || labels.contains { $0.localizedCaseInsensitiveContains(query) }
            || teamName.localizedCaseInsensitiveContains(query)
            || (project?.localizedCaseInsensitiveContains(query) ?? false)
            || (assignee?.localizedCaseInsensitiveContains(query) ?? false)
    }

    /// Someone else's, going by a list that says whose each ticket is.
    public var isSomeoneElses: Bool { isMine == false && assignee != nil }
}

/// Which of Linear's tickets a list shows.
public enum LinearScope: Codable, Hashable, Sendable {
    /// Everything open in the teams you're on, whoever has it. Only the
    /// Mac's Linear tab offers it; the phone never asks for it.
    case all
    /// The ones assigned to you.
    case assigned
    /// The ones nobody has taken, in the teams you're on.
    case unassigned
    /// Everything open in one team, whoever has it.
    case team(key: String, name: String)

    /// The same for a team whatever it's called now.
    public var id: String {
        switch self {
        case .all: "all"
        case .assigned: "assigned"
        case .unassigned: "unassigned"
        case .team(let key, _): "team:" + key
        }
    }

    public var title: String {
        switch self {
        case .all: "All Tickets"
        case .assigned: "Assigned to You"
        case .unassigned: "Unassigned in Your Teams"
        case .team(_, let name): name
        }
    }

    public static func == (a: LinearScope, b: LinearScope) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// How a list of tickets is ordered.
public enum LinearSort: String, Codable, CaseIterable, Sendable {
    /// Under their statuses, the way Linear lists them.
    case status
    /// One list, the newest made first, whatever the status.
    case newest

    public var title: String {
        switch self {
        case .status: "By Status"
        case .newest: "Newest First"
        }
    }

    /// What Linear orders by, which decides the tickets a long list
    /// holds: the ones changed last, or the ones made last.
    var orderBy: String { self == .newest ? "createdAt" : "updatedAt" }
}

/// One of the Linear teams you're on.
public struct LinearTeam: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// The letters in its tickets' identifiers.
    public var key: String
    public var name: String
    /// Linear's own id for the team. Nil from a Mac that doesn't ask.
    public var linearID: String?
    /// The team's statuses, in the order Linear shows them. Nil from a
    /// Mac that doesn't ask for them.
    public var states: [LinearState]?

    public var id: String { key }
    public var scope: LinearScope { .team(key: key, name: name) }

    public init(key: String, name: String, linearID: String? = nil, states: [LinearState]? = nil) {
        self.key = key
        self.name = name
        self.linearID = linearID
        self.states = states
    }
}

/// One page of a list of tickets.
public struct LinearIssuePage: Equatable, Sendable {
    public var issues: [LinearIssue]
    /// Where the next page starts, or nil on the last one.
    public var next: String?

    public init(issues: [LinearIssue], next: String? = nil) {
        self.issues = issues
        self.next = next
    }
}

/// The tickets in one status, for a list grouped the way Linear's is.
public struct LinearIssueGroup: Equatable, Identifiable, Sendable {
    public var state: String
    public var stateType: String
    public var stateColor: String?
    public var issues: [LinearIssue]

    public var id: String { stateType + "/" + state }
}

/// Why Linear couldn't be asked, or didn't answer.
public enum LinearFailure: Error, Equatable, Sendable {
    /// No key has been saved yet.
    case noKey
    /// Linear turned the key down.
    case rejectedKey
    case rateLimited
    case unreachable
    case unreadable
    /// No such ticket, or none the key can see.
    case notFound(String)
    /// It's someone else's ticket, or nobody's.
    case notMine(String)
    /// The key can read but Linear won't let it change anything.
    case readOnly
    /// Anything else Linear said went wrong, in its words.
    case failed(String)

    /// What to tell the person.
    public var message: String {
        switch self {
        case .noKey: "Connect Linear in Settings first."
        case .rejectedKey: "Linear didn't accept your key. Check it in Settings."
        case .rateLimited: "Linear is asking Workbench to slow down. Try again in a few minutes."
        case .unreachable: "Couldn't reach Linear. Check your connection and try again."
        case .unreadable: "Linear sent something Workbench couldn't read."
        case .notFound(let identifier): "Linear has no ticket \(identifier) that your key can see."
        case .notMine(let identifier): "\(identifier) isn't assigned to you in Linear. Workbench only picks up your own tickets."
        case .readOnly: "Your Linear key can only read. Paste one with Write access in Settings."
        case .failed(let message): "Linear said: \(message)"
        }
    }
}

extension LinearFailure: LocalizedError {
    public var errorDescription: String? { message }
}

/// What Workbench asks Linear's GraphQL API, and how it reads the answers.
/// Only queries here; the changes the Linear tab makes are in LinearWrite.
public enum LinearAPI {
    public static let endpoint = URL(string: "https://api.linear.app/graphql")!

    /// Where someone makes a personal API key.
    public static let keysPage = URL(string: "https://linear.app/settings/account/security")!

    /// What's asked about each ticket. Labels are capped so a long list of
    /// tickets stays well inside Linear's limit on how much one query asks.
    static let issueFields = """
    id identifier title url branchName priority updatedAt createdAt \
    state { id name type color } team { id key name } project { name } labels(first: 10) { nodes { name color } }
    """

    /// Whose key this is.
    public static let viewerQuery = "query { viewer { name } }"

    /// Your tickets that aren't finished, most recently touched first.
    public static let assignedQuery = """
    query($types: [String!]) { viewer { assignedIssues(first: 100, orderBy: updatedAt, \
    filter: { state: { type: { in: $types } } }) { nodes { \(issueFields) } } } }
    """

    /// The teams you're on, with their statuses, and your own id, which
    /// assigning a ticket to yourself takes.
    public static let teamsQuery = """
    query { viewer { id teams(first: 100) { nodes { id key name \
    states(first: 50) { nodes { id name type color position } } } } } }
    """

    /// Tickets that aren't only yours, a page at a time, most recently
    /// touched or made first. Each says who has it.
    public static let scopedQuery = """
    query($filter: IssueFilter, $after: String, $order: PaginationOrderBy) { \
    issues(first: \(pageSize), after: $after, orderBy: $order, \
    filter: $filter) { nodes { \(issueFields) assignee { isMe name } } pageInfo { hasNextPage endCursor } } }
    """

    /// How many tickets one page asks for.
    public static let pageSize = 100
    /// The most tickets a list holds. A team can have thousands.
    public static let scopeLimit = 300

    /// One ticket by its identifier, in any state.
    public static let issueQuery = "query($id: String!) { issue(id: $id) { \(issueFields) assignee { isMe } } }"

    /// The request body for a query.
    public static func body(_ query: String, variables: [String: Any] = [:]) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])) ?? Data()
    }

    public static func assignedBody() -> Data {
        body(assignedQuery, variables: ["types": LinearIssue.openStateTypes])
    }

    /// Which tickets a scope means, as Linear's filter. Nil for your own
    /// tickets, which have their own query.
    static func filter(for scope: LinearScope, teams: [LinearTeam]) -> [String: Any]? {
        var filter: [String: Any] = ["state": ["type": ["in": LinearIssue.openStateTypes]]]
        switch scope {
        case .assigned: return nil
        case .all:
            filter["team"] = ["key": ["in": teams.map(\.key)]]
        case .unassigned:
            filter["assignee"] = ["null": true]
            filter["team"] = ["key": ["in": teams.map(\.key)]]
        case .team(let key, _):
            filter["team"] = ["key": ["eq": key]]
        }
        return filter
    }

    /// A page of a scope's tickets, from `after` on. Nil for your own
    /// tickets: that's `assignedBody`.
    public static func scopedBody(_ scope: LinearScope, teams: [LinearTeam], sort: LinearSort = .status, after: String? = nil) -> Data? {
        guard let filter = filter(for: scope, teams: teams) else { return nil }
        var variables: [String: Any] = ["filter": filter, "order": sort.orderBy]
        if let after { variables["after"] = after }
        return body(scopedQuery, variables: variables)
    }

    public static func issueBody(_ identifier: String) -> Data {
        body(issueQuery, variables: ["id": identifier])
    }

    // MARK: Reading answers

    /// The `data` of an answer, or why there isn't any. `status` is the
    /// HTTP status the answer came with.
    /// `writing` is true for a change, where Linear turning the key down
    /// for being forbidden means it can only read.
    static func data(_ reply: Data, status: Int, writing: Bool = false) -> Result<[String: Any], LinearFailure> {
        let json = try? JSONSerialization.jsonObject(with: reply) as? [String: Any]
        let errors = json?["errors"] as? [[String: Any]] ?? []
        let codes = errors.compactMap { ($0["extensions"] as? [String: Any])?["code"] as? String }
        if writing, status == 403 || codes.contains("FORBIDDEN")
            || errors.contains(where: { ($0["message"] as? String)?.localizedCaseInsensitiveContains("scope") == true }) {
            return .failure(.readOnly)
        }
        if status == 401 || status == 403 || codes.contains("AUTHENTICATION_ERROR") || codes.contains("FORBIDDEN") {
            return .failure(.rejectedKey)
        }
        if status == 429 || codes.contains("RATELIMITED") { return .failure(.rateLimited) }
        if let first = errors.first {
            let extensions = first["extensions"] as? [String: Any]
            let said = extensions?["userPresentableMessage"] as? String ?? first["message"] as? String ?? "Something went wrong."
            return .failure(.failed(said))
        }
        guard (200..<300).contains(status), let data = json?["data"] as? [String: Any] else { return .failure(.unreadable) }
        return .success(data)
    }

    /// The name on the key, from `viewerQuery`.
    public static func parseViewer(_ reply: Data, status: Int = 200) -> Result<String, LinearFailure> {
        data(reply, status: status).flatMap { data in
            guard let name = (data["viewer"] as? [String: Any])?["name"] as? String else { return .failure(.unreadable) }
            return .success(name)
        }
    }

    /// Your tickets, from `assignedQuery`, in the order Linear gave.
    public static func parseAssigned(_ reply: Data, status: Int = 200) -> Result<[LinearIssue], LinearFailure> {
        data(reply, status: status).flatMap { data in
            guard let viewer = data["viewer"] as? [String: Any], let issues = viewer["assignedIssues"] as? [String: Any],
                  let nodes = issues["nodes"] as? [[String: Any]] else { return .failure(.unreadable) }
            return .success(nodes.compactMap(issue))
        }
    }

    /// The teams you're on, from `teamsQuery`, by name.
    public static func parseTeams(_ reply: Data, status: Int = 200) -> Result<[LinearTeam], LinearFailure> {
        data(reply, status: status).flatMap { data in
            guard let viewer = data["viewer"] as? [String: Any], let teams = viewer["teams"] as? [String: Any],
                  let nodes = teams["nodes"] as? [[String: Any]] else { return .failure(.unreadable) }
            let found = nodes.compactMap { node -> LinearTeam? in
                guard let key = node["key"] as? String, let name = node["name"] as? String else { return nil }
                let states = ((node["states"] as? [String: Any])?["nodes"] as? [[String: Any]])?.compactMap(LinearState.init(json:))
                return LinearTeam(key: key, name: name, linearID: node["id"] as? String,
                                  states: states.map { $0.sorted { ($0.rank, $0.position) < ($1.rank, $1.position) } })
            }
            return .success(found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
    }

    /// A page of tickets, from `scopedQuery`, in the order Linear gave.
    public static func parsePage(_ reply: Data, status: Int = 200) -> Result<LinearIssuePage, LinearFailure> {
        data(reply, status: status).flatMap { data in
            guard let issues = data["issues"] as? [String: Any], let nodes = issues["nodes"] as? [[String: Any]] else {
                return .failure(.unreadable)
            }
            let info = issues["pageInfo"] as? [String: Any]
            let more = info?["hasNextPage"] as? Bool ?? false
            return .success(LinearIssuePage(issues: nodes.compactMap(issue), next: more ? info?["endCursor"] as? String : nil))
        }
    }

    /// One ticket, from `issueQuery`. Linear answers a ticket it doesn't
    /// have, or won't show this key, with an error.
    public static func parseIssue(_ reply: Data, status: Int = 200, identifier: String) -> Result<LinearIssue, LinearFailure> {
        switch data(reply, status: status) {
        case .failure(.failed): return .failure(.notFound(identifier))
        case .failure(let failure): return .failure(failure)
        case .success(let data):
            guard let found = (data["issue"] as? [String: Any]).flatMap(issue) else { return .failure(.notFound(identifier)) }
            return .success(found)
        }
    }

    static func issue(_ json: [String: Any]) -> LinearIssue? {
        guard let identifier = json["identifier"] as? String, let title = json["title"] as? String,
              let url = (json["url"] as? String).flatMap(URL.init(string:)),
              let branch = json["branchName"] as? String, !branch.isEmpty else { return nil }
        let state = json["state"] as? [String: Any]
        let team = json["team"] as? [String: Any]
        let labelNodes = (json["labels"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
        let labels = labelNodes.compactMap { $0["name"] as? String }
        var labelColors: [String: String] = [:]
        for node in labelNodes {
            if let name = node["name"] as? String, let color = node["color"] as? String { labelColors[name] = color }
        }
        let assignee = json["assignee"] as? [String: Any]
        return LinearIssue(
            identifier: identifier, title: title, url: url, branchName: branch,
            priority: (json["priority"] as? NSNumber)?.intValue ?? 0,
            state: state?["name"] as? String ?? "", stateType: state?["type"] as? String ?? "",
            teamKey: team?["key"] as? String ?? "", teamName: team?["name"] as? String ?? "",
            project: (json["project"] as? [String: Any])?["name"] as? String,
            labels: labels, stateColor: state?["color"] as? String, labelColors: labelColors.isEmpty ? nil : labelColors,
            updated: (json["updatedAt"] as? String).flatMap(date),
            created: (json["createdAt"] as? String).flatMap(date),
            // The key's own tickets don't say whose they are. A ticket
            // asked for by name does, and one with nobody on it isn't yours.
            isMine: json.keys.contains("assignee") ? (assignee?["isMe"] as? Bool ?? false) : nil,
            assignee: assignee?["name"] as? String,
            linearID: json["id"] as? String, stateID: state?["id"] as? String, teamID: team?["id"] as? String
        )
    }

    /// Linear's dates carry fractions of a second ("2026-11-27T09:14:03.512Z").
    static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }
}
