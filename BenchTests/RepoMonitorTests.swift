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

    @Test func ignoredFilesDontRefreshButAChangedFileWrittenAgainDoes() async throws {
        let root = try repo()
        let monitor = RepoMonitor(project: Project(path: root.path))
        monitor.startWatching()
        defer { monitor.stopWatching() }
        let first = await revision(of: monitor, after: 0, within: 30)
        #expect(first >= 1)
        #expect(monitor.snapshot?.unstaged.map(\.path) == ["a.txt"])
        // Let the watch settle after the first look.
        try await Task.sleep(for: .seconds(1))
        let settled = monitor.revision
        let refreshedAt = monitor.lastRefresh

        for index in 0..<5 {
            try "x\(index)".write(to: root.appendingPathComponent("node_modules/out.js"), atomically: false, encoding: .utf8)
        }
        #expect(await revision(of: monitor, after: settled, within: 2) == settled)
        #expect(monitor.lastRefresh == refreshedAt)

        // Same line counts as before, but a different diff.
        try "one\nTOO\n".write(to: root.appendingPathComponent("a.txt"), atomically: false, encoding: .utf8)
        #expect(await revision(of: monitor, after: settled, within: 5) > settled)
    }
}
