import Foundation
import Testing
@testable import Bench

/// A branch name Workbench makes up never lands on a branch that's already
/// there, locally or on a remote, so a new agent starts fresh from its base.
struct UnusedBranchTests {
    private func git(_ args: [String], in folder: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["-C", folder.path, "-c", "user.name=Test", "-c", "user.email=test@example.com"] + args
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0, "git \(args.joined(separator: " "))")
    }

    private func repo() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bench-unused-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try git(["init", "-q", "-b", "main"], in: url)
        try git(["commit", "-q", "--allow-empty", "-m", "first"], in: url)
        return url
    }

    @Test func freeNameIsKept() async throws {
        let repo = try repo()
        defer { try? FileManager.default.removeItem(at: repo) }
        #expect(await Worktrees.unusedBranch("feat/add-dark-mode-toggle", repo: repo) == "feat/add-dark-mode-toggle")
    }

    @Test func oldLocalBranchIsSkipped() async throws {
        let repo = try repo()
        defer { try? FileManager.default.removeItem(at: repo) }
        try git(["branch", "feat/add-dark-mode-toggle"], in: repo)
        try git(["branch", "feat/add-dark-mode-toggle-2"], in: repo)
        #expect(await Worktrees.unusedBranch("feat/add-dark-mode-toggle", repo: repo) == "feat/add-dark-mode-toggle-3")
    }

    @Test func remoteBranchIsSkipped() async throws {
        let repo = try repo()
        defer { try? FileManager.default.removeItem(at: repo) }
        try git(["update-ref", "refs/remotes/origin/fix/crash-on-launch", "HEAD"], in: repo)
        #expect(await Worktrees.unusedBranch("fix/crash-on-launch", repo: repo) == "fix/crash-on-launch-2")
    }
}
