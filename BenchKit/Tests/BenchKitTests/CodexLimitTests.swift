import Foundation
import Testing
@testable import BenchKit

/// Codex running low on, and out of, its usage limit. The terminal warns
/// as it goes and prints why it stopped; the chat should too. The lines
/// are shaped like ones from a real session that hit its 5-hour limit.
struct CodexLimitTests {
    private static let chat = TranscriptParser.Options(keepsResults: true, keepsQueue: true, keepsNotices: true, keepsTurnTimes: true)

    private func usage(_ primary: Double, _ secondary: Double = 76, at time: String = "2026-12-14T22:20:17.425Z") -> String {
        #"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"token_count","info":null,"rate_limits":{"limit_id":"codex","primary":{"used_percent":\#(primary),"window_minutes":300,"resets_at":1797288662},"secondary":{"used_percent":\#(secondary),"window_minutes":10080,"resets_at":1797681189},"plan_type":"plus"}}}"#
    }

    private let outOfLimit = #"{"timestamp":"2026-12-14T22:22:27.288Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"turn-1","last_agent_message":null,"error":{"message":"You’ve hit your usage limit. Upgrade to Pro (https://chatgpt.com/explore/pro), visit https://chatgpt.com/settings/usage to purchase more credits or try again at 4:51 PM.","codex_error_info":"usage_limit_exceeded"},"duration_ms":461927}}"#

    private func read(_ lines: [String], _ options: TranscriptParser.Options = chat) -> [TranscriptMessage] {
        lines.flatMap { CodexTranscriptFormat().messages(in: Data($0.utf8), options: options) }
    }

    @Test func runningOutStopsWithAnErrorRow() throws {
        let rows = read([outOfLimit])
        let error = try #require(rows.first { $0.alert == .error })
        #expect(error.text == "You’ve hit your Codex usage limit")
        #expect(error.detail?.hasPrefix("You’ve hit your usage limit.") == true)
        // The turn time still shows, before why it stopped.
        #expect(rows.map(\.alert) == [nil, .error])
    }

    @Test func warningsShowOncePerPoint() {
        let lines = [usage(83), usage(88), usage(90), usage(93), usage(95), usage(99), usage(100)]
        let turns = TranscriptTurn.group(read(lines))
        let titles = turns.compactMap { turn -> String? in
            if case .system(let message) = turn.kind, message.alert == .warning { return message.text }
            return nil
        }
        #expect(titles == ["Less than 25% of your 5-hour limit left",
                           "Less than 25% of your weekly limit left",
                           "Less than 10% of your 5-hour limit left",
                           "Less than 5% of your 5-hour limit left"])
    }

    @Test func belowThePointsThereIsNothing() {
        #expect(read([usage(40, 20)]).isEmpty)
    }

    @Test func aReaderThatSkipsNoticesSkipsThem() {
        #expect(read([usage(96), outOfLimit], TranscriptParser.Options()).isEmpty)
    }

    @Test func itSaysWhenTheLimitResets() throws {
        let warning = try #require(read([usage(91, 10)]).first)
        #expect(warning.detail?.hasPrefix("Resets") == true)
    }

    @Test func otherErrorsSayCodexStopped() throws {
        let line = #"{"timestamp":"2026-12-14T22:22:27.288Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t","error":{"message":"stream disconnected"}}}"#
        let error = try #require(read([line]).first)
        #expect(error.text == "Codex stopped with an error")
        #expect(error.detail == "stream disconnected")
    }

    @Test func linksInTheMessageAreLinks() {
        let linked = AlertRow.linked("Visit https://chatgpt.com/settings/usage to buy more.")
        #expect(linked.runs.contains { $0.link?.absoluteString == "https://chatgpt.com/settings/usage" })
    }
}
