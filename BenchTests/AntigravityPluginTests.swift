import BenchKit
import Foundation
import Testing
@testable import Bench

/// Workbench's plugin for the Antigravity CLI: what's in it, how its
/// events are read, and when it counts as installed.
@MainActor
struct AntigravityPluginTests {
    /// Pinned word for word: these run inside every `agy` session of
    /// anyone who installs the plugin.
    @Test func thePluginsFiles() throws {
        try Golden.check(AntigravityPlugin.hooksFile, "antigravity/plugin-hooks.json")
        try Golden.check(AntigravityPlugin.manifest, "antigravity/plugin-manifest.json")
    }

    @Test func everyHookDoesNothingOutsideAWorkbenchTab() throws {
        let file = try #require(try JSONSerialization.jsonObject(with: Data(AntigravityPlugin.hooksFile.utf8)) as? [String: Any])
        let events = try #require(file["workbench"] as? [String: [[String: Any]]])
        #expect(Set(events.keys) == ["SessionStart", "PreInvocation", "PreToolUse", "PostToolUse", "Stop"])
        for (event, entries) in events {
            // Tool events take groups with a matcher. The others take the commands themselves.
            let handlers = ["PreToolUse", "PostToolUse"].contains(event) ? entries.flatMap { $0["hooks"] as? [[String: Any]] ?? [] } : entries
            #expect(!handlers.isEmpty)
            for handler in handlers {
                let command = try #require(handler["command"] as? String)
                // Each starts by checking for a variable only a Workbench tab sets.
                #expect(command.hasPrefix(#"if [ -n "$BENCH_STATE_FILE" ]"#) || command.hasPrefix(#"if [ -n "$BENCH_SESSION_FILE" ]"#), "\(event): \(command)")
            }
        }
    }

    /// Runs the real commands, the way `agy` does: `sh -c`, event on stdin.
    private func run(_ event: String, input: String, environment: [String: String]) throws -> String {
        var output = ""
        for (name, _, commands) in AntigravityPlugin.hooks where name == event {
            for command in commands {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", command]
                process.environment = environment
                let stdin = Pipe(), stdout = Pipe()
                process.standardInput = stdin
                process.standardOutput = stdout
                try process.run()
                stdin.fileHandleForWriting.write(Data(input.utf8))
                try stdin.fileHandleForWriting.close()
                output += String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                #expect(process.terminationStatus == 0)
            }
        }
        return output
    }

    private func event(_ name: String, _ more: String = "") -> String {
        #"{"conversationId":"0f30cb62","cwd":"/tmp/app","hookEventName":"\#(name)",\#(more)"lastUserInput":"Say ok","modelName":"gemini-4-neon-high","rootConversationId":"0f30cb62","transcriptPath":"/tmp/brain/0f30cb62/.system_generated/logs/transcript_full.jsonl"}"#
    }

    @Test func theHooksFollowATurn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agy-hooks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = folder.appendingPathComponent("tab"), session = folder.appendingPathComponent("tab.json")
        let tab = ["BENCH_STATE_FILE": state.path, "BENCH_SESSION_FILE": session.path, "BENCH_ANTIGRAVITY_START": #"{"injectSteps":[]}"#]
        func stateNow() -> String? { try? String(contentsOf: state, encoding: .utf8) }
        func saved(_ name: String) -> [String: Any]? {
            (try? Data(contentsOf: URL(fileURLWithPath: state.path + ".\(name).json")))
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }.map(Agents.hookEvent)
        }

        // The session-start hook prints the note and nothing else.
        #expect(try run("SessionStart", input: event("SessionStart"), environment: tab) == #"{"injectSteps":[]}"#)
        #expect(saved("start")?["model"] as? String == "gemini-4-neon-high")
        try FileManager.default.removeItem(at: session)

        // The first model call of a turn records the session again (a
        // resumed conversation has no session start) and the prompt.
        #expect(try run("PreInvocation", input: event("PreInvocation", #""initialNumSteps":1,"invocationNum":0,"#), environment: tab).isEmpty)
        #expect(stateNow() == "working")
        #expect(saved("prompt")?["prompt"] as? String == "Say ok")
        let record = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        #expect(Agents.hookEvent(record)["session_id"] as? String == "0f30cb62")
        try FileManager.default.removeItem(at: session)
        #expect(try run("PreInvocation", input: event("PreInvocation", #""initialNumSteps":4,"invocationNum":1,"#), environment: tab).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: session.path))

