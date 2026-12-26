import BenchKit
import Foundation
import Testing
@testable import Bench

/// The hook that tells an agent when macOS has kept a tool out of another
/// app's data, run in a shell the way Claude Code runs it.
struct DiskAccessHintTests {
    private let blockedRead = #"{"hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_input":{"command":"ls ~/Library/Group\\ Containers/2BUA8C4S2C.com.1password"},"error":"ls: /Users/me/Library/Group Containers/2BUA8C4S2C.com.1password: Operation not permitted"}"#
    private let noAccounts = #"{"hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_input":{"command":"op whoami"},"error":"[ERROR] 2026/11/29 16:47:56 no account found for filter"}"#
    private let otherFailure = #"{"hook_event_name":"PostToolUseFailure","tool_name":"Bash","tool_input":{"command":"rm /System/x"},"error":"rm: /System/x: Operation not permitted"}"#

    /// What the hook prints for `inputs`, one after another in the same
    /// tab. `hasAccess` decides whether the file standing in for one that
    /// Full Disk Access guards can be opened.
    private func run(_ inputs: [String], hasAccess: Bool, shell: String = "/bin/sh") throws -> [String] {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-disk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let probe = folder.appendingPathComponent("guarded")
        if hasAccess { try Data("x".utf8).write(to: probe) }
        let command = try #require(AgentHookCommands.diskAccessHint(after: "PostToolUseFailure")["command"] as? String)

        return try inputs.map { input in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: shell)
            process.arguments = ["-c", command]
            process.environment = ["BENCH_STATE_FILE": folder.appendingPathComponent("tab").path,
                                   "BENCH_DISK_ACCESS_PROBE": probe.path, "PATH": "/usr/bin:/bin"]
            let stdin = Pipe(), stdout = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            try process.run()
            stdin.fileHandleForWriting.write(Data(input.utf8))
            try stdin.fileHandleForWriting.close()
            let output = stdout.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
            return String(decoding: output, as: UTF8.self)
        }
    }

    @Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash"])
    func aBlockedReadGetsTheAdvice(shell: String) throws {
        let outputs = try run([blockedRead], hasAccess: false, shell: shell)
        let output = try #require(outputs.first)
        let json = try #require(try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
        let specific = try #require(json["hookSpecificOutput"] as? [String: Any])
        #expect(specific["hookEventName"] as? String == "PostToolUseFailure")
        #expect(specific["additionalContext"] as? String == AgentHookCommands.diskAccessAdvice)
    }

    @Test func onePasswordFindingNoAccountsGetsTheAdvice() throws {
        let outputs = try run([noAccounts], hasAccess: false)
        #expect(outputs.first?.contains("Full Disk Access") == true)
    }

    @Test func nothingIsSaidWhenTheTabHasAccess() throws {
        let outputs = try run([blockedRead, noAccounts], hasAccess: true)
        #expect(outputs == ["", ""])
    }

    @Test func otherFailuresAreLeftAlone() throws {
        let outputs = try run([otherFailure], hasAccess: false)
        #expect(outputs == [""])
    }

    @Test func theAdviceIsGivenOnceNotEveryTime() throws {
        let outputs = try run([blockedRead, blockedRead, noAccounts], hasAccess: false)
        #expect(outputs.first?.isEmpty == false)
        #expect(Array(outputs.dropFirst()) == ["", ""])
    }

    /// The advice sits inside single quotes in the shell and inside a
    /// JSON string, so neither may be ended by it.
    @Test func theAdviceNeedsNoEscaping() {
        #expect(!AgentHookCommands.diskAccessAdvice.contains { "'\"\\\n".contains($0) })
        #expect(!AgentHookCommands.diskAccessAdvice.contains("\u{2014}"))
    }

    @Test func fullDiskAccessIsJudgedByOpeningAGuardedFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("bench-guarded-\(UUID().uuidString)")
        #expect(!FullDiskAccess.isGranted(opening: [file.path]))
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(FullDiskAccess.isGranted(opening: ["/nowhere/at/all", file.path]))
    }
}
