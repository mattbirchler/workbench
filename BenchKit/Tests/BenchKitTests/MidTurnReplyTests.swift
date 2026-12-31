import Foundation
import Testing
@testable import BenchKit

/// Claude answers a message sent while it's busy in a thinking block that
/// has words in it. The chat shows those, and none of Claude's own thinking.
@Suite struct MidTurnReplyTests {
    /// The start of a real signature of each kind.
    private static let narration = "CAQS0gkKEQgkGAI4AUIJbmFycmF0aW9uEgyRAFM0v6HlSdWRyN0aDOQYOsb6i7OJ"
    private static let thinking = "CAQSqQUKEAgkGAI4AUIIdGhpbmtpbmcSDO+ea56UTRrI3wpUSRoMR7SMSC+IKWI8"

    private func messages(thinking text: String, signature: String?) throws -> [TranscriptMessage] {
        var block: [String: Any] = ["type": "thinking", "thinking": text]
        block["signature"] = signature
        let entry: [String: Any] = [
            "type": "assistant", "uuid": "a1", "timestamp": "2026-12-31T16:48:00.000Z",
            "message": ["role": "assistant", "content": [block, ["type": "tool_use", "id": "t1", "name": "Bash", "input": ["command": "ls"]]]],
        ]
        return TranscriptParser.messages(in: try JSONSerialization.data(withJSONObject: entry), options: TranscriptParser.Options())
    }

    @Test func showsAReplySavedAsThinking() throws {
        let messages = try messages(thinking: "I expect to finish phase 3 in this run.\n\n", signature: Self.narration)
        #expect(messages.map(\.role) == [.assistant, .tool])
        #expect(messages.first?.text == "I expect to finish phase 3 in this run.")
    }

    @Test func leavesClaudesOwnThinkingOut() throws {
        #expect(try messages(thinking: "Let me look at the schema first.", signature: Self.thinking).map(\.role) == [.tool])
        #expect(try messages(thinking: "Let me look at the schema first.", signature: nil).map(\.role) == [.tool])
        #expect(try messages(thinking: "Let me look at the schema first.", signature: "not base64 !!").map(\.role) == [.tool])
    }

    @Test func skipsAnEmptyOne() throws {
        #expect(try messages(thinking: "", signature: Self.narration).map(\.role) == [.tool])
    }
}
