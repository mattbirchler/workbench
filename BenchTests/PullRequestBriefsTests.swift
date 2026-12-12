import BenchKit
import Foundation
import Testing
@testable import Bench

/// The pull request page: its tab, the briefs it keeps, and the diff it
/// has the agent read.
@MainActor
struct PullRequestBriefsTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-pr-brief-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    private func git(_ args: [String], in url: URL) throws -> String {
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["-c", "user.name=T", "-c", "user.email=t@example.com"] + args
        git.currentDirectoryURL = url
        let pipe = Pipe()
        git.standardOutput = pipe
        git.standardError = FileHandle.nullDevice
        try git.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        git.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func sample(_ key: String, commit: String = "abc") -> PullRequestBriefs.Saved {
        let brief = PullRequestBrief(headline: "Adds a list.", risk: .some, riskNote: "", changes: [],
                                     concerns: [.init(id: 0, level: .check, title: "Format changed", what: "")], untouched: "")
        return .init(key: key, number: 42, commit: commit, brief: brief, writtenAt: Date(timeIntervalSince1970: 1_800_000_000),
                     writer: "Claude", files: 2, commits: 1)
    }

    @Test func aPullRequestOpensInOneTabOfItsOwn() throws {
        let store = AppStore(fileURL: try folder().appendingPathComponent("state.json"))
        guard case .added(let project) = store.addProject(path: try folder().path, source: .folderPicker) else {
            throw CancellationError()
        }
        store.openReview(.branch("feature"), in: project.id)
        store.openReview(.pullRequest(42), in: project.id)
        store.openReview(.pullRequest(42), in: project.id)
        let reviews = store.project(project.id)?.tabs.filter { $0.kind == .review } ?? []
        #expect(reviews.map(\.title) == ["Review feature", "Pull Request #42"])
        #expect(store.project(project.id)?.selectedTab?.review?.pullRequest == 42)
    }

    @Test func aReviewTabSavedBeforePullRequestPagesStillOpens() throws {
        let old = try JSONDecoder().decode(ReviewTarget.self, from: Data(#"{"title": "Review main"}"#.utf8))
        #expect(old.pullRequest == nil)
        let saved = try JSONEncoder().encode(ReviewTarget.pullRequest(7))
        #expect(try JSONDecoder().decode(ReviewTarget.self, from: saved).pullRequest == 7)
    }

    @Test func aBriefIsKeptWithWhatYouTickedOff() throws {
        let file = try folder().appendingPathComponent("pr-briefs.json")
        let project = Project(path: "/tmp/recipes")
        let key = PullRequestBriefs.key(root: project.url, number: 42)
        let briefs = PullRequestBriefs(file: file)
        #expect(briefs.brief(for: project, number: 42) == nil)
        briefs.setForTesting(sample(key))
        briefs.setLooked(true, concern: 0, for: project, number: 42)

        let again = PullRequestBriefs(file: file)
        #expect(again.brief(for: project, number: 42)?.brief.headline == "Adds a list.")
        #expect(again.brief(for: project, number: 42)?.looked == [0])
        // Another pull request in the same folder has its own.
        #expect(again.brief(for: project, number: 43) == nil)
    }

    @Test func theAgentReadsWhatThePullRequestChangedSinceItsBase() async throws {
        let repo = try folder()
        try "one\n".write(to: repo.appendingPathComponent("a.txt"), atomically: false, encoding: .utf8)
        try git(["init", "-q", "-b", "main"], in: repo)
        try git(["add", "."], in: repo)
        try git(["commit", "-qm", "start"], in: repo)
        try git(["checkout", "-qb", "feature"], in: repo)
        for (text, message) in [("one\ntwo\n", "Add two"), ("one\ntwo\nthree\n", "Add three")] {
            try text.write(to: repo.appendingPathComponent("a.txt"), atomically: false, encoding: .utf8)
            try git(["commit", "-qam", message], in: repo)
        }
        let head = try git(["rev-parse", "HEAD"], in: repo)
        // Main moving on doesn't change what the branch did.
        try git(["checkout", "-q", "main"], in: repo)
        try "other\n".write(to: repo.appendingPathComponent("b.txt"), atomically: false, encoding: .utf8)
        try git(["add", "."], in: repo)
        try git(["commit", "-qm", "elsewhere"], in: repo)

        let source = try #require(await PullRequestBriefs.source(root: repo, head: head, baseRef: "main"))
        #expect(source.commits == ["Add two", "Add three"])
        #expect(source.diff.contains("+three"))
        #expect(!source.diff.contains("b.txt"))
        // A commit that was never pulled to this Mac.
        #expect(await PullRequestBriefs.source(root: repo, head: String(repeating: "0", count: 39) + "1", baseRef: "main") == nil)
    }

    @Test func thePageSaysHowFarThePullRequestHasMovedOn() {
        #expect(PullRequestBriefView.staleText(1) == "1 new commit since this was written.")
        #expect(PullRequestBriefView.staleText(3) == "3 new commits since this was written.")
        #expect(PullRequestBriefView.staleText(nil) == "This pull request has changed since this was written.")
        #expect(PullRequestBriefView.counts(files: 1, commits: 2) == "1 file, 2 commits")
        var saved = sample("k")
        #expect(PullRequestBriefView.unreadNote(saved) == nil)
        saved.skipped = ["a/package-lock.json", "icon.png", "b.png"]
        #expect(PullRequestBriefView.unreadNote(saved) == "Not read (lockfiles, generated files and pictures): package-lock.json, icon.png and 1 more.")
    }
}
