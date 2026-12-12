import Foundation
import Testing
@testable import BenchKit

/// Recorded Antigravity conversations, read into the messages the chat
/// shows. Like Claude's and Codex's, these are compared with saved
/// copies, so a change to the reader that changes a conversation fails a
/// test.
struct AntigravityTranscriptGoldenTests {
    private static let mac = TranscriptParser.Options(keepsResults: true, keepsQueue: true, keepsNotices: true,
                                                      keepsTurnTimes: true, keepsCommands: true, keepsPatches: true)
    private static let plain = TranscriptParser.Options()
    private static let fixtures = ["tools", "simple", "interactive", "denied", "steps", "questions"]

    private func messages(_ fixture: String, _ options: TranscriptParser.Options) throws -> [TranscriptMessage] {
        let format = AntigravityTranscriptFormat()
        return try Golden.lines("antigravity/\(fixture).jsonl").flatMap { format.messages(in: $0, options: options) }
    }

    @Test(arguments: fixtures)
    func theMacChatReadsTheSameMessages(fixture: String) throws {
        try Golden.check(Golden.json(try messages(fixture, Self.mac)), "antigravity/\(fixture).mac.json")
    }

    @Test(arguments: fixtures)
    func aPlainReaderReadsTheSameMessages(fixture: String) throws {
        try Golden.check(Golden.json(try messages(fixture, Self.plain)), "antigravity/\(fixture).plain.json")
    }

    @Test(arguments: fixtures)
    func theMessagesGroupIntoTheSameTurns(fixture: String) throws {
        let turns = TranscriptTurn.group(try messages(fixture, Self.mac))
        let text = turns.map { turn -> String in
            func said(_ message: TranscriptMessage) -> String {
                String(message.text.replacingOccurrences(of: "\n", with: " ").prefix(60))
            }
            switch turn.kind {
            case .user(let message): return "user      \(said(message))"
            case .assistant(let message): return "assistant \(said(message))"
            case .image(let message): return "image     \(message.images.count)"
            case .system(let message): return "system    \(said(message))"
            case .steps(let steps):
                let rows = steps.map { step in
                    "  \(step.toolName ?? "-") | \(said(step))" + (turn.results[step.toolUseID ?? ""].map { " | result\($0.isError == true ? " (failed)" : ""): \(said($0))" } ?? "")
                }
                return (["steps"] + rows).joined(separator: "\n")
            }
        }.joined(separator: "\n") + "\n"
        try Golden.check(text, "antigravity/\(fixture).turns.txt")
    }

    /// `agy` keeps a second copy of each conversation with every argument
    /// as JSON inside a string. Both read the same.
    @Test func bothCopiesOfAConversationReadTheSame() throws {
        let format = AntigravityTranscriptFormat()
        let quoted = try Golden.lines("antigravity/tools-quoted.jsonl").flatMap { format.messages(in: $0, options: Self.mac) }
        #expect(try quoted == messages("tools", Self.mac))
    }

    @Test func everyResultAnswersACall() throws {
        for fixture in Self.fixtures {
            let all = try messages(fixture, Self.mac)
            let calls = Set(all.compactMap(\.toolUseID))
            for result in all where result.resultOf != nil {
                #expect(calls.contains(result.resultOf ?? ""), "\(fixture): \(result.id) answers nothing")
            }
            #expect(Set(all.map(\.id)).count == all.count, "\(fixture): ids repeat")
        }
    }

    @Test func aCommandThatFailsOrIsDeniedIsMarked() throws {
        let failed = try messages("tools", Self.mac).filter { $0.resultOf != nil && $0.isError == true }
        #expect(failed.map(\.text) == ["ls: no-such-file: No such file or directory"])
        let denied = try messages("interactive", Self.mac).filter { $0.resultOf != nil && $0.isError == true }
        #expect(denied.map(\.text) == ["Canceled"])
        // Turned down with the question's "No", and a command left running.
        let results = try messages("denied", Self.mac).filter { $0.resultOf != nil }
        #expect(results.map(\.text) == ["one", "Denied", "Running in the background"])
        #expect(results.map { $0.isError == true } == [false, true, false])
    }

    @Test func yourWordsComeOutOfTheirWrapping() {
        #expect(AntigravityTranscriptFormat.request(in: "<USER_REQUEST>\nFix it\nplease\n</USER_REQUEST>\n<ADDITIONAL_METADATA>\nThe current local time is: now.\n</ADDITIONAL_METADATA>") == "Fix it\nplease")
        #expect(AntigravityTranscriptFormat.request(in: "plain words") == "plain words")
        #expect(AntigravityTranscriptFormat.request(in: "<ADDITIONAL_METADATA>\nonly notes\n</ADDITIONAL_METADATA>") == "")
    }

    @Test func aLineThatIsntAStepReadsAsNothing() {
        let format = AntigravityTranscriptFormat()
        #expect(format.messages(in: Data(#"{"type":"event_msg","payload":{}}"#.utf8), options: Self.mac).isEmpty)
        #expect(format.messages(in: Data("not json step_index".utf8), options: Self.mac).isEmpty)
        #expect(format.messages(in: Data(#"{"step_index":3,"type":"SYSTEM_MESSAGE","content":"a note for the model"}"#.utf8), options: Self.mac).isEmpty)
    }

