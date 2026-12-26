import BenchKit
import Foundation
import Testing
@testable import Bench

/// The one total Summary leads with, from a real repository.
struct ChangeTotalsTests {
    private func repository() async throws -> (root: URL, git: GitClient) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("totals-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let git = GitClient(root: root)
        _ = try await git.run(["init", "-q", "-b", "main"])
        for (key, value) in [("user.name", "Test"), ("user.email", "test@example.com"), ("commit.gpgsign", "false")] {
            _ = try await git.run(["config", key, value])
        }
        return (root, git)
    }

    private func write(_ lines: [String], to name: String, in root: URL) throws {
        try (lines.joined(separator: "\n") + "\n").write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }

    @Test func aLineCommittedThenEditedAgainCountsOnce() async throws {
        let (root, git) = try await repository()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(["one"], to: "a.txt", in: root)
        _ = try await git.run(["add", "."])
        _ = try await git.run(["commit", "-qm", "First"])
        _ = try await git.run(["switch", "-qc", "feature"])
        try write(["one", "two"], to: "a.txt", in: root)
        _ = try await git.run(["commit", "-qam", "Second"])

        // Nothing uncommitted: the total is what the branch has.
        #expect(await git.snapshot(baseOverride: nil).total == ChangeTotals(files: 1, additions: 1, deletions: 0))

        // "two" becomes "2": the lists say +1 and +1 −1, but it's still
        // one line more than main has. The new file adds its own.
        try write(["one", "2"], to: "a.txt", in: root)
        try write(["x", "y", "z"], to: "new.txt", in: root)
        let snapshot = await git.snapshot(baseOverride: nil)
        #expect(ChangeTotals(snapshot.staged + snapshot.unstaged + snapshot.againstBase) == ChangeTotals(files: 2, additions: 5, deletions: 1))
        #expect(snapshot.total == ChangeTotals(files: 2, additions: 4, deletions: 0))
    }

    /// Git has nothing to compare with yet, so the lists stand in.
    @Test func aRepositoryWithNoCommitsStillHasATotal() async throws {
        let (root, git) = try await repository()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(["x", "y"], to: "new.txt", in: root)
        let snapshot = await git.snapshot(baseOverride: nil)
        #expect(snapshot.total == nil)
        #expect(snapshot.changesSnapshot(branches: [], chosenBase: nil).totals == ChangeTotals(files: 1, additions: 2, deletions: 0))
    }

    /// Snapshots and what .gitattributes marks are counted apart, in the
    /// lists and in the total. A file it unmarks counts as written.
    @Test func generatedFilesAreCountedApart() async throws {
        let (root, git) = try await repository()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(["api.txt linguist-generated", "yarn.lock -linguist-generated"], to: ".gitattributes", in: root)
        _ = try await git.run(["add", "."])
        _ = try await git.run(["commit", "-qm", "First"])
        _ = try await git.run(["switch", "-qc", "feature"])
        try write(["a", "b", "c"], to: "app.test.ts.snap", in: root)
        try write(["a", "b"], to: "api.txt", in: root)
        _ = try await git.run(["add", "."])
        _ = try await git.run(["commit", "-qm", "Second"])
        #expect(await git.snapshot(baseOverride: nil).generatedTotal == ChangeTotals(files: 2, additions: 5, deletions: 0))

        try write(["a", "b", "c", "d"], to: "app.test.ts.snap", in: root)
        try write(["x"], to: "yarn.lock", in: root)
        try write(["x"], to: "app é.ts", in: root)
        let snapshot = await git.snapshot(baseOverride: nil)
        #expect(snapshot.total == ChangeTotals(files: 4, additions: 8, deletions: 0))
        #expect(snapshot.generatedTotal == ChangeTotals(files: 2, additions: 6, deletions: 0))
        #expect(snapshot.unstaged.filter(\.isGenerated).map(\.path) == ["app.test.ts.snap"])
        #expect(Set(snapshot.againstBase.filter(\.isGenerated).map(\.path)) == ["app.test.ts.snap", "api.txt"])
        #expect(snapshot.filesInOrder(section: nil).map(\.path) == ["app é.ts", "yarn.lock", "app.test.ts.snap", "api.txt"])
    }
}