        // Before a tool, nothing is printed: `{}` there would deny it.
        let call = #""stepIdx":3,"toolCall":{"args":{"CommandLine":"echo hi","toolSummary":"Echo hi command"},"id":"call_1","name":"run_command"},"#
        #expect(try run("PreToolUse", input: event("PreToolUse", call), environment: tab).isEmpty)
        #expect(saved("tool")?["tool_name"] as? String == "Bash")
        #expect((saved("tool")?["tool_input"] as? [String: Any])?["command"] as? String == "echo hi")
        #expect(try run("PostToolUse", input: event("PostToolUse", call), environment: tab).isEmpty)
        #expect(stateNow() == "working")

        #expect(try run("Stop", input: event("Stop", #""terminationReason":"NO_TOOL_CALL","#), environment: tab).isEmpty)
        #expect(stateNow() == "done")
        #expect(saved("stop")?["transcript_path"] as? String == "/tmp/brain/0f30cb62/.system_generated/logs/transcript_full.jsonl")

        // Subagent events never overwrite the root session, prompt, tool, or state.
        func subagentEvent(_ name: String, _ more: String = "") -> String {
            #"{"conversationId":"sub-9999","cwd":"/tmp/app","hookEventName":"\#(name)",\#(more)"lastUserInput":"Subagent task","modelName":"gemini-4-neon-high","rootConversationId":"0f30cb62","transcriptPath":"/tmp/brain/sub-9999/.system_generated/logs/transcript_full.jsonl"}"#
        }
        #expect(try run("PreInvocation", input: event("PreInvocation", #""initialNumSteps":1,"invocationNum":0,"#), environment: tab).isEmpty)
        #expect(stateNow() == "working")
        #expect(try run("SessionStart", input: subagentEvent("SessionStart"), environment: tab).isEmpty)
        #expect(try run("PreInvocation", input: subagentEvent("PreInvocation", #""invocationNum":0,"#), environment: tab).isEmpty)
        #expect(try run("PreToolUse", input: subagentEvent("PreToolUse", call), environment: tab).isEmpty)
        #expect(try run("Stop", input: subagentEvent("Stop", #""fullyIdle":true,"#), environment: tab).isEmpty)
        #expect(stateNow() == "working")
        let stillRoot = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: session)) as? [String: Any])
        #expect(Agents.hookEvent(stillRoot)["session_id"] as? String == "0f30cb62")
        #expect(FileManager.default.fileExists(atPath: state.path + ".agent.json"))

        // Root Stop with fullyIdle:false keeps the tab working while async tasks run.
        #expect(try run("Stop", input: event("Stop", #""fullyIdle":false,"terminationReason":"NO_TOOL_CALL","#), environment: tab).isEmpty)
        #expect(stateNow() == "working")
        #expect(try run("Stop", input: event("Stop", #""fullyIdle":true,"terminationReason":"NO_TOOL_CALL","#), environment: tab).isEmpty)
        #expect(stateNow() == "done")

        // Outside a Workbench tab every hook is silent and writes nothing.
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).count
        for name in AntigravityPlugin.hooks.map(\.event) {
            #expect(try run(name, input: event(name, #""invocationNum":0,"#), environment: [:]).isEmpty)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == before)
    }

    @Test func otherAgentsEventsAreLeftAlone() {
        let claudes: [String: Any] = ["session_id": "abc", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": ["command": "ls"]]
        #expect(NSDictionary(dictionary: Agents.hookEvent(claudes)) == NSDictionary(dictionary: claudes))
    }

    @Test func itsInstalledWhenAgysCopyHasTheseHooks() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agy-plugin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let installer = AntigravityPluginInstaller(plugins: folder.appendingPathComponent("plugins"), staging: folder.appendingPathComponent("staging"))
        #expect(installer.state() == .notInstalled)
        // What `agy plugin install` does with the folder Workbench writes.
        let written = try installer.write()
        #expect(written.lastPathComponent == "workbench")
        try FileManager.default.createDirectory(at: installer.plugins, withIntermediateDirectories: true)
        let installed = installer.plugins.appendingPathComponent("workbench")
        try FileManager.default.copyItem(at: written, to: installed)
        #expect(installer.state() == .installed)
        // Hooks from another version of Workbench.
        try Data("{}".utf8).write(to: installed.appendingPathComponent("hooks.json"))
        #expect(installer.state() == .outdated)
        #expect(installer.location == "~/.gemini/config/plugins/workbench")
    }
}