    @Test func multiEditProducesCombinedDiffAndTurnChanges() throws {
        let format = AntigravityTranscriptFormat()
        let line = """
        {"step_index":2,"type":"PLANNER_RESPONSE","created_at":"2026-12-12T10:00:00Z","content":"","tool_calls":[{"name":"edit_file","args":{"Path":"/tmp/app/main.swift","Edits":[{"Target":"let a = 1","Replacement":"let a = 2"},{"Target":"let b = 3","Replacement":"let b = 4"}]}}]}
        """
        let result = """
        {"step_index":3,"type":"GENERIC","status":"DONE","created_at":"2026-12-12T10:00:01Z","content":"Applied 2 edits."}
        """
        let messages = format.messages(in: Data(line.utf8), options: Self.mac) + format.messages(in: Data(result.utf8), options: Self.mac)
        let call = try #require(messages.first)
        #expect(call.toolName == "Edit")
        #expect(call.text == "Editing main.swift")
        let edit = try #require(call.edit)
        #expect(edit.removed == ["let a = 1", "let b = 3"])
        #expect(edit.added == ["let a = 2", "let b = 4"])
        #expect(edit.removedCount == 2)
        #expect(edit.addedCount == 2)
        let changes = TurnChanges.all(in: TranscriptTurn.group(messages))
        #expect(changes.first?.files.first?.additions == 2)
        #expect(changes.first?.files.first?.deletions == 2)
    }

    @Test func subagentCallsBuildAgentCardsAndShortResult() throws {
        let format = AntigravityTranscriptFormat()
        let line = """
        {"step_index":4,"type":"PLANNER_RESPONSE","created_at":"2026-12-12T10:00:00Z","content":"","tool_calls":[{"name":"invoke_subagent","args":{"Role":"Codebase Researcher","TypeName":"research","Prompt":"Inspect the sidebar layout"}}]}
        """
        let result = """
        {"step_index":5,"type":"GENERIC","status":"DONE","created_at":"2026-12-12T10:00:01Z","content":"Created At: 2026-12-12\\nCreated the following subagent:\\n{\\n  \\"conversationId\\": \\"abc\\"\\n}"}
        """
        let messages = format.messages(in: Data(line.utf8), options: Self.mac) + format.messages(in: Data(result.utf8), options: Self.mac)
        let call = try #require(messages.first)
        #expect(call.toolName == "Agent")
        #expect(call.agent == AgentCall(description: "Codebase Researcher", type: "research", background: true))
        #expect(call.text == "Running a subagent: Codebase Researcher")
        #expect(call.detail == "Inspect the sidebar layout")
        #expect(messages.last?.text == "Started subagent")
    }

    @Test func checkpointAndCompactCommandReadAsCompactionBoundary() throws {
        let format = AntigravityTranscriptFormat()
        let user = #"{"step_index":5,"type":"USER_INPUT","created_at":"2026-12-12T10:00:00Z","content":"<USER_REQUEST>\n/compact\n</USER_REQUEST>"}"#
        let checkpoint = #"{"step_index":6,"type":"CHECKPOINT","created_at":"2026-12-12T10:00:04Z","content":"Summary"}"#
        #expect(format.messages(in: Data(user.utf8), options: Self.mac).isEmpty)
        let compact = try #require(format.messages(in: Data(checkpoint.utf8), options: Self.mac).first)
        #expect(compact.role == .system)
        #expect(compact.text == "Conversation compacted")
    }

    @Test func userFacingArtifactAttachesPlanAndStaysOutOfTurnChanges() throws {
        let format = AntigravityTranscriptFormat()
        let line = """
        {"step_index":5,"type":"PLANNER_RESPONSE","created_at":"2026-12-12T10:00:00Z","content":"","tool_calls":[{"name":"write_file","args":{"Path":"/Users/me/.gemini/antigravity-cli/brain/123/implementation_plan.md","Content":"# Plan\\n- Step 1","ArtifactMetadata":{"UserFacing":true,"RequestFeedback":true,"Summary":"Plan"}}}]}
        """
        let messages = format.messages(in: Data(line.utf8), options: Self.mac)
        let call = try #require(messages.first)
        #expect(call.plan == "# Plan\n- Step 1")
        #expect(TurnChanges.all(in: TranscriptTurn.group(messages)).isEmpty)
    }

    @Test func mediaImagesInGenericStepAreLoaded() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("agy-img-\(UUID().uuidString).png")
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==")!
        try png.write(to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        let format = AntigravityTranscriptFormat()
        let step = """
        {"step_index":3,"type":"GENERIC","status":"DONE","created_at":"2026-12-12T10:00:00Z","content":"Showing binary file of type image/png","media":[{"mime_type":"image/png","uri":"\(temp.absoluteString)"}]}
        """
        let messages = format.messages(in: Data(step.utf8), options: Self.mac)
        let imageRow = try #require(messages.first { $0.role == .image })
        #expect(imageRow.images.count == 1)
        #expect(imageRow.images[0].mediaType == "image/png")
        #expect(imageRow.images[0].data == png)
    }
}
