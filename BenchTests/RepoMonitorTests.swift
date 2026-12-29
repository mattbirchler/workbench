import Foundation
import Testing
@testable import Bench

/// The Changes panel's git refreshes: build output in ignored folders
/// doesn't set off git, and a changed file written again still tells the
/// diff views to reload.
@MainActor
struct RepoMonitorTests {
    private func repo() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-repo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("node_modules"), withIntermediateDirectories: true)
        try "node_modules/\n".write(to: url.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "one\ntwo\n".write(to: url.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        for args in [["init", "-q"], ["add", "."], ["-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-qm", "start"]] {
            let git = Process()
            git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            git.arguments = args
            git.currentDirectoryURL = url
            try git.run()
            git.waitUntilExit()
        }
        // A change to work with.
        try "one\nTWO\n".write(to: url.appendingPathComponent("a.txt"), atomically: false, encoding: .utf8)
        return url
    }

    /// Waits for the revision to pass `old`, or for `seconds`.
    private func revision(of monitor: RepoMonitor, after old: Int, within seconds: Double) async -> Int {
        let deadline = Date().addingTimeInterval(seconds)
        while monitor.revision <= old, Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        return monitor.revision
    }

    /// Waits until the monitor has had nothing to do for two seconds' worth
    /// of looks in a row. With the whole suite running at once, the file
    /// watch can report the repo being set up long after the first refresh.
    /// Counts looks rather than time, so a stalled main thread isn't quiet.
    private func settle(_ monitor: RepoMonitor) async {
        let deadline = Date().addingTimeInterval(120)
        var quiet = 0
        var last = (monitor.revision, monitor.lastRefresh)
        while quiet < 40, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
            let now = (monitor.revision, monitor.lastRefresh)
            quiet = !monitor.isRefreshing && now == last ? quiet + 1 : 0
            last = now
        }
        #expect(quiet == 40, "The monitor never went quiet")
    }

    @Test func ignoredFilesDontRefreshButAChangedFileWrittenAgainDoes() async throws {
        let root = try repo()
        let monitor = RepoMonitor(project: Project(path: root.path))
        monitor.startWatching()
        defer { monitor.stopWatching() }
        let first = await revision(of: monitor, after: 0, within: 120)
        #expect(first >= 1)
        #expect(monitor.snapshot?.unstaged.map(\.path) == ["a.txt"])
        await settle(monitor)
        let settled = monitor.revision
        let refreshedAt = monitor.lastRefresh

        for index in 0..<5 {
            try "x\(index)".write(to: root.appendingPathComponent("node_modules/out.js"), atomically: false, encoding: .utf8)
        }
        #expect(await revision(of: monitor, after: settled, within: 2) == settled)
        #expect(monitor.lastRefresh == refreshedAt)

        // Same line counts as before, but a different diff.
        try "one\nTOO\n".write(to: root.appendingPathComponent("a.txt"), atomically: false, encoding: .utf8)
        #expect(await revision(of: monitor, after: settled, within: 60) > settled)
    }

    private func git(_ args: String..., in folder: URL) throws {
        let git = Process()
        git.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        git.arguments = ["-c", "user.name=T", "-c", "user.email=t@example.com"] + args
        git.currentDirectoryURL = folder
        git.standardError = FileHandle.nullDevice
        git.standardOutput = FileHandle.nullDevice
        try git.run()
        git.waitUntilExit()
        #expect(git.terminationStatus == 0, "git \(args.joined(separator: " "))")
    }

    private func finishFetching(_ monitor: RepoMonitor) async {
        // Long, because the whole suite running at once keeps the Mac busy.
        let deadline = Date().addingTimeInterval(120)
        while monitor.isFetching, Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        #expect(!monitor.isFetching)
    }

    /// From a worktree, where git notes the fetch somewhere else.
    @Test func theRefreshButtonFetchesAndSaysWhenItCouldnt() async throws {
        let origin = try repo()
        let clone = origin.appendingPathExtension("clone"), worktree = origin.appendingPathExtension("worktree")
        defer { for url in [origin, clone, worktree] { try? FileManager.default.removeItem(at: url) } }
        try git("clone", "-q", origin.path, clone.path, in: origin)
        try git("worktree", "add", "-q", "--track", "-b", "side", worktree.path, "origin/HEAD", in: clone)
        try git("commit", "-qam", "news", in: origin)

        let monitor = RepoMonitor(project: Project(path: worktree.path))
        monitor.fetch()
        #expect(monitor.isFetching)
        await finishFetching(monitor)
        #expect(monitor.fetchProblem == nil)
        #expect(monitor.snapshot?.unpulled == 1)
        #expect(abs(monitor.snapshot?.lastFetch?.timeIntervalSinceNow ?? -999) < 240)

        // A failed fetch says so, and doesn't pass for a fresh one.
        try git("remote", "set-url", "origin", "/nowhere/at/all", in: clone)
        monitor.fetch()
        await finishFetching(monitor)
        #expect(monitor.fetchProblem?.contains("/nowhere/at/all") == true)
        #expect(monitor.snapshot?.lastFetch == nil)
    }

    @Test func withoutARemoteTheRefreshButtonOnlyLooksAgain() async throws {
        let root = try repo()
        defer { try? FileManager.default.removeItem(at: root) }
        let monitor = RepoMonitor(project: Project(path: root.path))
        monitor.fetch()
        await finishFetching(monitor)
        #expect(monitor.fetchProblem == nil)
        #expect(monitor.snapshot != nil)
    }

    @Test func ignoredFoldersHandlesMoreThan4096Directories() async throws {
        let root = try repo()
        defer { try? FileManager.default.removeItem(at: root) }
        let client = GitClient(root: root)

        let ignored = (0..<5000).map { "node_modules/pkg-\($0)/dist/" }
        let tracked = ["src/components/", "src/hooks/"]
        let result = await client.ignoredFolders(ignored + tracked)

        #expect(result.count == ignored.count)
        #expect(result.contains("node_modules/pkg-0/dist/"))
        #expect(result.contains("node_modules/pkg-4999/dist/"))
        #expect(!result.contains("src/components/"))
        #expect(!result.contains("src/hooks/"))
    }

    @Test func ignoredFoldersHandlesBrokenPipeOutsideGitRepo() async throws {
        let nonRepo = FileManager.default.temporaryDirectory.appendingPathComponent("bench-nonrepo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: nonRepo, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: nonRepo) }

        // Large payload (> pipe buffer) ensures writing stdin when git exits immediately
        // with "not a git repository" does not terminate the process with SIGPIPE.
        let folders = (0..<5000).map { "node_modules/pkg-\($0)/nested/folder/" }
        let result = await GitClient(root: nonRepo).ignoredFolders(folders)
        #expect(result.isEmpty)
    }

    @Test func runRejectsTooManyArgumentsInsteadOfCrashing() async throws {
        let root = try repo()
        defer { try? FileManager.default.removeItem(at: root) }

        let tooMany = Array(repeating: "a.txt", count: GitClient.maxProcessArguments + 10)
        await #expect(throws: GitClient.Failure.self) {
            _ = try await GitClient(root: root).run(["status", "--"] + tooMany)
        }
    }

    @Test func changedPathsChunksLargePathLists() async throws {
        let root = try repo()
        defer { try? FileManager.default.removeItem(at: root) }

        // "a.txt" is already modified in repo(); mix it with thousands of non-existent paths.
        let paths = (0..<5000).map { "missing-\($0).txt" } + ["a.txt"]
        let changed = await GitClient(root: root).changedPaths(among: paths)
        #expect(changed == ["a.txt"])
    }
}
