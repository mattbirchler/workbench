import Foundation

/// One of a team's statuses in Linear, like "In Review": a column on the
/// Linear tab's board, and somewhere a ticket can be moved to.
public struct LinearState: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// "backlog", "unstarted", "started", "completed", "canceled",
    /// "triage" or "duplicate".
    public var type: String
    public var color: String?
    /// Where Linear puts it among statuses of the same kind.
    public var position: Double

    public init(id: String, name: String, type: String, color: String? = nil, position: Double = 0) {
        self.id = id
        self.name = name
        self.type = type
        self.color = color
        self.position = position
    }

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String, let name = json["name"] as? String, let type = json["type"] as? String else { return nil }
        self.init(id: id, name: name, type: type, color: json["color"] as? String,
                  position: (json["position"] as? NSNumber)?.doubleValue ?? 0)
    }

    /// Where the kind sits on a board: the backlog first, then what's
    /// next, work under way, and finished, the way Linear lays one out.
    public var rank: Int { LinearState.boardRank(type) }

    public static func boardRank(_ type: String) -> Int {
        switch type {
        case "triage": 0
        case "backlog": 1
        case "unstarted": 2
        case "started": 3
        case "completed": 4
        case "canceled": 5
        default: 6
        }
    }
}

/// A board column: every team's status of one name and kind, so a
/// ticket from any team can be dropped in it.
public struct LinearColumn: Equatable, Identifiable, Sendable {
    public var name: String
    public var type: String
    public var color: String?
    /// Each team's status in this column, by team key.
    public var states: [String: LinearState]
    public var issues: [LinearIssue]

    public var id: String { type + "/" + name }

    /// The status a ticket from `teamKey` takes when it's dropped here,
    /// or nil when its team has no status of this name.
    public func state(forTeam teamKey: String) -> LinearState? { states[teamKey] }

    /// Columns for a board: each status the teams have, in Linear's order,
    /// with the tickets in it. Statuses of the same name and kind share a
    /// column. A ticket in a status no team listed gets a column of its
    /// own. Triage and duplicates stay off unless a ticket is in one.
    public static func board(_ issues: [LinearIssue], teams: [LinearTeam]) -> [LinearColumn] {
        var columns: [LinearColumn] = []
        var order: [String: (rank: Int, position: Double, seen: Int)] = [:]
        func index(_ name: String, _ type: String, _ color: String?) -> Int {
            if let at = columns.firstIndex(where: { $0.name == name && $0.type == type }) { return at }
            columns.append(LinearColumn(name: name, type: type, color: color, states: [:], issues: []))
            return columns.count - 1
        }
        for team in teams {
            for state in team.states ?? [] where state.type != "triage" && state.type != "duplicate" {
                let at = index(state.name, state.type, state.color)
                columns[at].states[team.key] = state
                let key = columns[at].id
                let seen = order[key]?.seen ?? order.count
                order[key] = (state.rank, min(order[key]?.position ?? state.position, state.position), seen)
            }
        }
        for issue in issues {
            let at = index(issue.state, issue.stateType, issue.stateColor)
            columns[at].issues.append(issue)
            let key = columns[at].id
            if order[key] == nil { order[key] = (LinearState.boardRank(issue.stateType), .infinity, order.count) }
        }
        return columns.sorted { a, b in
            let (x, y) = (order[a.id]!, order[b.id]!)
            return (x.rank, x.position, x.seen) < (y.rank, y.position, y.seen)
        }
    }
}

/// A change to one ticket, as the Linear tab makes it.
public enum LinearChange: Equatable, Sendable {
    case state(LinearState)
    /// 0 for none, then 1 (urgent) to 4 (low).
    case priority(Int)
    /// A person's Linear id, or nil to take it off everyone.
    case assignee(id: String?, name: String?, isMe: Bool)

    /// What Linear's issueUpdate is handed.
    var input: [String: Any] {
        switch self {
        case .state(let state): ["stateId": state.id]
        case .priority(let priority): ["priority": priority]
        case .assignee(let id, _, _): ["assigneeId": id ?? NSNull()]
        }
    }

    /// The ticket as it will be once Linear has it, to show straight away.
    public func applied(to issue: LinearIssue) -> LinearIssue {
        var issue = issue
        switch self {
        case .state(let state):
            issue.state = state.name
            issue.stateType = state.type
            issue.stateColor = state.color
            issue.stateID = state.id
        case .priority(let priority):
            issue.priority = priority
        case .assignee(let id, let name, let isMe):
            issue.assignee = id == nil ? nil : name
            issue.isMine = id == nil ? false : isMe
        }
        return issue
    }
}

/// What the Linear tab changes in Linear, and how it reads the answers.
/// Only the tab writes: agents, the phone and `bench` only ever read.
/// A key without Write access is told so, in `LinearFailure.readOnly`.
extension LinearAPI {
    /// Changes one ticket, and asks for it back as it now is.
    public static let updateMutation = """
    mutation($id: String!, $input: IssueUpdateInput!) { issueUpdate(id: $id, input: $input) { \
    success issue { \(issueFields) assignee { isMe name } } } }
    """

    /// Adds a comment to a ticket.
    public static let commentMutation = """
    mutation($input: CommentCreateInput!) { commentCreate(input: $input) { \
    success comment { body createdAt user { name } } } }
    """

    /// Your own id in Linear, from the answer to `teamsQuery`.
    public static func parseViewerID(_ reply: Data, status: Int = 200) -> String? {
        guard case .success(let data) = data(reply, status: status) else { return nil }
        return (data["viewer"] as? [String: Any])?["id"] as? String
    }

    /// Asks Linear to make a change to the ticket with this id, which
    /// can be its identifier ("ENG-412").
    public static func updateBody(_ id: String, _ change: LinearChange) -> Data {
        body(updateMutation, variables: ["id": id, "input": change.input])
    }

    public static func commentBody(_ issueID: String, text: String) -> Data {
        body(commentMutation, variables: ["input": ["issueId": issueID, "body": text]])
    }

    /// The ticket as Linear has it after a change.
    public static func parseUpdate(_ reply: Data, status: Int = 200) -> Result<LinearIssue, LinearFailure> {
        data(reply, status: status, writing: true).flatMap { data in
            guard let update = data["issueUpdate"] as? [String: Any], update["success"] as? Bool == true,
                  let found = (update["issue"] as? [String: Any]).flatMap(issue) else { return .failure(.unreadable) }
            return .success(found)
        }
    }

    /// The comment Linear made.
    public static func parseComment(_ reply: Data, status: Int = 200) -> Result<LinearTicket.Comment, LinearFailure> {
        data(reply, status: status, writing: true).flatMap { data in
            guard let made = data["commentCreate"] as? [String: Any], made["success"] as? Bool == true,
                  let comment = made["comment"] as? [String: Any], let body = comment["body"] as? String else { return .failure(.unreadable) }
            return .success(LinearTicket.Comment(author: (comment["user"] as? [String: Any])?["name"] as? String ?? "You",
                                                 date: (comment["createdAt"] as? String).flatMap(date), body: body))
        }
    }
}
