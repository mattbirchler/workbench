import Foundation
import Testing
@testable import Bench

/// A branch is compared against, and merged into, its pull request's base.
@MainActor
struct PullRequestBaseTests {
    /// main, a `port` branch one commit on, and `feature` one past that,
    /// checked out. `port` is only on the remote, as after a fetch.
    private func repository() async throws -> (root: URL, git: GitClient) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("base-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let git = GitClient(root: root)
        _ = try await git.run(["init", "-q", "-b", "main"])
        for (key, value) in [("user.name", "Test"), ("user.email", "test@example.com"), ("commit.gpgsign", "false")] {
            _ = try await git.run(["config", key, value])
        }
        _ = try await git.run(["commit", "-q", "--allow-empty", "-m", "First"])
        _ = try await git.run(["switch", "-qc", "feature"])
        _ = try await git.run(["commit", "-q", "--allow-empty", "-m", "Port"])
        _ = try await git.run(["update-ref", "refs/remotes/origin/port", "HEAD"])
        _ = try await git.run(["commit", "-q", "--allow-empty", "-m", "Feature"])
        return (root, git)
    }

    /// Waits for the monitor to compare against `base`.
    private func compares(_ monitor: RepoMonitor, against base: String) async -> Bool {
        let deadline = Date().addingTimeInterval(20)
        while monitor.snapshot?.baseRef != base, Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        return monitor.snapshot?.baseRef == base
    }

    @Test func readsTheBase() throws {
        let json = #"{"number":7,"title":"Thing","url":"https://github.com/o/r/pull/7","state":"OPEN","baseRefName":"port"}"#
        #expect(try #require(PullRequests.parse(Data(json.utf8))).base == "port")
    }

    @Test func comparesAgainstThePullRequestsBase() async throws {
        let (root, git) = try await repository()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(await git.snapshot(baseOverride: nil).commits.map(\.subject) == ["Feature", "Port"])

        let snapshot = await git.snapshot(baseOverride: "main", pullRequestBase: PullRequestBase(branch: "feature", name: "port"))
        #expect(snapshot.baseRef == "origin/port")
        #expect(snapshot.commits.map(\.subject) == ["Feature"])
    }

    /// In a fork's clone, `origin` has a branch of the same name that isn't
    /// the one the pull request merges into.
    @Test func aForksPullRequestComparesAgainstTheRepoItsOn() async throws {
        let (root, git) = try await repository()
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try await git.run(["remote", "add", "origin", "https://github.com/me/thing.git"])
        _ = try await git.run(["remote", "add", "upstream", "git@github.com:Owner/thing.git"])
        _ = try await git.run(["update-ref", "refs/remotes/origin/main", "main"])
        _ = try await git.run(["update-ref", "refs/remotes/upstream/main", "HEAD~1"])

        var base = PullRequestBase(branch: "feature", name: "main", url: URL(string: "https://github.com/owner/thing/pull/7"))
        let snapshot = await git.snapshot(baseOverride: nil, pullRequestBase: base)
        #expect(snapshot.baseRef == "upstream/main")
        #expect(snapshot.commits.map(\.subject) == ["Feature"])

        // Without a remote for it, `origin` is still the best guess.
        base.url = URL(string: "https://github.com/elsewhere/thing/pull/7")
        #expect(await git.snapshot(baseOverride: nil, pullRequestBase: base).baseRef == "origin/main")
    }

    @Test func findsTheRemoteAPullRequestIsOn() {
        func remote(_ page: String, _ remotes: [(String, String)]) -> String? {
            let listing = remotes.map { "\($0.0)\t\($0.1) (fetch)\n\($0.0)\t\($0.1) (push)" }.joined(separator: "\n")
            return PullRequestBase(branch: "x", name: "main", url: URL(string: page)).remote(in: listing)
        }
        let github = "https://github.com/o/r/pull/7"
        for address in ["https://github.com/o/r.git", "https://github.com/O/R/", "git@github.com:o/r.git", "ssh://git@github.com/o/r", "work:o/r"] {
            #expect(remote(github, [("origin", "https://github.com/me/r.git"), ("up", address)]) == "up")
        }
        // Another server's SSH address, on a host and port of its own.
        #expect(remote("https://git.example.org/o/r/pulls/7", [("origin", "ssh://git@ssh.example.org:2222/me/r.git"),
                                                               ("up", "ssh://git@ssh.example.org:2222/o/r.git")]) == "up")
        // A mirror with the same owner and name doesn't come first.
        #expect(remote(github, [("mirror", "https://git.example.org/o/r"), ("origin", "git@github.com:o/r.git")]) == "origin")
        #expect(remote(github, [("mirror", "https://git.example.org/o/r"), ("origin", "work:o/r.git")]) == "origin")
        // Not the same repo, however alike.
        #expect(remote(github, [("origin", "https://github.com/me/r.git"), ("x", "https://github.com/o/r2"), ("y", "/o/r")]) == nil)
    }

    @Test func anotherBranchsOrAMissingBaseIsLeftOut() async throws {
        let (root, git) = try await repository()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(await git.snapshot(baseOverride: nil, pullRequestBase: PullRequestBase(branch: "other", name: "port")).baseRef == "main")
        #expect(await git.snapshot(baseOverride: nil, pullRequestBase: PullRequestBase(branch: "feature", name: "gone")).baseRef == "main")
    }

    /// A worktree starts with the base it was made from, which the pull
    /// request's replaces. One picked by hand stays until it's let go.
    @Test func aPickedBaseGoesFirst() async throws {
        let (root, _) = try await repository()
        defer { try? FileManager.default.removeItem(at: root) }
        var worktree = Project(path: root.path)
        worktree.parentID = UUID()
        worktree.baseRef = "main"
        let monitor = RepoMonitor(project: worktree)
        monitor.pullRequestBase = PullRequestBase(branch: "feature", name: "port")
        #expect(await compares(monitor, against: "origin/port"))
        #expect(monitor.chosenBase == nil)

        monitor.pickBase("main")
        #expect(await compares(monitor, against: "main"))
        #expect(monitor.chosenBase == "main")

        monitor.pickBase(nil)
        #expect(await compares(monitor, against: "origin/port"))
    }

    /// A pick saved before Workbench told the two apart.
    @Test func anEarlierPickStays() async throws {
        let (root, _) = try await repository()
        defer { try? FileManager.default.removeItem(at: root) }
        var project = Project(path: root.path)
        project.baseRef = "main"
        let monitor = RepoMonitor(project: project)
        monitor.pullRequestBase = PullRequestBase(branch: "feature", name: "port")
        monitor.refresh()
        #expect(await compares(monitor, against: "main"))
        #expect(monitor.chosenBase == "main")
    }
}
