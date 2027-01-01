import BenchKit
import Foundation
import Testing
@testable import Bench

/// Antigravity run out of sight. The outputs here are what `agy` 1.5.27
/// printed, with the list of tools cut short.
@MainActor
struct AntigravityBackgroundTests {
    private let background = AntigravityBackground()

    private static let oneShot = """
        {"event":"init","conversation_id":"7f22bd03-5278-41fa-985b-f481db825e6d","init":{"model":"gemini-4-hydrogen","cwd":"/Users/me/recap-runs","tools":["ask_custom_permission","ask_permission","ask_question"],"permission_mode":"request-review"}}
        {"event":"step_update","step_update":{"conversation_id":"7f22bd03-5278-41fa-985b-f481db825e6d","step_index":0,"state":"DONE","step_type":"user_input"}}
        {"event":"step_update","step_update":{"conversation_id":"7f22bd03-5278-41fa-985b-f481db825e6d","step_index":1,"state":"ACTIVE","step_type":"agent_response","text_delta":"The login cr"}}
        {"event":"step_update","step_update":{"conversation_id":"7f22bd03-5278-41fa-985b-f481db825e6d","step_index":1,"state":"DONE","step_type":"agent_response","text_delta":"\\n","duration_seconds":1.724016,"usage":{"input_tokens":12211,"output_tokens":56,"thinking_tokens":38,"cache_read_tokens":0,"total_tokens":12267}}}
        {"event":"result","result":{"conversation_id":"7f22bd03-5278-41fa-985b-f481db825e6d","status":"SUCCESS","response":"The login crash in `Login.swift` was resolved and verified with passing tests.\\n","duration_seconds":1.740017,"num_turns":1,"usage":{"input_tokens":12211,"output_tokens":56,"thinking_tokens":38,"cache_read_tokens":0,"total_tokens":12267}}}
        """

    /// `agy -p` doesn't read a prompt from standard input, and an
    /// argument is too small for a long turn.
    @Test func aOneOffQuestionGoesInOnStandardInputInItsStreamFormat() throws {
        let command = background.oneShot(instructions: "Summarize in one sentence.", model: .small, profile: .standard(named: "Main"))
        #expect(command.arguments.starts(with: ["-p=", "--input-format", "stream-json", "--output-format", "stream-json", "--disable-slash-commands"]))
        let input = try #require(command.input?("Fixed \"it\".\nRan the tests."))
        #expect(input.hasSuffix("\n") && input.dropLast().contains("\n") == false)
        let message = try #require(try JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any])
        #expect(message["event"] as? String == "user")
        #expect((message["message"] as? [String: Any])?["content"] as? String == "Summarize in one sentence.\n\nFixed \"it\".\nRan the tests.")
    }

