import Foundation
import Testing
@testable import BenchKit

private let reply = """
I read the callers too. Here's the review:
```json
{"summary": "Mostly fine — but the export path trusts a file name.",
 "findings": [
   {"category": "performance", "severity": "medium", "confidence": "high", "title": "Sorting on every render",
    "detail": "body sorts all items each time.", "impact": "Long lists scroll slowly.", "fix": "Sort once when items change.",
    "file": "List/ListView.swift", "line": "12", "quote": "+ForEach(items.sorted()) { Row($0) }"},
   {"category": "security", "severity": "critical", "confidence": "high", "title": "Path traversal in export",
    "detail": "The name from the request is joined to the folder unchecked.", "impact": "Anyone can overwrite files.",
    "fix": "Reject names with slashes.", "file": "Export.swift", "line": 40, "quote": "let url = folder.appending(path: name)"},
   {"category": "Correctness", "severity": "major", "confidence": "unsure", "title": "", "detail": "Errors are dropped."},
   {"category": "bug", "severity": "low", "title": "  ", "detail": " "}
 ]}
```
"""

@Test func parsesFindingsMostSevereFirst() throws {
    let review = try PullRequestReview.parse(reply)
    #expect(review.summary == "Mostly fine, but the export path trusts a file name.")
    #expect(review.findings.map(\.title) == ["Path traversal in export", "Errors are dropped.", "Sorting on every render"])
    #expect(review.findings.map(\.id) == [0, 1, 2])
    #expect(review.findings.map(\.category) == [.security, .bug, .performance])
    #expect(review.findings.map(\.severity) == [.critical, .high, .medium])
    // An unknown confidence is a middling one.
    #expect(review.findings[1].confidence == .medium)
    #expect(review.findings[2].line == 12)
    #expect(review.findings[0].location == "Export.swift:40")
    #expect(review.findings[1].location == nil)
}

@Test func anEmptyReviewIsAnAnswer() throws {
    let review = try PullRequestReview.parse(#"{"summary": "Nothing found.", "findings": []}"#)
    #expect(review.findings.isEmpty)
    #expect(throws: PullRequestReview.ParseError.self) { try PullRequestReview.parse("I couldn't do it.") }
    #expect(throws: PullRequestReview.ParseError.self) { try PullRequestReview.parse(#"{"other": 1}"#) }
}

@Test func suggestsTheSeriousOnesItsSureOf() throws {
    let review = try PullRequestReview.parse(reply)
    #expect(PullRequestReview.suggested(review.findings).map(\.id) == [0, 1])
    let unsure = PullRequestReview.Finding(id: 9, category: .security, severity: .critical, confidence: .low, title: "Maybe")
    #expect(PullRequestReview.suggested([unsure]).isEmpty)
}

@Test func asksToFixTheChosenOnesInOneMessage() throws {
    let review = try PullRequestReview.parse(reply)
    let text = PullRequestReview.fixPrompt([review.findings[0], review.findings[2]], number: 42)
    #expect(text.hasPrefix("A deep review of pull request #42 found these 2 problems."))
    #expect(text.contains("Don't merge."))
    #expect(text.contains("1. [Security, critical] Path traversal in export (Export.swift:40)"))
    #expect(text.contains("   Suggested fix: Reject names with slashes."))
    #expect(text.contains("2. [Performance, medium] Sorting on every render (List/ListView.swift:12)"))
    #expect(PullRequestReview.fixPrompt([review.findings[1]], number: 7).hasPrefix("A deep review of pull request #7 found this problem."))
}

@Test func showsTheEarlierFindingsInTheInput() {
    let earlier = [PullRequestReview.Finding(id: 0, category: .bug, severity: .high, title: "Crash on empty list", file: "A.swift", line: 3)]
    let input = PullRequestReview.input(title: "Fix", branch: "fix", base: "main", commits: ["Fix it"],
                                        diff: "diff --git a/A.swift b/A.swift\n+++ b/A.swift\n@@ -1 +1 @@\n+x\n", earlier: earlier)
    #expect(input.text.contains("1. Crash on empty list in A.swift:3"))
    #expect(PullRequestReview.instructions(earlier: true).contains("\"earlier\""))
    #expect(!PullRequestReview.instructions(earlier: false).contains("\"earlier\": its number"))
}
