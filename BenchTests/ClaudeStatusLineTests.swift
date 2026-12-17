import Foundation
import Testing
@testable import Bench

/// The status line step that saves a session's plan numbers (BIR-719).
struct ClaudeStatusLineTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("status-line-\(UUID().uuidString)")

    /// Runs the step as Claude Code would, with `input` as the status line's JSON.
    private func run(_ input: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", ClaudeProvider.statusLineCommand]
        process.environment = ["BENCH_STATUS_FILE": folder.appendingPathComponent("status.json").path,
                               "PATH": "/usr/bin:/bin"]
        let pipe = Pipe()
        process.standardInput = pipe
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        pipe.fileHandleForWriting.write(Data(input.utf8))
        try pipe.fileHandleForWriting.close()
        process.waitUntilExit()
    }

    private var saved: [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(
            at: folder.appendingPathComponent("status.json.d"), includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.lastPathComponent.allSatisfy(\.isNumber) }
    }

    private func modified(_ file: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
    }

    private func status(_ percent: Int, cost: Int) -> String {
        #"{"session_id":"abc","cost":{"total":\#(cost)},"rate_limits":{"five_hour":{"used_percentage":\#(percent),"resets_at":1797520000}}}"#
    }

    @Test func savesTheNumbersInTheSessionsOwnFile() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try run(status(74, cost: 1))
        let file = try #require(saved.first)
        #expect(saved.count == 1)
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let limits = ClaudePlanLimits.statusLimits(json["rate_limits"] as? [String: Any] ?? [:])
        #expect(limits.first?.percent == 74)
    }

    @Test func repeatingTheSameNumbersLeavesTheFileAlone() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try run(status(74, cost: 1))
        let file = try #require(saved.first)
        let old = Date(timeIntervalSinceNow: -3600)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        // An idle session redraws its status line: other fields move, the limits don't.
        try run(status(74, cost: 2))
        #expect(abs((modified(file) ?? .now).timeIntervalSince(old)) < 1)
        try run(status(75, cost: 2))
        #expect(abs((modified(file) ?? old).timeIntervalSinceNow) < 60)
    }

    @Test func savesNothingWithoutPlanNumbers() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        try run(#"{"session_id":"abc","cost":{"total":1}}"#)
        #expect(saved.isEmpty)
    }
}
