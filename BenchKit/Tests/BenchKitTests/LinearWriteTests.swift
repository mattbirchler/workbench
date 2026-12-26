import Foundation
import Testing
@testable import BenchKit

struct LinearWriteTests {
    private func ticket(_ identifier: String, _ state: String, _ type: String, team: String = "ENG") -> LinearIssue {
        LinearIssue(identifier: identifier, title: identifier, url: URL(string: "https://linear.app/x")!, branchName: "b",
                    state: state, stateType: type, teamKey: team)
    }

    private func state(_ id: String, _ name: String, _ type: String, _ position: Double = 0) -> LinearState {
        LinearState(id: id, name: name, type: type, position: position)
    }

    @Test func readsTeamsWithTheirStatusesInBoardOrder() throws {
        let reply = Data(#"""
        {"data": {"viewer": {"id": "me-1", "teams": {"nodes": [{"id": "t1", "key": "ENG", "name": "Engineering", "states": {"nodes": [
          {"id": "s3", "name": "Done", "type": "completed", "color": "#5e6ad2", "position": 0},
          {"id": "s2", "name": "In Review", "type": "started", "position": 2},
          {"id": "s1", "name": "In Progress", "type": "started", "position": 1},
          {"id": "s0", "name": "Backlog", "type": "backlog", "position": 0}
        ]}}]}}}}
        """#.utf8)
        let teams = try LinearAPI.parseTeams(reply).get()
        #expect(teams.first?.linearID == "t1")
        #expect(teams.first?.states?.map(\.name) == ["Backlog", "In Progress", "In Review", "Done"])
        #expect(LinearAPI.parseViewerID(reply) == "me-1")
    }

    @Test func aBoardSharesColumnsAcrossTeamsInLinearsOrder() {
        let teams = [
            LinearTeam(key: "ENG", name: "Engineering", states: [state("e0", "Backlog", "backlog"), state("e1", "Todo", "unstarted"),
                                                                state("e2", "In Progress", "started"), state("e3", "In Review", "started", 2),
                                                                state("e4", "Done", "completed"), state("e5", "Triage", "triage")]),
            LinearTeam(key: "MOB", name: "Mobile", states: [state("m0", "Backlog", "backlog"), state("m1", "Todo", "unstarted"),
                                                           state("m2", "In Progress", "started"), state("m4", "Done", "completed")]),
        ]
        let issues = [ticket("ENG-1", "In Review", "started"), ticket("MOB-1", "Todo", "unstarted", team: "MOB"),
                      ticket("ENG-2", "Todo", "unstarted"), ticket("WEB-1", "Ideas", "backlog", team: "WEB")]
        let board = LinearColumn.board(issues, teams: teams)
        #expect(board.map(\.name) == ["Backlog", "Ideas", "Todo", "In Progress", "In Review", "Done"])
        let todo = board[2]
        #expect(todo.issues.map(\.identifier) == ["MOB-1", "ENG-2"])
        #expect(todo.state(forTeam: "MOB")?.id == "m1")
        #expect(board[4].state(forTeam: "MOB") == nil)
        #expect(!board.contains { $0.name == "Triage" })
    }

    @Test func aChangeAsksLinearForTheRightThing() throws {
        func input(_ change: LinearChange) throws -> NSDictionary {
            let body = try #require(JSONSerialization.jsonObject(with: LinearAPI.updateBody("ENG-1", change)) as? [String: Any])
            let variables = try #require(body["variables"] as? [String: Any])
            #expect(variables["id"] as? String == "ENG-1")
            #expect((body["query"] as? String)?.hasPrefix("mutation") == true)
            return try #require(variables["input"] as? NSDictionary)
        }
        #expect(try input(.state(state("s9", "Done", "completed"))) == ["stateId": "s9"])
        #expect(try input(.priority(2)) == ["priority": 2])
        #expect(try input(.assignee(id: "u1", name: "Matt", isMe: true)) == ["assigneeId": "u1"])
        #expect(try input(.assignee(id: nil, name: nil, isMe: false)) == ["assigneeId": NSNull()])
        let comment = try #require(JSONSerialization.jsonObject(with: LinearAPI.commentBody("abc", text: "Hi")) as? [String: Any])
        #expect((comment["variables"] as? [String: Any])?["input"] as? NSDictionary == ["issueId": "abc", "body": "Hi"])
    }

    @Test func aChangeShowsBeforeLinearAnswers() {
        let issue = ticket("ENG-1", "Todo", "unstarted")
        let moved = LinearChange.state(LinearState(id: "s4", name: "Done", type: "completed", color: "#5e6ad2")).applied(to: issue)
        #expect(moved.state == "Done")
        #expect(moved.stateType == "completed")
        #expect(moved.stateID == "s4")
        #expect(LinearChange.priority(1).applied(to: issue).priority == 1)
        let mine = LinearChange.assignee(id: "u1", name: "Matt", isMe: true).applied(to: issue)
        #expect(mine.assignee == "Matt")
        #expect(mine.isMine == true)
        #expect(LinearChange.assignee(id: nil, name: nil, isMe: false).applied(to: mine).assignee == nil)
    }

    @Test func readsTheTicketBackAfterAChange() throws {
        let reply = Data(#"""
        {"data": {"issueUpdate": {"success": true, "issue": {"id": "i1", "identifier": "ENG-1", "title": "T", "url": "https://linear.app/a/issue/ENG-1/t",
          "branchName": "eng-1-t", "state": {"id": "s4", "name": "Done", "type": "completed"}, "team": {"id": "t1", "key": "ENG", "name": "Engineering"},
          "assignee": {"isMe": true, "name": "Matt"}}}}}
        """#.utf8)
        let issue = try LinearAPI.parseUpdate(reply).get()
        #expect(issue.linearID == "i1")
        #expect(issue.stateID == "s4")
        #expect(issue.teamID == "t1")
        #expect(issue.isMine == true)
        let comment = Data(#"{"data": {"commentCreate": {"success": true, "comment": {"body": "Hi", "createdAt": "2026-12-01T10:00:00Z", "user": {"name": "Matt"}}}}}"#.utf8)
        #expect(try LinearAPI.parseComment(comment).get().body == "Hi")
    }

    @Test func aKeyThatCanOnlyReadIsToldSo() {
        let forbidden = Data(#"{"errors": [{"message": "Invalid scope: `write` required", "extensions": {"code": "FORBIDDEN"}}]}"#.utf8)
        #expect(LinearAPI.parseUpdate(forbidden, status: 400) == .failure(.readOnly))
        #expect(LinearAPI.parseComment(forbidden, status: 403) == .failure(.readOnly))
        // A key Linear doesn't know at all is still a bad key.
        let unknown = Data(#"{"errors": [{"message": "Authentication required", "extensions": {"code": "AUTHENTICATION_ERROR"}}]}"#.utf8)
        #expect(LinearAPI.parseUpdate(unknown, status: 401) == .failure(.rejectedKey))
        // Reading with it still works as it did.
        #expect(LinearAPI.parsePage(forbidden, status: 400) == .failure(.rejectedKey))
    }

    @Test func allTicketsAsksForEveryTeamYoureOn() throws {
        let teams = [LinearTeam(key: "ENG", name: "Engineering"), LinearTeam(key: "WEB", name: "Website")]
        let data = try #require(LinearAPI.scopedBody(.all, teams: teams))
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let filter = try #require((body["variables"] as? [String: Any])?["filter"] as? NSDictionary)
        #expect(filter["team"] as? NSDictionary == ["key": ["in": ["ENG", "WEB"]]])
        #expect(filter["assignee"] == nil)
        #expect(try JSONDecoder().decode(LinearScope.self, from: JSONEncoder().encode(LinearScope.all)) == .all)
    }
}
