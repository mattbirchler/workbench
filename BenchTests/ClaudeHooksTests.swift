import Foundation
import Testing
@testable import Bench

/// Bench's tool hooks, run in a shell the way Claude Code runs them: a
/// subagent working in the background mustn't hide a question Claude is
/// asking you.
struct ClaudeHooksTests {
    private func command(_ event: String) throws -> String {
        let hooks = try #require(ClaudeProvider.hooks["hooks"] as? [String: Any])
        let groups = try #require(hooks[event] as? [[String: Any]])
        let first = try #require(groups.first?["hooks"] as? [[String: Any]])
        return try #require(first.first?["command"] as? String)
    }

    /// Runs a hook with `input` on stdin against a fresh state file that
    /// says `state`, after a tool file that says `tool`.
    private func run(_ event: String, input: String, state: String, tool: String,
                     shell: String = "/bin/sh") throws -> (state: String, tool: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stateFile = folder.appendingPathComponent("tab")
        try Data(state.utf8).write(to: stateFile)
        try Data(tool.utf8).write(to: stateFile.appendingPathExtension("tool.json"))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-c", try command(event)]
        process.environment = ["BENCH_STATE_FILE": stateFile.path, "PATH": "/usr/bin:/bin"]
        let stdin = Pipe()
        process.standardInput = stdin
        try process.run()
        stdin.fileHandleForWriting.write(Data(input.utf8))
        try stdin.fileHandleForWriting.close()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return (try String(contentsOf: stateFile, encoding: .utf8),
                try String(contentsOf: stateFile.appendingPathExtension("tool.json"), encoding: .utf8))
    }

    private let question = #"{"tool_name":"AskUserQuestion","tool_input":{"questions":[]},"hook_event_name":"PreToolUse"}"#
    private let subagentBash = #"{"session_id":"s","agent_id":"a1","agent_type":"Explore","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}"#
    private let mainBash = #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"echo \"agent_id\": hi"}}"#

    @Test(arguments: ["/bin/sh", "/bin/zsh", "/bin/bash"])
    func aSubagentLeavesAQuestionOnScreen(shell: String) throws {
        let before = try run("PreToolUse", input: subagentBash, state: "waiting", tool: question, shell: shell)
        #expect(before.tool == question)
        let after = try run("PostToolUse", input: subagentBash, state: "waiting", tool: question, shell: shell)
        #expect(after.state == "waiting")
    }

    @Test func aPlanApprovalStaysUpToo() throws {
        let plan = #"{"tool_name":"ExitPlanMode","tool_input":{}}"#
        #expect(try run("PostToolUse", input: subagentBash, state: "waiting", tool: plan).state == "waiting")
    }

    @Test func theMainConversationStillMovesOn() throws {
        // Answering the question: Claude's own PostToolUse means it's working again.
        #expect(try run("PostToolUse", input: question, state: "waiting", tool: question).state == "working")
        // "agent_id" inside a command's text isn't a subagent.
        let next = try run("PreToolUse", input: mainBash, state: "waiting", tool: question)
        #expect(next.tool == mainBash)
    }

    /// Runs every hook of `event` whose matcher fits `tool`, the way
    /// Claude Code does, against `folder`'s state file.
    private func runAll(_ event: String, tool: String, input: String, stateFile: URL) throws {
        let hooks = try #require(ClaudeProvider.hooks["hooks"] as? [String: Any])
        let groups = try #require(hooks[event] as? [[String: Any]])
        for group in groups {
            if let matcher = group["matcher"] as? String, tool.range(of: "^(\(matcher))$", options: .regularExpression) == nil { continue }
            for hook in group["hooks"] as? [[String: Any]] ?? [] {
                guard let command = hook["command"] as? String else { continue }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-c", command]
                process.environment = ["BENCH_STATE_FILE": stateFile.path, "PATH": "/usr/bin:/bin"]
                let stdin = Pipe()
                process.standardInput = stdin
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try process.run()
                stdin.fileHandleForWriting.write(Data(input.utf8))
                try stdin.fileHandleForWriting.close()
                process.waitUntilExit()
            }
        }
    }

    private func ask(_ id: String, _ event: String = "PreToolUse") -> String {
        #"{"session_id":"s","hook_event_name":"\#(event)","tool_name":"AskUserQuestion","tool_use_id":"\#(id)","tool_input":{"questions":[{"question":"Which? \"tool_use_id\": \"nope\"","header":"H","options":[{"label":"A"},{"label":"B"}]}]}}"#
    }

    private func askFiles(_ stateFile: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: stateFile.deletingLastPathComponent().path)
            .filter { $0.hasPrefix("tab.ask-") }.sorted()
    }

    /// Claude can make two AskUserQuestion calls in one message. Both
    /// PreToolUse hooks run before either is answered, and answering the
    /// first leaves the second on screen.
    @Test func questionsAskedTogetherStayUntilEachIsAnswered() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stateFile = folder.appendingPathComponent("tab")
        let state = { try String(contentsOf: stateFile, encoding: .utf8) }

        try runAll("PreToolUse", tool: "AskUserQuestion", input: ask("toolu_A"), stateFile: stateFile)
        try runAll("PreToolUse", tool: "AskUserQuestion", input: ask("toolu_B"), stateFile: stateFile)
        #expect(try askFiles(stateFile) == ["tab.ask-toolu_A.json", "tab.ask-toolu_B.json"])
        #expect(try state() == "waiting")

        try runAll("PostToolUse", tool: "AskUserQuestion", input: ask("toolu_A", "PostToolUse"), stateFile: stateFile)
        #expect(try askFiles(stateFile) == ["tab.ask-toolu_B.json"])
        #expect(try state() == "waiting")

        try runAll("PostToolUse", tool: "AskUserQuestion", input: ask("toolu_B", "PostToolUse"), stateFile: stateFile)
        #expect(try askFiles(stateFile).isEmpty)
        #expect(try state() == "working")

        // One left over from an interrupted turn goes with the next prompt.
        try runAll("PreToolUse", tool: "AskUserQuestion", input: ask("toolu_C"), stateFile: stateFile)
        try runAll("UserPromptSubmit", tool: "", input: #"{"prompt":"hi"}"#, stateFile: stateFile)
        #expect(try askFiles(stateFile).isEmpty)
    }

    /// Esc, or denying a tool: Stop doesn't run, only Interrupt.
    @Test func interruptingEndsTheTurn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let stateFile = folder.appendingPathComponent("tab")
        try runAll("PreToolUse", tool: "AskUserQuestion", input: ask("toolu_A"), stateFile: stateFile)
        try runAll("Interrupt", tool: "", input: #"{"hook_event_name":"Interrupt","source":"user","reason":"permission_denied","via":"terminal"}"#, stateFile: stateFile)
        #expect(try String(contentsOf: stateFile, encoding: .utf8) == "done")
        #expect(try askFiles(stateFile).isEmpty)
    }

    @Test func aSubagentOutsideAQuestionIsRecordedAsBefore() throws {
        // A subagent's permission prompt: approving it means work goes on.
        let bash = #"{"tool_name":"Bash","tool_input":{"command":"ls"}}"#
        #expect(try run("PostToolUse", input: subagentBash, state: "waiting", tool: bash).state == "working")
        // Background work after Claude's turn ended.
        #expect(try run("PostToolUse", input: subagentBash, state: "done", tool: bash).state == "working")
        #expect(try run("PreToolUse", input: subagentBash, state: "working", tool: bash).tool == subagentBash)
    }
}
