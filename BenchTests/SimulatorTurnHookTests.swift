import BenchKit
import Foundation
import Testing
@testable import Bench

/// The hook that holds back a command that starts a simulator, run in a
/// shell the way an agent runs it, with a stand-in for `bench`.
struct SimulatorTurnHookTests {
    private func run(_ event: String, bench: String?, shell: String = "/bin/sh") throws -> (status: Int32, said: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-turns-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var environment = ["BENCH_STATE_FILE": folder.appendingPathComponent("tab").path, "PATH": "/usr/bin:/bin"]
        if let bench {
            let tool = folder.appendingPathComponent("bench")
            try "#!/bin/sh\n\(bench)\n".write(to: tool, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
            environment["BENCH_CLI"] = tool.path
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-c", try #require(AgentHookCommands.simulatorTurn["command"] as? String)]
        process.environment = environment
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(Data(event.utf8))
        try input.fileHandleForWriting.close()
        let said = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, said)
    }

    private let boot = #"{"tool_name":"Bash","tool_input":{"command":"xcrun simctl boot \"iPhone 18\""}}"#

    @Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash"])
    func stopsTheCommandAndSaysWhy(shell: String) throws {
        // The stand-in repeats the event it was given.
        let result = try run(boot, bench: #"[ "$1 $2 $3" = "simulator check --" ] && printf 'Wait: %s' "$4""#, shell: shell)
        #expect(result.status == 0)
        #expect(result.said == "Wait: \(boot)\n")
    }

    @Test func letsItRunWhenItsTurnComes() throws {
        let result = try run(boot, bench: "echo")
        #expect(result.status == 0)
        #expect(result.said.isEmpty)
    }

    /// An older Workbench, one that isn't open, or no `bench` at all.
    @Test func letsItRunWhenWorkbenchCantAnswer() throws {
        for bench in ["echo nope; exit 1", "echo usage; exit 2", nil] {
            let result = try run(boot, bench: bench)
            #expect(result.status == 0)
            #expect(result.said.isEmpty)
        }
    }

    @Test func doesntAskAboutOtherCommands() throws {
        let result = try run(#"{"tool_name":"Bash","tool_input":{"command":"ls"}}"#, bench: "echo asked")
        #expect(result.status == 0)
        #expect(result.said.isEmpty)
    }

    /// This test's own process isn't in a tab, so this only checks that
    /// looking doesn't trip over anything.
    @Test func findsTabsThatAreBuilding() {
        _ = SimulatorScanner.tabsBuilding()
    }
}
