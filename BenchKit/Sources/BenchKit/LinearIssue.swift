import Foundation

/// One of your Linear tickets, as Linear's API reports it. An agent can
/// start from one: the ticket names its branch and is handed to the agent
/// as a file. Workbench only ever reads from Linear.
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
    /// Whether it's assigned to whoever the key belongs to. Nil when the
    /// answer didn't say, as in the list of your own tickets.
    public var isMine: Bool?

    public var id: String { identifier }

    public init(identifier: String, title: String, url: URL, branchName: String, priority: Int = 0, state: String = "",
                stateType: String = "", teamKey: String = "", teamName: String = "", project: String? = nil,
                labels: [String] = [], stateColor: String? = nil, labelColors: [String: String]? = nil,
                updated: Date? = nil, isMine: Bool? = nil) {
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
        self.isMine = isMine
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
        case .failed(let message): "Linear said: \(message)"
        }
    }
}

extension LinearFailure: LocalizedError {
    public var errorDescription: String? { message }
}

/// What Workbench asks Linear's GraphQL API, and how it reads the answers.
/// Only queries: nothing here can change anything in Linear.
public enum LinearAPI {
    public static let endpoint = URL(string: "https://api.linear.app/graphql")!

    /// Where someone makes a personal API key.
    public static let keysPage = URL(string: "https://linear.app/settings/account/security")!

    /// What's asked about each ticket. Labels are capped so a long list of
    /// tickets stays well inside Linear's limit on how much one query asks.
    static let issueFields = """
    identifier title url branchName priority updatedAt \
    state { name type color } team { key name } project { name } labels(first: 10) { nodes { name color } }
    """

    /// Whose key this is.
    public static let viewerQuery = "query { viewer { name } }"

    /// Your tickets that aren't finished, most recently touched first.
    public static let assignedQuery = """
    query($types: [String!]) { viewer { assignedIssues(first: 100, orderBy: updatedAt, \
    filter: { state: { type: { in: $types } } }) { nodes { \(issueFields) } } } }
    """

    /// One ticket by its identifier, in any state.
    public static let issueQuery = "query($id: String!) { issue(id: $id) { \(issueFields) assignee { isMe } } }"

    /// The request body for a query.
    public static func body(_ query: String, variables: [String: Any] = [:]) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["query": query, "variables": variables])) ?? Data()
    }

    public static func assignedBody() -> Data {
        body(assignedQuery, variables: ["types": LinearIssue.openStateTypes])
    }

    public static func issueBody(_ identifier: String) -> Data {
        body(issueQuery, variables: ["id": identifier])
    }

    // MARK: Reading answers

    /// The `data` of an answer, or why there isn't any. `status` is the
    /// HTTP status the answer came with.
    static func data(_ reply: Data, status: Int) -> Result<[String: Any], LinearFailure> {
        let json = try? JSONSerialization.jsonObject(with: reply) as? [String: Any]
        let errors = json?["errors"] as? [[String: Any]] ?? []
        let codes = errors.compactMap { ($0["extensions"] as? [String: Any])?["code"] as? String }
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
            // The key's own tickets don't say whose they are. A ticket
            // asked for by name does, and one with nobody on it isn't yours.
            isMine: json.keys.contains("assignee") ? (assignee?["isMe"] as? Bool ?? false) : nil
        )
    }

    /// Linear's dates carry fractions of a second ("2026-11-27T09:14:03.512Z").
    static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }
}
