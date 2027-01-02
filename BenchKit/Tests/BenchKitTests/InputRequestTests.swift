import Foundation
import Testing
@testable import BenchKit

/// An MCP server asking you something in the middle of a tool call, which
/// Claude Code reports through its Elicitation hook.
@Suite struct InputRequestTests {
    /// What Claude Code 2.1.358 hands the hook for a plain yes or no.
    private static var confirm: [String: Any] { [
        "hook_event_name": "Elicitation", "mcp_server_name": "claude.ai Railway",
        "message": "Permanently delete volume \"postgres-volume\"? This cannot be undone.",
        "mode": "form", "requested_schema": ["type": "object", "properties": [String: Any]()],
    ] }

    private func details(_ request: AgentDetails.InputRequest?, at: Date = Date(timeIntervalSince1970: 100)) -> AgentDetails {
        var details = AgentDetails(state: .waiting, promptAt: Date(timeIntervalSince1970: 50), toolName: "mcp__railway__delete-volume")
        details.inputRequest = request
        details.inputRequestAt = at
        return details
    }

    @Test func aYesOrNoIsAnAllowOrDeny() throws {
        let request = try #require(AgentDetails.InputRequest(event: Self.confirm))
        #expect(request.isYesOrNo)
        #expect(request.question == "claude.ai Railway asks: Permanently delete volume \"postgres-volume\"? This cannot be undone.")
        #expect(details(request).isAllowOrDeny)
    }

    @Test func oneWithFieldsStaysInTheTerminal() throws {
        var event = Self.confirm
        event["requested_schema"] = ["type": "object", "properties": ["name": ["type": "string"]]]
        let form = try #require(AgentDetails.InputRequest(event: event))
        #expect(!form.isYesOrNo)
        #expect(!details(form).isAllowOrDeny)

        event = Self.confirm
        event["mode"] = "url"
        #expect(AgentDetails.InputRequest(event: event)?.isYesOrNo == false)
    }

    @Test func aLeftoverOneDoesNotCount() throws {
        let request = try #require(AgentDetails.InputRequest(event: Self.confirm))
        var later = details(request)
        later.promptAt = Date(timeIntervalSince1970: 200)
        #expect(later.pendingInputRequest == nil)

        later = details(request)
        later.questionKind = "permission_prompt"
        later.questionAt = Date(timeIntervalSince1970: 200)
        #expect(later.pendingInputRequest == nil)

        // The notice that follows six seconds later is about the same request.
        later.questionKind = "elicitation_dialog"
        #expect(later.pendingInputRequest == request)

        later.state = .working
        #expect(later.pendingInputRequest == nil)
    }

    @Test func readsWhichChoiceIsPicked() {
        let top = "⏺ Calling Railway…\n────\n  MCP server “claude.ai Railway” requests your input\n  Permanently delete volume? Accept it or not.\n\n"
        #expect(ClaudeTerminalDriver().inputRequestPicksAccept(in: top + "    Accept  ❯ Decline\n\n  ↑/↓ to navigate · esc to cancel") == false)
        #expect(ClaudeTerminalDriver().inputRequestPicksAccept(in: top + "  ❯ Accept    Decline\n\n  ↑/↓ to navigate · esc to cancel") == true)
        #expect(ClaudeTerminalDriver().inputRequestPicksAccept(in: top + "  ❯ Accept\n    Decline\n") == true)
        #expect(ClaudeTerminalDriver().inputRequestPicksAccept(in: top + "    Accept    Decline\n") == nil)
        #expect(ClaudeTerminalDriver().inputRequestPicksAccept(in: "❯ Accept the plan?\n  Decline") == nil)
        #expect(ClaudeTerminalDriver().inputRequestPicksAccept(in: nil) == nil)
    }

    @Test func theHooksSaveItAndForgetIt() throws {
        let hooks = try #require(ClaudeHooks.hooks["hooks"] as? [String: Any])
        let asked = try #require(hooks["Elicitation"] as? [[String: Any]])
        let answered = try #require(hooks["ElicitationResult"] as? [[String: Any]])
        let commands: ([[String: Any]]) -> String = { groups in
            groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.compactMap { $0["command"] as? String }.joined(separator: "\n")
        }
        #expect(commands(asked).contains(".input.json"))
        #expect(commands(asked).contains("printf 'waiting'"))
        #expect(commands(answered).contains(#"rm -f "$BENCH_STATE_FILE.input.json""#))
    }
}
