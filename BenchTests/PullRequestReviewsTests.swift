import BenchKit
import Foundation
import Testing
@testable import Bench

/// Deep reviews: what they keep, and what carries over to the next one.
@MainActor
struct PullRequestReviewsTests {
    private func sample(commit: String, findings: [PullRequestReview.Finding]) -> PullRequestReviews.Saved {
        .init(key: "/tmp/p#42", number: 42, commit: commit, review: .init(summary: "", findings: findings),
              writtenAt: Date(timeIntervalSince1970: 1_800_000_000), seconds: 90, writer: "Claude", files: 2, commits: 1)
    }

    private func finding(_ id: Int, _ title: String, earlier: Int? = nil) -> PullRequestReview.Finding {
        .init(id: id, category: .bug, severity: .high, title: title, earlier: earlier)
    }

    @Test func newCommitsResolveWhatIsntRaisedAgain() {
        var old = sample(commit: "abc", findings: [finding(0, "Path traversal"), finding(1, "Slow sort"), finding(2, "Dropped error")])
        old.dismissed = [1]
        old.fixAsked = [0, 2]
        var next = sample(commit: "def", findings: [finding(0, "Slow sort", earlier: 2), finding(1, "New race")])
        PullRequestReviews.carry(from: old, to: &next)
        // Set aside stays set aside; a fix that's come in isn't asked for any more.
        #expect(next.dismissed == [0])
        #expect(next.fixAsked.isEmpty)
        #expect(next.resolved == ["Path traversal", "Dropped error"])
    }

    @Test func theSameCommitKeepsWhatYouAskedFor() {
        var old = sample(commit: "abc", findings: [finding(0, "Path traversal"), finding(1, "Slow sort")])
        old.fixAsked = [0]
        old.resolved = ["Earlier thing"]
        var next = sample(commit: "abc", findings: [finding(0, "Path traversal", earlier: 1)])
        PullRequestReviews.carry(from: old, to: &next)
        #expect(next.fixAsked == [0])
        #expect(next.resolved == ["Earlier thing"])
    }

    @Test func reviewsAreKeptOnDisk() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("bench-pr-reviews-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let project = Project(path: "/tmp/p")
        let reviews = PullRequestReviews(file: file)
        var item = sample(commit: "abc", findings: [finding(0, "Path traversal"), finding(1, "Slow sort")])
        item.key = PullRequestBriefs.key(root: project.url, number: 42)
        reviews.setForTesting(item)
        reviews.setDismissed(true, finding: 1, for: project, number: 42)
        reviews.setFixAsked([0, 1], for: project, number: 42)
        let again = try #require(PullRequestReviews(file: file).review(for: project, number: 42))
        #expect(again.fixAsked == [0, 1])
        // Asking for a fix brings a finding back from being set aside.
        #expect(again.dismissed.isEmpty)
    }
}
