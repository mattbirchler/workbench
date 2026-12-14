import Foundation
import Testing
@testable import BenchKit

/// Claude Code saves a long message, or one sent with `bench send`, wrapped
/// in `<pasted_content>` tags, in both its `enqueue` and `remove` entries.
/// Once Claude takes it in, it has to leave the queued list (#207).
@Suite struct QueuedPasteTests {
    private func line(_ entry: [String: Any]) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: entry), encoding: .utf8)!
    }

    private func queue(_ operation: String, _ content: String?, at: String) -> String {
        var entry: [String: Any] = ["type": "queue-operation", "operation": operation, "timestamp": at]
        if let content { entry["content"] = content }
        return line(entry)
    }

    private func queuedTurns(_ lines: [String]) -> [TranscriptTurn] {
        let messages = lines.flatMap { TranscriptParser.messages(in: Data($0.utf8), options: .init(keepsQueue: true)) }
        return TranscriptTurn.group(messages).filter(\.isQueued)
    }

    private let pasted = "<pasted_content id=\"b16a\">\n[From the Claude session in the agent fix-header, sent with `bench send`. The user did not type this.]\n\nThe header is fixed. </pasted_content id=\"b16a\">"

    @Test func aPastedMessageLeavesTheQueueWhenRemoved() {
        let turns = queuedTurns([
            queue("enqueue", pasted, at: "2026-12-13T15:58:10.059Z"),
            queue("remove", pasted, at: "2026-12-13T15:58:11.371Z"),
        ])
        #expect(turns.isEmpty)
    }

    @Test func aPastedMessageLeavesTheQueueWhenDequeued() {
        let turns = queuedTurns([
            queue("enqueue", pasted, at: "2026-12-13T15:58:10.059Z"),
            queue("dequeue", pasted, at: "2026-12-13T15:58:11.371Z"),
        ])
        #expect(turns.isEmpty)
    }

    @Test func removingAPastedMessageLeavesTheOthersQueued() {
        let turns = queuedTurns([
            queue("enqueue", "Fix the footer too", at: "2026-12-13T15:58:09.000Z"),
            queue("enqueue", pasted, at: "2026-12-13T15:58:10.059Z"),
            queue("remove", pasted, at: "2026-12-13T15:58:11.371Z"),
        ])
        #expect(turns.count == 1)
        if case .user(let message)? = turns.first?.kind {
            #expect(message.text == "Fix the footer too")
        } else {
            Issue.record("expected the footer message to stay queued")
        }
    }

    @Test func removingATaskReportLeavesYourMessageQueued() {
        let report = "<task-notification>\n<status>completed</status>\n</task-notification>"
        let turns = queuedTurns([
            queue("enqueue", "Fix the footer too", at: "2026-12-13T15:58:09.000Z"),
            queue("enqueue", report, at: "2026-12-13T15:58:10.000Z"),
            queue("remove", report, at: "2026-12-13T15:58:11.000Z"),
        ])
        #expect(turns.count == 1)
    }
}
