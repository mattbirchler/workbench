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
        #expect(PullRequestBriefView.readNote(saved) == "Read all 2 files in full.")
        saved.files = 5
        saved.skipped = ["a/package-lock.json", "icon.png", "b.png"]
        #expect(PullRequestBriefView.readNote(saved)
                == "Read 2 of 5 files in full. Skipped (lockfiles, generated files and pictures): package-lock.json, icon.png and 1 more.")
    }

    @Test func theVerdictCountsWhatIsLeftToTry() {
        #expect(PullRequestBriefView.verdict(todo: 0, left: 0, risk: .low) == "Nothing to try before you merge.")
        #expect(PullRequestBriefView.verdict(todo: 2, left: 2, risk: .some) == "2 things to try before you merge.")
        #expect(PullRequestBriefView.verdict(todo: 2, left: 1, risk: .some) == "1 more thing to try before you merge.")
        #expect(PullRequestBriefView.verdict(todo: 2, left: 0, risk: .some) == "You've tried everything here.")
        var saved = sample("k")
        #expect(PullRequestBriefView.progress(saved) == (1, 0))
        saved.looked = [0]
        #expect(PullRequestBriefView.progress(saved) == (1, 1))
    }

    @Test func theRailSaysWhatTheDiffShows() {
        var facts = PullRequestFacts(diff: ReviewDiff(parsing: ""))
        #expect(PullRequestBriefView.tests(facts).text == "No tests added or changed")
        #expect(PullRequestBriefView.dependencies(facts).text == "No dependency changes")
        #expect(PullRequestBriefView.deleted(facts).text == "No files deleted")
        facts.testsAdded = 6
        facts.dependencyFiles = ["web/package.json"]
        facts.deletedFiles = ["a.swift", "b.swift", "c.swift"]
        #expect(PullRequestBriefView.tests(facts).text == "6 tests added, none removed")
        #expect(PullRequestBriefView.dependencies(facts).text == "Dependencies changed: package.json")
        #expect(PullRequestBriefView.deleted(facts).text == "3 files deleted: a.swift, b.swift and 1 more")
    }

    @Test func aNewBriefKeepsTicksAndSaysWhatWasResolved() {
        func brief(_ concerns: [PullRequestBrief.Concern]) -> PullRequestBrief {
            .init(headline: "Adds a list.", risk: .some, riskNote: "", changes: [], concerns: concerns, untouched: "")
        }
        var old = sample("k", commit: "abc")
        old.brief = brief([.init(id: 0, level: .check, title: "Format changed", what: ""),
                           .init(id: 1, level: .check, title: "Items vanish", what: ""),
                           .init(id: 2, level: .minor, title: "No tests", what: "")])
        old.looked = [1]
        old.fixAsked = [0]

        // New commits: the model raises the second again, first in its list now.
        var next = sample("k", commit: "def")
        next.brief = brief([.init(id: 0, level: .check, title: "Items still vanish", what: "", earlier: 2),
                            .init(id: 1, level: .minor, title: "Something new", what: "")])
        PullRequestBriefs.carry(from: old, to: &next)
        #expect(next.looked == [0])
        #expect(next.resolved == ["Format changed", "No tests"])
        // The fix was asked of the old commit; whether it worked is what this brief says.
        #expect(next.fixAsked == nil)

        // The same commit read again, word for word: nothing is lost.
        var again = old
        again.looked = []
        again.fixAsked = nil
        PullRequestBriefs.carry(from: old, to: &again)
        #expect(again.looked == [1])
        #expect(again.fixAsked == [0])
        #expect(again.resolved == nil)
    }

    @Test func aBriefSavedBeforeRequestsStillOpens() throws {
        let file = try folder().appendingPathComponent("pr-briefs.json")
        let old = #"[{"key": "/tmp/recipes#42", "number": 42, "commit": "abc", "writtenAt": 0, "writer": "Claude", "files": 2, "commits": 1, "skipped": [], "shortened": [], "looked": [0], "brief": {"headline": "Adds a list.", "risk": "some", "riskNote": "", "changes": ["A."], "untouched": "", "concerns": [{"id": 0, "level": "check", "title": "Format changed", "what": "", "why": "", "howToCheck": ""}]}}]"#
        try old.write(to: file, atomically: true, encoding: .utf8)
        let saved = try #require(PullRequestBriefs(file: file).brief(for: Project(path: "/tmp/recipes"), number: 42))
        #expect(saved.looked == [0])
        #expect(saved.request == nil)
        #expect(saved.brief.asked == nil)
    }

    @Test func theRailSaysWhetherItDidWhatWasAsked() {
        #expect(PullRequestBriefView.asked(.init(done: .yes), label: "#118").text == "Does what #118 asked")
        #expect(PullRequestBriefView.asked(.init(done: .partly, missing: "Items can't be reordered."), label: "ENG-4").text
                == "Does part of what ENG-4 asked. Items can't be reordered.")
        #expect(PullRequestBriefView.fixStatus(agent: "Claude", newCommits: 0) == "You asked Claude to fix this. No new commits yet.")
    }
}
