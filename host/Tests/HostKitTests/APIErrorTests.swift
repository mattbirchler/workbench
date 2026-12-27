import BenchKit
import XCTest
@testable import HostKit

/// What the hooks make of a turn the API turned down.
final class APIErrorTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("host-api-error-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Runs the hooks Claude Code would for an event, the way it does:
    /// each command through the shell with the event on standard input.
    private func runHooks(_ event: String, payload: String, stateFile: URL) throws {
        let groups = try XCTUnwrap((ClaudeHooks.hooks(diskAccessHints: false)["hooks"] as? [String: Any])?[event] as? [[String: Any]],
                                   "no hooks for \(event)")
        for group in groups where group["matcher"] == nil {
            for hook in group["hooks"] as? [[String: Any]] ?? [] {
                guard let command = hook["command"] as? String else { continue }
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", command]
                process.environment = ["BENCH_STATE_FILE": stateFile.path, "PATH": "/usr/bin:/bin"]
                let input = Pipe()
                process.standardInput = input
                process.standardOutput = FileHandle.nullDevice
                try process.run()
                input.fileHandleForWriting.write(Data(payload.utf8))
                try input.fileHandleForWriting.close()
                process.waitUntilExit()
            }
        }
    }

    /// When the API turns a request down (the sign-in ran out, a rate
    /// limit), Claude Code runs StopFailure in place of Stop. Without a
    /// hook for it the session read as working for good.
    func testATurnThatEndsOnAnAPIErrorIsFinished() throws {
        let tab = UUID()
        let stateFile = folder.appendingPathComponent(tab.uuidString)
        let transcript = folder.appendingPathComponent("conversation.jsonl").path
        try runHooks("UserPromptSubmit", payload: #"{"hook_event_name":"UserPromptSubmit","prompt":"Say hello"}"#, stateFile: stateFile)
        var files = AgentStateFiles()
        XCTAssertEqual(files.read(folder: folder, message: { _ in nil }).details[tab]?.state, .working)

        let error = "Login reached its time limit · Please run /login"
        try runHooks("StopFailure", payload: #"{"hook_event_name":"StopFailure","transcript_path":"\#(transcript)","error":"authentication_failed","last_assistant_message":"\#(error)"}"#,
                     stateFile: stateFile)
        let details = try XCTUnwrap(files.read(folder: folder, message: { $0 == transcript ? error : nil }).details[tab])
        XCTAssertEqual(details.state, .done)
        XCTAssertNotNil(details.stoppedAt)
        XCTAssertEqual(details.summary, error)
    }

    /// Claude Code can run Stop before its transcript has the final
    /// message. Read then, the transcript gave the turn before's reply,
    /// and that was kept as this turn's summary. Seen after a question
    /// that was answered at once.
    func testTheSummaryIsWhatTheStopHookSaysNotAStaleTranscript() throws {
        let tab = UUID()
        let stateFile = folder.appendingPathComponent(tab.uuidString)
        let transcript = folder.appendingPathComponent("conversation.jsonl").path
        try runHooks("UserPromptSubmit", payload: #"{"hook_event_name":"UserPromptSubmit","prompt":"Odd or even?"}"#, stateFile: stateFile)
        try runHooks("Stop", payload: #"{"hook_event_name":"Stop","transcript_path":"\#(transcript)","last_assistant_message":"Even"}"#,
                     stateFile: stateFile)
        var files = AgentStateFiles()
        // The transcript still ends with the turn before.
        let details = try XCTUnwrap(files.read(folder: folder, message: { _ in "35" }).details[tab])
        XCTAssertEqual(details.state, .done)
        XCTAssertEqual(details.summary, "Even")
    }

    /// An agent whose hook doesn't say falls back on the transcript.
    func testTheSummaryComesFromTheTranscriptWhenTheHookDoesNotSay() throws {
        let tab = UUID()
        let stateFile = folder.appendingPathComponent(tab.uuidString)
        let transcript = folder.appendingPathComponent("conversation.jsonl").path
        try runHooks("Stop", payload: #"{"hook_event_name":"Stop","transcript_path":"\#(transcript)"}"#, stateFile: stateFile)
        var files = AgentStateFiles()
        XCTAssertEqual(files.read(folder: folder, message: { _ in "From the transcript" }).details[tab]?.summary, "From the transcript")
    }
}
