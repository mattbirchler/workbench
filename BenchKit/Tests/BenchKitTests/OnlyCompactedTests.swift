import Foundation
import Testing
@testable import BenchKit

/// Claude Code compacts a session that has sat open for a while by itself.
/// The terminal looks as busy as it does during a turn, but nothing got
/// done, so it mustn't read as a turn that finished.
struct OnlyCompactedTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    /// Finished an hour ago, then compacted for half a minute.
    private func idle(_ change: (inout AgentDetails) -> Void = { _ in }) -> AgentDetails {
        var details = AgentDetails()
        details.state = .done
        details.promptAt = at(-3700)
        details.toolAt = at(-3650)
        details.stoppedAt = at(-3600)
        details.compactTrigger = "auto"
        details.compactAt = at(1)
        details.compactedAt = at(33)
        change(&details)
        return details
    }

    @Test func aCompactionOnItsOwnIsNotWork() {
        #expect(idle().onlyCompacted(since: start))
        // The hook can run just before the terminal looks busy.
        #expect(idle { $0.compactAt = at(-1); $0.compactedAt = nil }.onlyCompacted(since: start))
        // A conversation opened again with no turn yet.
        #expect(idle { $0.state = nil; $0.promptAt = nil; $0.toolAt = nil; $0.stoppedAt = nil }.onlyCompacted(since: start))
    }

    @Test func aTurnThatCompactedAlongTheWayIsWork() {
        // Still going.
        #expect(!idle { $0.state = .working; $0.promptAt = at(0) }.onlyCompacted(since: start))
        // Finished, with the compaction in the middle.
        #expect(!idle { $0.promptAt = at(0); $0.stoppedAt = at(60) }.onlyCompacted(since: start))
        // Finished, then compacted before the terminal went quiet.
        #expect(!idle { $0.promptAt = at(-1); $0.stoppedAt = at(20); $0.compactAt = at(21) }.onlyCompacted(since: start))
        // Woke up by itself and did something after compacting.
        #expect(!idle { $0.toolAt = at(40) }.onlyCompacted(since: start))
        #expect(!idle { $0.state = .waiting }.onlyCompacted(since: start))
    }

    @Test func aCompactionYouAskedForIsWork() {
        #expect(!idle { $0.compactTrigger = "manual" }.onlyCompacted(since: start))
        #expect(!idle { $0.compactTrigger = nil }.onlyCompacted(since: start))
    }

    @Test func anOldCompactionSaysNothingAboutNow() {
        #expect(!idle { $0.compactAt = at(-3000); $0.compactedAt = at(-2970) }.onlyCompacted(since: start))
        #expect(!AgentDetails().onlyCompacted(since: start))
    }

    @Test func stillBusyAfterCompactingIsWork() {
        #expect(idle { $0.compactedAt = nil }.isOnlyCompacting(since: start, now: at(20)))
        // Left over from the compaction before this one.
        #expect(idle { $0.compactedAt = at(-3000) }.isOnlyCompacting(since: start, now: at(20)))
        #expect(idle().isOnlyCompacting(since: start, now: at(34)))
        #expect(!idle().isOnlyCompacting(since: start, now: at(40)))
    }

    @Test func aBusyTerminalWithNoPromptWaitsAMomentToSayWhy() {
        let quiet = idle { $0.compactAt = nil; $0.compactedAt = nil; $0.compactTrigger = nil }
        #expect(quiet.mayBeCompacting(since: start, now: at(0.5)))
        #expect(!quiet.mayBeCompacting(since: start, now: at(2)))
        // A turn is work from the start.
        #expect(!idle { $0.state = .working; $0.promptAt = at(0.1) }.mayBeCompacting(since: start, now: at(0.5)))
        // So is anything in a tab whose hooks haven't said a turn ended.
        #expect(!AgentDetails().mayBeCompacting(since: start, now: at(0.5)))
    }

    @Test func theTriggerIsReadFromTheHooksFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-compact-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let tab = UUID()
        try Data("done".utf8).write(to: folder.appendingPathComponent(tab.uuidString))
        try Data(#"{"hook_event_name":"PreCompact","trigger":"auto","custom_instructions":""}"#.utf8)
            .write(to: folder.appendingPathComponent("\(tab.uuidString).compact.json"))
        var files = AgentStateFiles()
        let details = try #require(files.read(folder: folder, message: { _ in nil }).details[tab])
        #expect(details.compactTrigger == "auto")
        #expect(details.onlyCompacted(since: Date().addingTimeInterval(-1)))
    }
}
