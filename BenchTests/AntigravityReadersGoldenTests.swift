import BenchKit
import Foundation
import Testing
@testable import Bench

/// The Mac app's readers of an Antigravity conversation, run on recorded
/// ones and compared with saved copies, the same way Claude's and
/// Codex's are.
@MainActor
struct AntigravityReadersGoldenTests {
    nonisolated private static let sessions = ["tools", "simple", "interactive", "denied", "steps"]
    private func file(_ session: String) -> URL { Golden.fixture("antigravity/\(session).jsonl") }
    private let reader = AntigravityTranscripts()

    @Test(arguments: sessions)
    func theLastThingItSaid(session: String) throws {
        try Golden.check("\(reader.lastMessage(in: file(session).path) ?? "(none)")\n", "antigravity/\(session).last-message.txt")
    }

    @Test(arguments: sessions)
    func theTurnARecapIsWrittenFrom(session: String) throws {
        let text = reader.recapTurn(in: file(session).path).map { "used tools: \($0.usedTools)\n\n\($0.text)\n" } ?? "(no turn)\n"
        try Golden.check(text, "antigravity/\(session).recap-turn.txt")
    }

    @Test(arguments: sessions)
    func theSpendLedgersTotals(session: String) throws {
        let rows = reader.ledgerEntries(in: file(session))
            .sorted { $0.bucket.model < $1.bucket.model }
            .map { entry -> String in
                let tally = entry.tally
                return "\(entry.bucket.model): \(tally.requests) requests, in \(tally.input), "
                    + "cache write \(tally.cacheWrite), cache read \(tally.cacheRead), out \(tally.output), "
                    + String(format: "cost %.6f", tally.cost)
            }
        try Golden.check(rows.joined(separator: "\n") + "\n", "antigravity/\(session).ledger.txt")
    }

    @Test(arguments: sessions)
    func thePastSessionsRow(session: String) throws {
        let size = try #require(try file(session).resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let past = try #require(reader.pastSession(in: file(session), modified: Date(timeIntervalSince1970: 0), size: size))
        let text = """
            id: \(past.id)
            agent: \(past.agent.rawValue)
            first prompt: \(past.firstPrompt ?? "(none)")
            last prompt: \(past.lastPrompt ?? "(none)")

            """
        try Golden.check(text, "antigravity/\(session).past-session.txt")
    }

    @Test(arguments: sessions)
    func theMetersAndWhatItsDoing(session: String) throws {
        var stats = SessionStats()
        let data = try Data(contentsOf: file(session))
        reader.read(lines: data, into: &stats)
        // Reading the same lines again counts nothing twice.
        var again = stats
        reader.read(lines: data, into: &again)
        #expect(again.usage == stats.usage)
        let text = """
            model: \(stats.usage.model ?? "(none)") shown as \(stats.usage.shownName ?? "(none)")
            effort: \(stats.effort ?? "(none)")
            context: \(stats.usage.contextTokens), peak \(stats.usage.peakTokens), written \(stats.usage.outputTokens)
            edited: \(stats.editedFiles.keys.sorted().joined(separator: ", "))
            interrupted: \(stats.interruptedAt != nil)
            checklist: \(stats.checklist.items.map { "[\($0.status.rawValue)] \($0.title)" }.joined(separator: ", "))
            last activity: \(reader.lastActivity(in: file(session)).map { "\(Int($0.timeIntervalSince1970))" } ?? "(none)")

            """
        try Golden.check(text, "antigravity/\(session).usage.txt")
    }

    /// `update_steps` sends the whole list each time; the checklist follows
    /// it as it goes, the way it follows Claude's.
    @Test func theStepListBecomesTheChecklist() throws {
        let lines = try Data(contentsOf: file("steps")).split(separator: UInt8(ascii: "\n"))
        var stats = SessionStats()
        // Up to the second list: the first step done, the second under way.
        reader.read(lines: Data(lines.prefix(7).joined(separator: [UInt8(ascii: "\n")])), into: &stats)
        #expect(stats.checklist.items.map(\.status) == [.completed, .inProgress, .pending])
        #expect(stats.checklist.items.map(\.title) == ["Add subtract function to calc.py", "Add multiply function to calc.py",
                                                       "Add divide function to calc.py"])
        #expect(stats.checklist.items[1].startedAt != nil)
        // Its updates stay out of what it's doing lately.
        #expect(!stats.trail.actions.contains { $0.text.localizedCaseInsensitiveContains("to-do") })
    }

    @Test func aConversationsFolderComesFromAgysHistory() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agy-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("history.jsonl")
        try Data("""
            {"display":"typed before a conversation had an id","timestamp":1796863139100,"workspace":"/Users/me/App"}
            {"display":"Fix the login crash","timestamp":1796863139100,"workspace":"/Users/me/App","conversationId":"aaa"}
            {"display":"And the tests","timestamp":1796864994660,"workspace":"/Users/me/App/","conversationId":"bbb"}
            {"display":"Elsewhere","timestamp":1796865004281,"workspace":"/Users/me/Other","conversationId":"ccc"}
            not json

            """.utf8).write(to: file)
        let history = AntigravityHistory(file: file)
        #expect(history.conversations(in: "/Users/me/App") == ["aaa", "bbb"])
        #expect(history.folder(ofConversation: "ccc") == "/Users/me/Other")
        #expect(history.folder(ofConversation: "headless") == nil)
        #expect(history.folders()["/Users/me/App"] == Date(timeIntervalSince1970: 1796864994.66))
        #expect(AntigravityHistory(file: folder.appendingPathComponent("missing.jsonl")).folders().isEmpty)
    }

    @Test func aConversationStartedLaterIsFoundWithoutStartingOver() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agy-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("history.jsonl")
        let first = #"{"display":"One","timestamp":1796863139100,"workspace":"/Users/me/App","conversationId":"aaa"}"# + "\n"
        try Data(first.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: file.path)
        let history = AntigravityHistory(file: file)
        #expect(history.conversations(in: "/Users/me/App") == ["aaa"])
        // agy adds a line, as it does for each message you send.
        let second = #"{"display":"Two","timestamp":1796864994660,"workspace":"/Users/me/App","conversationId":"bbb"}"# + "\n"
        try Data((first + second).utf8).write(to: file)
        #expect(history.conversations(in: "/Users/me/App") == ["aaa", "bbb"])
    }

    @Test func aModelsIdEndsWithItsEffort() {
        #expect(AntigravityModels.split("gemini-4-neon-high") == ("gemini-4-neon", "high"))
        #expect(AntigravityModels.split("gemini-pro-orchestrator-neon") == ("gemini-pro-orchestrator-neon", nil))
        #expect(AntigravityModels.name("gemini-4-neon") == "Gemini 4 Neon")
    }
}
