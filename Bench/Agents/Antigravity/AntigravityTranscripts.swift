import BenchKit
import Foundation

/// Antigravity's conversations: a folder each under
/// `~/.gemini/antigravity-cli/brain`, with the steps in
/// `.system_generated/logs/transcript.jsonl`.
///
/// So far this only knows which files are Antigravity's. Reading them
/// (the chat, past sessions, the meters, spend) comes with its transcript
/// format, and until then an Antigravity tab shows its terminal.
nonisolated struct AntigravityTranscripts: AgentTranscripts {
    var agent: AgentID { .antigravity }
    var format: any TranscriptFormat { Unread() }

    /// Reads nothing, until the format is written.
    private struct Unread: TranscriptFormat {
        func messages(in line: Data, options: TranscriptParser.Options) -> [TranscriptMessage] { [] }
    }

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity-cli") }

    func owns(_ path: String) -> Bool {
        URL(fileURLWithPath: path).standardizedFileURL.path.hasPrefix(Self.home.appendingPathComponent("brain").standardizedFileURL.path + "/")
    }

    func lastMessage(in path: String) -> String? { nil }
    func recapTurn(in path: String) -> RecapTurn? { nil }
    func queuedMessages(in path: String) -> [String] { [] }
    func lastActivity(in file: URL) -> Date? { nil }
    func read(lines: Data, into stats: inout SessionStats) {}
    func makeSubagentReader() -> (any SubagentReading)? { nil }

    func sessionFiles(forProject path: String, account: ClaudeProfile) -> [URL] { [] }
    func sessionFile(_ id: String, forProject path: String, account: ClaudeProfile) -> URL? { nil }
    func pastSession(in file: URL, modified: Date, size: Int) -> PastSession? { nil }
    func recentFolders() -> [String: Date] { [:] }

    func allSessionFiles(account: ClaudeProfile) -> [URL] { [] }
    func ledgerEntries(in file: URL) -> [UsageLedger.Entry] { [] }
}
