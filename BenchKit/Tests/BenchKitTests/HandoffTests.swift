import Foundation
import Testing
@testable import BenchKit

struct HandoffTests {
    private static let folder = "/Users/matt/Apps/Bench/build/codex-fixtures/proj"

    private func handoff(_ messages: [TranscriptMessage]) -> Handoff {
        Handoff(from: "Claude", to: "Codex", folder: Self.folder, branch: "main", model: "Opus 5.5",
                messages: messages, date: Date(timeIntervalSince1970: 1_800_000_000))
    }

    @Test func aRecordedSessionReadsAsConversationAndSteps() throws {
        let messages = try Golden.lines("claude/tools.jsonl").flatMap { TranscriptParser.messages(in: $0, options: .init()) }
        let text = handoff(messages).markdown
        #expect(text.hasPrefix("# Conversation handed over from Claude"))
        #expect(text.contains("### User\n\nDo these steps in order"))
        #expect(text.contains("### Claude\n\n"))
        // Paths inside the project are written from it.
        #expect(text.contains("- Editing hello.py: `hello.py`"))
        #expect(!text.contains(Self.folder + "/hello.py"))
        #expect(text.contains("## Files Claude changed\n\n- `hello.py`\n- `NOTES.md`\n"))
        #expect(text.contains("- Branch: `main`"))
    }

    @Test func longOrQuotedToolInputsStayOnOneLine() {
        let long = String(repeating: "x", count: 500)
        let text = handoff([
            TranscriptMessage(id: "1", role: .user, text: "Go"),
            TranscriptMessage(id: "2", role: .tool, text: "Running a script", detail: "echo `date`\n" + long, toolName: "Bash"),
        ]).markdown
        #expect(text.contains("- Running a script: `` echo `date` xxx"))
        #expect(text.contains("x… ``\n"))
    }

    @Test func aChatWithNothingSaidIsEmpty() {
        #expect(handoff([]).isEmpty)
        #expect(handoff([TranscriptMessage(id: "1", role: .tool, text: "Reading a file")]).isEmpty)
        #expect(!handoff([TranscriptMessage(id: "1", role: .user, text: "Hi")]).isEmpty)
    }

    @Test func theFileIsNamedForWhenAndWhereFrom() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        #expect(handoff([]).fileName(calendar: calendar) == "2027-01-15-080000-claude.md")
    }

    @Test func thePromptPointsAtTheFileAndWaits() {
        let prompt = handoff([]).prompt(path: ".bench/handoffs/a.md")
        #expect(prompt.contains("`.bench/handoffs/a.md`"))
        #expect(prompt.contains("from Claude"))
        #expect(prompt.contains("Wait for me"))
        #expect(!prompt.contains("—"))
    }
}
