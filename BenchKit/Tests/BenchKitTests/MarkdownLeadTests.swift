import Testing
@testable import BenchKit

struct MarkdownLeadTests {
    @Test func keepsTheOpeningSentencesAndTheirMarkdown() {
        let reply = """
            [PR #301](https://github.com/a/b/pull/301) is merged into `main`, and the new build is in `/Applications`. I deleted the branch on GitHub and locally.

            Workbench is still running the old copy, so **quit and reopen it**.
            """
        #expect(MarkdownLead.lead(of: reply)
            == "[PR #301](https://github.com/a/b/pull/301) is merged into `main`, and the new build is in `/Applications`. I deleted the branch on GitHub and locally.")
    }

    @Test func stopsAtAWholeSentence() {
        let long = "The " + String(repeating: "word ", count: 30) + "end."
        #expect(MarkdownLead.lead(of: "Fixed the crash when closing a tab. \(long)") == "Fixed the crash when closing a tab.")
        // A long first sentence is kept whole, for the view to cut.
        #expect(MarkdownLead.lead(of: "\(long) More.") == long)
    }

    @Test func aShortOpenerBringsTheNextSentence() {
        let next = "The " + String(repeating: "very ", count: 30) + "long one."
        #expect(MarkdownLead.lead(of: "Done. \(next) Third.") == "Done. \(next)")
    }

    @Test func stopsInsideMarksAndNumbersDontEndASentence() {
        let tail = "The " + String(repeating: "word ", count: 30)
        #expect(MarkdownLead.lead(of: "**It works. Really.** Version 0.18.1 is out, e.g. here. \(tail)")
            == "**It works. Really.** Version 0.18.1 is out, e.g. here.")
    }

    @Test func skipsAHeadingAndKeepsAListItLeadsInto() {
        #expect(MarkdownLead.lead(of: "## Result\n\nAll tests pass.\n\n- one") == "All tests pass.")
        #expect(MarkdownLead.lead(of: "Both are fixed:\n\n- one\n- two\n- three") == "Both are fixed:\n\n- one\n- two")
        #expect(MarkdownLead.lead(of: "- one\n- two") == "- one\n- two")
    }
}
