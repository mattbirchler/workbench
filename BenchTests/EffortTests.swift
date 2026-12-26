import BenchKit
import Foundation
import Testing
@testable import Bench

/// Working out a session's effort level from what Claude Code wrote.
struct EffortTests {
    @Test func readsClaudeCodesNote() {
        let entry: [String: Any] = ["type": "user", "message": ["content":
            "<local-command-stdout>Set effort level to medium (saved as your default for new sessions): Balanced approach</local-command-stdout>"]]
        #expect(ClaudeSessionStats.setEffort(entry) == "medium")
        #expect(ClaudeSessionStats.setEffort(["type": "user", "message": ["content": "hello"]]) == nil)
    }

    @Test func modelIDFromName() {
        #expect(ClaudeEffort.modelID("Opus 5.5") == "claude-opus-5-5")
        #expect(ClaudeEffort.modelID("Fable 5.1") == "claude-fable-5-1")
    }

    @Test func savedLevelIsPerModel() {
        let settings: [String: Any] = ["effortLevel": "high", "modelSettings": ["claude-opus-5-5": ["effortLevel": "low"]]]
        #expect(ClaudeEffort.saved(forModel: "Opus 5.5", in: settings) == "low")
        #expect(ClaudeEffort.saved(forModel: "Opus 5.6", in: settings) == nil)
    }

    @Test func repliesSayTheirEffort() {
        func reply(_ id: String, effort: String, sidechain: Bool = false) -> String {
            #"{"type":"assistant","isSidechain":\#(sidechain),"effort":"\#(effort)","timestamp":"2026-12-21T22:02:29.334Z","message":{"id":"\#(id)","model":"claude-opus-5-6","usage":{"input_tokens":1,"output_tokens":1}}}"#
        }
        var stats = SessionStats()
        ClaudeSessionStats.read(lines: Data(reply("a", effort: "medium").utf8), into: &stats)
        #expect(stats.effort == "medium")
        #expect(stats.effortAt != nil)
        // A subagent's effort isn't the session's.
        ClaudeSessionStats.read(lines: Data(reply("b", effort: "max", sidechain: true).utf8), into: &stats)
        #expect(stats.effort == "medium")
        // A model switch clears it, and the next reply brings the new one.
        ClaudeSessionStats.read(lines: Data(#"{"type":"user","message":{"content":"<local-command-stdout>Set model to `Fable 5.2` and saved</local-command-stdout>"}}"#.utf8), into: &stats)
        #expect(stats.effort == nil)
        ClaudeSessionStats.read(lines: Data(reply("c", effort: "high").utf8), into: &stats)
        #expect(stats.effort == "high")
    }

    @Test func newerOfSentAndTranscriptWins() {
        let now = Date()
        var info = TranscriptInfo()
        info.effort = "low"
        info.effortAt = now
        #expect(TerminalManager.effort(sent: ("max", now.addingTimeInterval(5)), transcript: info, saved: nil) == "max")
        #expect(TerminalManager.effort(sent: ("max", now.addingTimeInterval(-5)), transcript: info, saved: nil) == "low")
    }
}
