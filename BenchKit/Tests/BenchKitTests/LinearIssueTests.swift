import Foundation
import Testing
@testable import BenchKit

private let assignedJSON = Data(#"""
{"data": {"viewer": {"assignedIssues": {"nodes": [
  {"identifier": "ENG-412", "title": "Sidebar flickers on wake", "url": "https://linear.app/acme/issue/ENG-412/sidebar-flickers-on-wake",
   "branchName": "matt/eng-412-sidebar-flickers-on-wake", "priority": 2, "updatedAt": "2026-11-27T09:14:03.512Z",
   "createdAt": "2026-11-02T08:00:00.000Z",
   "state": {"name": "In Progress", "type": "started", "color": "#f2c94c"}, "team": {"key": "ENG", "name": "Engineering"},
   "project": {"name": "Mac app"}, "labels": {"nodes": [{"name": "Bug", "color": "#eb5757"}, {"name": "Sidebar"}]}},
  {"identifier": "MOB-7", "title": "Add a dark mode toggle", "url": "https://linear.app/acme/issue/MOB-7/add-a-dark-mode-toggle",
   "branchName": "matt/mob-7-add-a-dark-mode-toggle", "priority": 0, "updatedAt": "2026-11-20T10:00:00Z",
   "state": {"name": "Todo", "type": "unstarted"}, "team": {"key": "MOB", "name": "Mobile"},
   "project": null, "labels": {"nodes": []}},
  {"identifier": "ENG-9", "title": "No branch name, so it's skipped", "url": "https://linear.app/acme/issue/ENG-9/x"}
]}}}}
"""#.utf8)

struct LinearIssueTests {
    @Test func parsesYourTicketsInOrder() throws {
        let issues = try LinearAPI.parseAssigned(assignedJSON).get()
        #expect(issues.map(\.identifier) == ["ENG-412", "MOB-7"])
        let first = issues[0]
        #expect(first.branchName == "matt/eng-412-sidebar-flickers-on-wake")
        #expect(first.priority == 2)
        #expect(first.state == "In Progress")
        #expect(first.isStarted)
        #expect(first.teamKey == "ENG")
        #expect(first.project == "Mac app")
        #expect(first.labels == ["Bug", "Sidebar"])
        #expect(first.updated != nil)
        #expect(first.created == LinearAPI.date("2026-11-02T08:00:00.000Z"))
        #expect(issues[1].created == nil)
        #expect(first.isMine == nil)
        #expect(issues[1].project == nil)
        #expect(issues[1].updated != nil)
        #expect(!issues[1].isStarted)
    }

    @Test func noTicketsIsAnEmptyList() throws {
        let empty = Data(#"{"data":{"viewer":{"assignedIssues":{"nodes":[]}}}}"#.utf8)
        #expect(try LinearAPI.parseAssigned(empty).get().isEmpty)
    }

    @Test func aRejectedKeySaysSo() {
        let rejected = Data(#"{"errors":[{"message":"Authentication required, not authenticated","extensions":{"code":"AUTHENTICATION_ERROR"}}]}"#.utf8)
        #expect(LinearAPI.parseAssigned(rejected, status: 401) == .failure(.rejectedKey))
        // Older answers came back as 400 with only the code to go on.
        #expect(LinearAPI.parseViewer(rejected, status: 400) == .failure(.rejectedKey))
        #expect(LinearAPI.parseViewer(Data(), status: 401) == .failure(.rejectedKey))
    }

    @Test func tooManyRequestsSaysSo() {
        let limited = Data(#"{"errors":[{"message":"Rate limit exceeded","extensions":{"code":"RATELIMITED"}}]}"#.utf8)
        #expect(LinearAPI.parseAssigned(limited, status: 429) == .failure(.rateLimited))
        #expect(LinearAPI.parseAssigned(limited, status: 400) == .failure(.rateLimited))
    }

    @Test func otherErrorsCarryLinearsWords() {
        let wrong = Data(#"{"errors":[{"message":"Cannot query field \"nope\"","extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}"#.utf8)
        #expect(LinearAPI.parseAssigned(wrong, status: 400) == .failure(.failed(#"Cannot query field "nope""#)))
        let friendly = Data(#"{"errors":[{"message":"x","extensions":{"userPresentableMessage":"Try later."}}]}"#.utf8)
        #expect(LinearAPI.parseViewer(friendly) == .failure(.failed("Try later.")))
    }

    @Test func nonsenseIsUnreadable() {
        #expect(LinearAPI.parseAssigned(Data("<html>".utf8)) == .failure(.unreadable))
        #expect(LinearAPI.parseAssigned(Data(#"{"data":{"viewer":{}}}"#.utf8)) == .failure(.unreadable))
        #expect(LinearAPI.parseViewer(Data(#"{"data":{"viewer":{"name":"Matt"}}}"#.utf8), status: 500) == .failure(.unreadable))
    }

    @Test func readsTheNameOnTheKey() {
        #expect(LinearAPI.parseViewer(Data(#"{"data":{"viewer":{"name":"Matt B"}}}"#.utf8)) == .success("Matt B"))
    }

    @Test func oneTicketSaysWhoseItIs() throws {
        func reply(_ assignee: String) -> Data {
            Data(#"""
            {"data":{"issue":{"identifier":"ENG-412","title":"T","url":"https://linear.app/acme/issue/ENG-412/t",
            "branchName":"matt/eng-412-t","priority":1,"state":{"name":"Done","type":"completed"},
            "team":{"key":"ENG","name":"Engineering"},"labels":{"nodes":[]},"assignee":\#(assignee)}}}
            """#.utf8)
        }
        #expect(try LinearAPI.parseIssue(reply(#"{"isMe":true}"#), identifier: "ENG-412").get().isMine == true)
        #expect(try LinearAPI.parseIssue(reply(#"{"isMe":false}"#), identifier: "ENG-412").get().isMine == false)
        #expect(try LinearAPI.parseIssue(reply("null"), identifier: "ENG-412").get().isMine == false)
    }

    @Test func aMissingTicketIsNotFound() {
        let missing = Data(#"{"errors":[{"message":"Entity not found: Issue","extensions":{"code":"INPUT_ERROR"}}],"data":null}"#.utf8)
        #expect(LinearAPI.parseIssue(missing, identifier: "ENG-999") == .failure(.notFound("ENG-999")))
        #expect(LinearAPI.parseIssue(Data(#"{"data":{"issue":null}}"#.utf8), identifier: "ENG-999") == .failure(.notFound("ENG-999")))
        // A bad key is still a bad key, not a missing ticket.
        #expect(LinearAPI.parseIssue(Data(), status: 401, identifier: "ENG-999") == .failure(.rejectedKey))
    }

    @Test func readsIdentifiersHoweverTheyreWritten() {
        #expect(LinearIssue.identifier(from: "ENG-412") == "ENG-412")
        #expect(LinearIssue.identifier(from: " eng-412 ") == "ENG-412")
        #expect(LinearIssue.identifier(from: "A1-3") == "A1-3")
        #expect(LinearIssue.identifier(from: "https://linear.app/acme/issue/ENG-412/sidebar-flickers") == "ENG-412")
        #expect(LinearIssue.identifier(from: "https://linear.app/acme/issue/eng-412") == "ENG-412")
        #expect(LinearIssue.identifier(from: "412") == nil)
        #expect(LinearIssue.identifier(from: "#412") == nil)
        #expect(LinearIssue.identifier(from: "ENG-") == nil)
        #expect(LinearIssue.identifier(from: "ENG-0") == nil)
        #expect(LinearIssue.identifier(from: "1A-3") == nil)
        #expect(LinearIssue.identifier(from: "feat/eng-412-x") == nil)
        #expect(LinearIssue.identifier(from: "https://linear.app/acme/project/mac-app") == nil)
    }

    @Test func searchMatchesWhatYoudType() throws {
        let issue = try LinearAPI.parseAssigned(assignedJSON).get()[0]
        #expect(issue.matches(""))
        #expect(issue.matches("eng-412"))
        #expect(issue.matches("412"))
        #expect(issue.matches("flickers"))
        #expect(issue.matches("bug"))
        #expect(issue.matches("engineering"))
        #expect(issue.matches("mac app"))
        #expect(!issue.matches("dark mode"))
    }

    @Test func theSummaryLineSaysWhereATicketStands() throws {
        let issues = try LinearAPI.parseAssigned(assignedJSON).get()
        #expect(issues[0].summaryLine == "In Progress · Mac app · Bug, Sidebar")
        #expect(issues[1].summaryLine == "Todo · Mobile")
    }

    @Test func colorsComeAlongWhenLinearGivesThem() throws {
        let issues = try LinearAPI.parseAssigned(assignedJSON).get()
        #expect(issues[0].stateColor == "#f2c94c")
        #expect(issues[0].labelColors == ["Bug": "#eb5757"])
        #expect(issues[1].stateColor == nil)
        #expect(issues[1].labelColors == nil)
        #expect(issues[0].priorityName == "High")
        #expect(issues[1].priorityName == nil)
    }

    @Test func aTicketSavedBeforeColorsStillReads() throws {
        let old = Data(#"""
        {"identifier":"ENG-1","title":"T","url":"https://linear.app/acme/issue/ENG-1","branchName":"b","priority":0,
         "state":"Todo","stateType":"unstarted","teamKey":"ENG","teamName":"Engineering","labels":["Bug"]}
        """#.utf8)
        let issue = try JSONDecoder().decode(LinearIssue.self, from: old)
        #expect(issue.labels == ["Bug"])
        #expect(issue.stateColor == nil)
    }

    @Test func groupsFollowLinearsOrder() {
        func issue(_ id: String, _ state: String, _ type: String) -> LinearIssue {
            LinearIssue(identifier: id, title: id, url: URL(string: "https://linear.app/acme/issue/\(id)")!, branchName: "b",
                        state: state, stateType: type)
        }
        let groups = LinearIssue.grouped([
            issue("A-1", "Backlog", "backlog"), issue("A-2", "In Review", "started"), issue("A-3", "Todo", "unstarted"),
            issue("A-4", "In Progress", "started"), issue("A-5", "In Review", "started"), issue("A-6", "Backlog", "backlog"),
        ])
        #expect(groups.map(\.state) == ["In Review", "In Progress", "Todo", "Backlog"])
        #expect(groups[0].issues.map(\.identifier) == ["A-2", "A-5"])
        #expect(groups[3].issues.map(\.identifier) == ["A-1", "A-6"])
        #expect(LinearIssue.grouped([]).isEmpty)
    }

    @Test func parsesTheTeamsYoureOnByName() throws {
        let reply = Data(#"""
        {"data": {"viewer": {"teams": {"nodes": [{"key": "WEB", "name": "Website"}, {"key": "ENG", "name": "Engineering"}, {"name": "No key"}]}}}}
        """#.utf8)
        #expect(try LinearAPI.parseTeams(reply).get() == [LinearTeam(key: "ENG", name: "Engineering"), LinearTeam(key: "WEB", name: "Website")])
        #expect(LinearAPI.parseTeams(Data(#"{"data":{"viewer":{}}}"#.utf8)) == .failure(.unreadable))
    }

    @Test func parsesAPageAndSaysWhoHasEachTicket() throws {
        let reply = Data(#"""
        {"data": {"issues": {"nodes": [
          {"identifier": "ENG-500", "title": "Hers", "url": "https://linear.app/acme/issue/ENG-500/hers", "branchName": "sarah/eng-500-hers",
           "state": {"name": "Todo", "type": "unstarted"}, "team": {"key": "ENG", "name": "Engineering"}, "assignee": {"isMe": false, "name": "Sarah Lee"}},
          {"identifier": "ENG-501", "title": "Nobody's", "url": "https://linear.app/acme/issue/ENG-501/nobodys", "branchName": "eng-501-nobodys",
           "state": {"name": "Todo", "type": "unstarted"}, "team": {"key": "ENG", "name": "Engineering"}, "assignee": null},
          {"identifier": "ENG-502", "title": "Mine", "url": "https://linear.app/acme/issue/ENG-502/mine", "branchName": "matt/eng-502-mine",
           "state": {"name": "Todo", "type": "unstarted"}, "team": {"key": "ENG", "name": "Engineering"}, "assignee": {"isMe": true, "name": "Matt"}}
        ], "pageInfo": {"hasNextPage": true, "endCursor": "abc"}}}}
        """#.utf8)
        let page = try LinearAPI.parsePage(reply).get()
        #expect(page.next == "abc")
        #expect(page.issues.map(\.assignee) == ["Sarah Lee", nil, "Matt"])
        #expect(page.issues.map(\.isMine) == [false, false, true])
        #expect(page.issues.map(\.isSomeoneElses) == [true, false, false])
        #expect(page.issues[0].matches("sarah"))
        let last = Data(#"{"data": {"issues": {"nodes": [], "pageInfo": {"hasNextPage": false, "endCursor": "abc"}}}}"#.utf8)
        #expect(try LinearAPI.parsePage(last).get() == LinearIssuePage(issues: []))
        #expect(LinearAPI.parsePage(Data(#"{"data":{}}"#.utf8)) == .failure(.unreadable))
    }

    @Test func aScopeAsksForOpenTicketsInTheRightPlace() throws {
        let teams = [LinearTeam(key: "ENG", name: "Engineering"), LinearTeam(key: "WEB", name: "Website")]
        #expect(LinearAPI.scopedBody(.assigned, teams: teams) == nil)
        func filter(_ scope: LinearScope, after: String? = nil) throws -> (filter: NSDictionary, after: String?) {
            let data = try #require(LinearAPI.scopedBody(scope, teams: teams, after: after))
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let variables = try #require(body["variables"] as? [String: Any])
            return (try #require(variables["filter"] as? NSDictionary), variables["after"] as? String)
        }
        let open: NSDictionary = ["type": ["in": ["backlog", "unstarted", "started"]]]
        #expect(try filter(.unassigned).filter == ["state": open, "assignee": ["null": true], "team": ["key": ["in": ["ENG", "WEB"]]]])
        let team = try filter(teams[1].scope, after: "abc")
        #expect(team.filter == ["state": open, "team": ["key": ["eq": "WEB"]]])
        #expect(team.after == "abc")
        #expect(try filter(.unassigned).after == nil)
    }

    @Test func newestFirstIgnoresStatusAndPutsUndatedTicketsLast() throws {
        func made(_ identifier: String, _ day: Int?, _ type: String) -> LinearIssue {
            LinearIssue(identifier: identifier, title: identifier, url: URL(string: "https://linear.app/x")!, branchName: "b",
                        stateType: type, created: day.map { Date(timeIntervalSince1970: Double($0) * 86_400) })
        }
        let issues = [made("A-1", 3, "started"), made("A-2", nil, "started"), made("A-3", 9, "backlog"),
                      made("A-4", 3, "unstarted"), made("A-5", nil, "backlog"), made("A-6", 5, "unstarted")]
        #expect(LinearIssue.newestFirst(issues).map(\.identifier) == ["A-3", "A-6", "A-1", "A-4", "A-2", "A-5"])
        #expect(LinearIssue.newestFirst([]).isEmpty)
    }

    @Test func aSortAsksLinearForTheTicketsItNeeds() throws {
        let team = LinearTeam(key: "ENG", name: "Engineering")
        func order(_ sort: LinearSort?) throws -> String? {
            let data = try #require(sort.map { LinearAPI.scopedBody(team.scope, teams: [team], sort: $0) } ?? LinearAPI.scopedBody(team.scope, teams: [team]))
            let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return (body["variables"] as? [String: Any])?["order"] as? String
        }
        #expect(try order(nil) == "updatedAt")
        #expect(try order(.status) == "updatedAt")
        #expect(try order(.newest) == "createdAt")
        #expect(LinearAPI.scopedQuery.contains("orderBy: $order"))
        #expect(LinearSort(rawValue: "newest") == .newest)
    }

    @Test func aTeamsScopeIsTheSameWhateverTheTeamIsCalled() throws {
        #expect(LinearScope.team(key: "ENG", name: "Engineering") == .team(key: "ENG", name: "Eng"))
        #expect(LinearScope.team(key: "ENG", name: "Engineering") != .team(key: "WEB", name: "Engineering"))
        let saved = try JSONEncoder().encode(LinearScope.team(key: "ENG", name: "Engineering"))
        #expect(try JSONDecoder().decode(LinearScope.self, from: saved).title == "Engineering")
        #expect(try JSONDecoder().decode(LinearScope.self, from: JSONEncoder().encode(LinearScope.unassigned)) == .unassigned)
    }

    @Test func queriesAskOnlyForOpenTicketsAndNeverChangeAnything() throws {
        let body = try #require(JSONSerialization.jsonObject(with: LinearAPI.assignedBody()) as? [String: Any])
        let variables = try #require(body["variables"] as? [String: Any])
        #expect(variables["types"] as? [String] == ["backlog", "unstarted", "started"])
        let one = try #require(JSONSerialization.jsonObject(with: LinearAPI.issueBody("ENG-412")) as? [String: Any])
        #expect((one["variables"] as? [String: Any])?["id"] as? String == "ENG-412")
        for query in [LinearAPI.viewerQuery, LinearAPI.assignedQuery, LinearAPI.issueQuery, LinearAPI.teamsQuery, LinearAPI.scopedQuery] {
            #expect(query.hasPrefix("query"))
            #expect(!query.contains("mutation"))
        }
    }

    @Test func everyFailureHasPlainWords() {
        let all: [LinearFailure] = [.noKey, .rejectedKey, .rateLimited, .unreachable, .unreadable, .notFound("ENG-1"), .notMine("ENG-1"), .readOnly, .failed("x")]
        for failure in all {
            #expect(!failure.message.isEmpty)
            #expect(!failure.message.contains("\u{2014}"))
        }
        #expect(LinearFailure.notMine("ENG-1").localizedDescription.hasPrefix("ENG-1 isn't assigned to you"))
    }
}
