import Foundation
import BenchKit
import Testing
@testable import Bench

/// The Changes panel animates a commit landing, and nothing else that
/// happens to change the same numbers.
@MainActor
struct CommitMarkTests {
    private static let place = UUID()

    private func mark(_ commits: [String], files: Int = 0, lines: Int = 0, branch: String? = "feature", place: UUID? = Self.place) -> CommitMark {
        CommitMark(place: place, branch: branch, commits: commits, uncommittedFiles: files, uncommittedLines: lines)
    }

    @Test func committingEverythingOrPartOfIt() {
        let before = mark(["b", "a"], files: 3, lines: 40)
        #expect(before.isCommitted(in: mark(["c", "b", "a"])))
        #expect(before.isCommitted(in: mark(["d", "c", "b", "a"], files: 1, lines: 5)))
        // The branch's first commit, and one that only renames a file.
        #expect(mark([], files: 1, lines: 9).isCommitted(in: mark(["a"])))
        #expect(mark(["a"], files: 1).isCommitted(in: mark(["b", "a"])))
    }

    @Test func otherChangesDoNotPlay() {
        let before = mark(["b", "a"], files: 3, lines: 40)
        // An edit, an undo, and an amend.
        #expect(!before.isCommitted(in: mark(["b", "a"], files: 4, lines: 60)))
        #expect(!before.isCommitted(in: mark(["b", "a"])))
        #expect(!before.isCommitted(in: mark(["c", "a"])))
        // A pull, which leaves what's uncommitted alone.
        #expect(!before.isCommitted(in: mark(["c", "b", "a"], files: 3, lines: 40)))
        // A rebase, another branch, and another project.
        #expect(!before.isCommitted(in: mark(["y", "x", "w"])))
        #expect(!before.isCommitted(in: mark(["c", "b", "a"], branch: "other")))
        #expect(!before.isCommitted(in: mark(["c", "b", "a"], place: UUID())))
    }
}
