import Foundation
import Testing
@testable import Bench

/// After a compaction the context meter shows the smaller context right
/// away, from what each agent writes when it compacts, instead of waiting
/// for the next reply. The lines are shaped like real transcripts.
struct CompactionUsageTests {
    private func lines(_ list: [String]) -> Data { Data(list.joined(separator: "\n").utf8) }

    @Test func claudeTakesTheSizeFromItsCompactBoundary() {
        var stats = SessionStats()
        ClaudeSessionStats.read(lines: lines([
            #"{"type":"assistant","timestamp":"2026-12-18T10:00:00.000Z","message":{"id":"m1","role":"assistant","model":"claude-opus-5-5","content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":10,"cache_read_input_tokens":232000,"output_tokens":100}}}"#,
            #"{"type":"system","subtype":"compact_boundary","timestamp":"2026-12-18T10:01:00.000Z","compactMetadata":{"trigger":"manual","preTokens":232110,"postTokens":31566}}"#,
        ]), into: &stats)
        #expect(stats.usage.contextTokens == 31566)
        #expect(stats.usage.peakTokens == 232110)
    }

    @Test func aClaudeBoundaryWithoutASizeLeavesTheMeterAlone() {
        var stats = SessionStats()
        ClaudeSessionStats.read(lines: lines([
            #"{"type":"assistant","timestamp":"2026-12-18T10:00:00.000Z","message":{"id":"m1","role":"assistant","model":"claude-opus-5-5","content":[{"type":"text","text":"ok"}],"usage":{"input_tokens":10,"cache_read_input_tokens":1000,"output_tokens":5}}}"#,
            #"{"type":"system","subtype":"compact_boundary","timestamp":"2026-12-18T10:01:00.000Z","compactMetadata":{"trigger":"manual","preTokens":1015}}"#,
        ]), into: &stats)
        #expect(stats.usage.contextTokens == 1015)
    }

    @Test func codexTakesTheTotalWhenACompactionReportsNoInput() {
        var stats = SessionStats()
        CodexTranscripts().read(lines: lines([
            #"{"timestamp":"2026-12-18T16:25:32.431Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":245073,"output_tokens":900},"last_token_usage":{"input_tokens":245073,"output_tokens":1261,"total_tokens":246334},"model_context_window":258400}}}"#,
            #"{"timestamp":"2026-12-18T16:26:00.096Z","type":"compacted","payload":{"message":""}}"#,
            #"{"timestamp":"2026-12-18T16:26:00.099Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":245073,"output_tokens":900},"last_token_usage":{"input_tokens":0,"output_tokens":0,"total_tokens":18295},"model_context_window":258400}}}"#,
        ]), into: &stats)
        #expect(stats.usage.contextTokens == 18295)
        #expect(stats.usage.peakTokens == 245073)
    }

    @Test func antigravityEstimatesFromItsCheckpoint() {
        var stats = SessionStats()
        AntigravityTranscripts().read(lines: lines([
            #"{"step_index":4,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"2026-12-12T16:13:23Z","model":"gemini-4-hydrogen-low","input_tokens":120000,"cache_read_tokens":60000,"output_tokens":63,"content":"Done."}"#,
            #"{"step_index":5,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"2026-12-12T16:13:29Z","content":"<USER_REQUEST>\n/compact\n</USER_REQUEST>"}"#,
            ##"{"step_index":6,"source":"SYSTEM","type":"CHECKPOINT","status":"DONE","created_at":"2026-12-12T16:13:29Z","input_tokens":120100,"cache_read_tokens":12757,"output_tokens":625,"content":"# Resuming from a compaction"}"##,
        ]), into: &stats)
        #expect(stats.usage.contextTokens == 12757 + 625)
        #expect(stats.usage.peakTokens == 180000)
    }
}
