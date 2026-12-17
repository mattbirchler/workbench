import BenchKit
import Foundation
import Testing
@testable import Bench

/// The plan numbers the monitor settles on when sessions disagree (BIR-719).
@MainActor
struct PlanUsageMonitorTests {
    private let profile = ClaudeProfile(id: UUID(), name: "Test", folder: "/tmp/bench-test-\(UUID().uuidString)")
    private let reset = Date(timeIntervalSinceNow: 2 * 3600)

    private func save(_ percent: Int, as name: String, changed: Date, resetsAt: Date? = nil) throws {
        try FileManager.default.createDirectory(at: profile.statusFolder, withIntermediateDirectories: true)
        let file = profile.statusFolder.appendingPathComponent(name)
        let seconds = Int((resetsAt ?? reset).timeIntervalSince1970)
        try Data(#"{"rate_limits":{"five_hour":{"used_percentage":\#(percent),"resets_at":\#(seconds)}}}"#.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: changed], ofItemAtPath: file.path)
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: profile.statusFolder)
        try? FileManager.default.removeItem(at: profile.statusFile)
    }

    private var fiveHour: Double? {
        PlanUsageMonitor(profile: profile, account: ClaudeAccount(profile: profile), source: ClaudePlanLimits())
            .usage?.limits.first { $0.id == "five_hour" }?.percent
    }

    @Test func anIdleSessionsOldNumbersDontReplaceNewOnes() throws {
        defer { cleanUp() }
        try save(99, as: "100", changed: Date(timeIntervalSinceNow: -60))
        try save(74, as: "200", changed: Date(timeIntervalSinceNow: -3600))
        #expect(fiveHour == 99)
        // A file being written, and one from a session that ended long ago, are left out.
        try save(5, as: "300.tmp", changed: Date())
        try save(6, as: "400", changed: Date(timeIntervalSinceNow: -9 * 86400))
        #expect(fiveHour == 99)
        #expect(!FileManager.default.fileExists(atPath: profile.statusFolder.appendingPathComponent("400").path))
    }

    @Test func theOldSharedFileOnlyCountsWhenItSaysMore() throws {
        defer { cleanUp() }
        try save(50, as: "100", changed: Date(timeIntervalSinceNow: -600))
        let seconds = Int(reset.timeIntervalSince1970)
        func share(_ percent: Int) throws {
            try Data(#"{"session_id":"old","rate_limits":{"five_hour":{"used_percentage":\#(percent),"resets_at":\#(seconds)}}}"#.utf8)
                .write(to: profile.statusFile)
        }
        try share(30)
        #expect(fiveHour == 50)
        try share(62)
        #expect(fiveHour == 62)
    }
}
