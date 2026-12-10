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
}