    @Test func readsAOneOffReply() throws {
        let reply = try #require(background.oneShotReply(in: Self.oneShot))
        #expect(reply.text == "The login crash in `Login.swift` was resolved and verified with passing tests.")
        #expect(!reply.isError && reply.model == "gemini-4-hydrogen")
        let tally = background.tally(usage: try #require(reply.usage), model: "gemini-4-hydrogen")
        // Thinking is already inside the output count.
        #expect(tally.input == 12211 && tally.cacheRead == 0 && tally.output == 56 && tally.cost == 0)
    }

    @Test func readsAReplyPrintedAsOneObject() {
        let reply = background.oneShotReply(in: #"{"conversation_id":"b04a","status":"SUCCESS","response":"ready\n","num_turns":1,"usage":{"input_tokens":11479,"output_tokens":24,"thinking_tokens":22,"cache_read_tokens":0,"total_tokens":11503}}"#)
        #expect(reply?.text == "ready" && reply?.isError == false)
    }

    @Test func aFailedOrForeignReplyIsNotAnAnswer() {
        #expect(background.oneShotReply(in: "zsh: command not found: agy") == nil)
        #expect(background.oneShotReply(in: #"{"event":"result","result":{"conversation_id":"","status":"ERROR","response":"","error":"no"}}"#)?.isError == true)
        // A command it tried to run was turned down, and it said nothing.
        let denied = #"{"conversation_id":"74b81936-c6fc-4017-88a7-788fee44e82b","status":"SUCCESS","response":"","denied_actions":[{"action":"command","display_name":"Bash"}]}"#
        #expect(background.oneShotReply(in: denied)?.text == "")
    }

    /// `agy` saves every conversation, so the one a question made is
    /// removed afterwards. Only ids that are ids are ever removed.
    @Test func findsTheConversationAQuestionMade() {
        #expect(AntigravityBackground.conversations(in: Self.oneShot) == ["7f22bd03-5278-41fa-985b-f481db825e6d"])
        #expect(AntigravityBackground.conversations(in: #"{"conversation_id":"74b81936-c6fc-4017-88a7-788fee44e82b","status":"SUCCESS"}"#) == ["74b81936-c6fc-4017-88a7-788fee44e82b"])
        #expect(AntigravityBackground.conversations(in: #"{"conversation_id":"../..","status":"SUCCESS"}"#).isEmpty)
        #expect(AntigravityBackground.conversations(in: #"{"conversation_id":"","status":"ERROR"}"#).isEmpty)
        #expect(AntigravityBackground.conversations(in: "zsh: command not found: agy").isEmpty)
    }

    private static let usage = """
        {"conversation_id":"","status":"SUCCESS","response":"Gemini Models\\tWeekly Limit Remaining\\t90%\\t2026-12-17T00:29:37Z\\n","duration_seconds":0,"num_turns":0,"usage":{"input_tokens":0,"output_tokens":0,"thinking_tokens":0,"cache_read_tokens":0,"total_tokens":0},"command":{"name":"usage","data":{"description":"Within each group, models share a weekly limit and a 5-hour limit.","groups":[{"name":"Gemini Models","description":"Models within this group: Gemini 4 Neon, Gemini 4 Carbon, Gemini 4 Hydrogen","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","description":"You have used some of your weekly limit, it will fully refresh in 6 days, 21 hours.","window":"weekly","remaining_fraction":0.8996904492378235,"reset_time":"2026-12-17T00:29:37Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","description":"You have used some of your 5-hour limit, it will fully refresh in 2 hours, 32 minutes.","window":"5h","remaining_fraction":0.5987619161605835,"reset_time":"2026-12-10T05:29:37Z"}]},{"name":"Claude and GPT models","description":"Models within this group: Claude Opus 5.5, Claude Sonnet 5.5","buckets":[{"id":"3p-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":1},{"id":"3p-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":1}]}]}}}
        """

    /// `agy usage` says what's left. The rings show what's used.
    @Test func readsBothGroupsOfPlanLimits() throws {
        let limits = AntigravityPlanLimits.limits(from: Self.usage)
        #expect(limits.map(\.id) == ["five_hour", "seven_day", "group:3p-5h", "group:3p-weekly"])
        #expect(limits.map(\.shortName) == ["5h", "Week", "Claude", "Claude"])
        #expect(limits.map { Int($0.percent.rounded()) } == [40, 10, 0, 0])
        #expect(limits.map(\.window) == [PlanLimit.fiveHours, PlanLimit.week, PlanLimit.fiveHours, PlanLimit.week])
        #expect(limits.map(\.name) == ["5 hours", "This week", "Claude and GPT, 5 hours", "Claude and GPT, this week"])
        #expect(limits[0].resetsAt == ISO8601DateFormatter().date(from: "2026-12-10T05:29:37Z"))
        // An untouched group has nothing to reset.
        #expect(limits[2].resetsAt == nil)
    }

    @Test func noLimitsWhenAgyCantSay() {
        #expect(AntigravityPlanLimits.limits(from: "error: not signed in").isEmpty)
        #expect(AntigravityPlanLimits.limits(from: #"{"status":"ERROR","response":""}"#).isEmpty)
    }
}

/// Whose limits the sidebar's rings show.
@MainActor
struct AgentPlanUsageTests {
    /// A Claude account has its own monitor. The other agents with a
    /// plan are asked while one of their tabs is in front.
    @Test func theOtherAgentsWithAPlanHaveTheirOwnRings() {
        #expect(AgentPlanUsage.source(for: .claude) == nil)
        #expect(AgentPlanUsage.source(for: .codex) == .codex)
        #expect(AgentPlanUsage.source(for: .antigravity) == .antigravity)
        #expect(AgentPlanUsage.source(for: nil) == nil)
    }

    @Test func keepsEachAgentsLimitsApart() {
        let store = AgentPlanUsage()
        let limit = PlanLimit(id: "five_hour", name: "5 hours", shortName: "5h", percent: 40, resetsAt: nil, window: PlanLimit.fiveHours)
        store.set([limit], for: .antigravity)
        #expect(store.usage[.antigravity]?.limits == [limit])
        #expect(store.usage[.codex] == nil)
    }
}
