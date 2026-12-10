import BenchKit
import Foundation

/// Antigravity's conversations: a folder each under
/// `~/.gemini/antigravity-cli/brain`, named for the conversation's id,
/// with the steps in `.system_generated/logs/transcript_full.jsonl`
/// (`AntigravityTranscriptFormat`).
///
/// A conversation's file doesn't say which folder it ran in. `agy` keeps
/// that in `history.jsonl`, a line per message you sent from its
/// terminal (`AntigravityHistory`). A conversation run with `agy -p`
/// isn't in there, so it belongs to no project.
nonisolated struct AntigravityTranscripts: AgentTranscripts {
    var agent: AgentID { .antigravity }
    var format: any TranscriptFormat { AntigravityTranscriptFormat() }

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity-cli") }
    static var brain: URL { home.appendingPathComponent("brain") }
    /// The file the hooks name, with each call's arguments as they are.
    static let fileName = "transcript_full.jsonl"

    static func file(ofConversation id: String) -> URL {
        brain.appendingPathComponent(id).appendingPathComponent(".system_generated/logs").appendingPathComponent(fileName)
    }

    /// The conversation a file belongs to: the folder it's three levels
    /// inside. A file somewhere else is known by its own name.
    static func conversationID(of file: URL) -> String {
        let parts = file.standardizedFileURL.pathComponents
        if parts.count >= 4, parts[parts.count - 3] == ".system_generated" { return parts[parts.count - 4] }
        return file.deletingPathExtension().lastPathComponent
    }

    func owns(_ path: String) -> Bool {
        URL(fileURLWithPath: path).standardizedFileURL.path.hasPrefix(Self.brain.standardizedFileURL.path + "/")
    }

    // MARK: Reading lines

    private static let step = Data(#""step_index""#.utf8)

    /// The steps in some lines, as JSON.
    private static func steps(in data: Data) -> [[String: Any]] {
        data.split(separator: UInt8(ascii: "\n")).compactMap { line in
            guard line.range(of: step) != nil else { return nil }
            return try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any]
        }
    }

    private static func messages(in data: Data) -> [TranscriptMessage] {
        let reader = AntigravityTranscriptFormat()
        return data.split(separator: UInt8(ascii: "\n")).flatMap { reader.messages(in: Data($0), options: .init()) }
    }

    /// The end of a file, from a line start.
    private static func tail(of path: String, bytes: UInt64) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: end > bytes ? end - bytes : 0)
        guard var data = try? handle.readToEnd() else { return nil }
        if end > bytes, let newline = data.firstIndex(of: UInt8(ascii: "\n")) { data = Data(data[data.index(after: newline)...]) }
        return data
    }

    // MARK: One session

    func lastMessage(in path: String) -> String? {
        guard let data = Self.tail(of: path, bytes: 1_000_000) else { return nil }
        return Self.messages(in: data).last { $0.role == .assistant }?.text
    }

    func recapTurn(in path: String) -> RecapTurn? {
        guard let data = Self.tail(of: path, bytes: 4_000_000) else { return nil }
        var prompt: String?
        var steps: [String] = []
        var spoken: [String] = []
        for message in Self.messages(in: data) {
            switch message.role {
            case .user:
                prompt = message.text
                steps = []
                spoken = []
            case .assistant: spoken.append(message.text)
            case .tool: steps.append(message.text)
            default: break
            }
        }
        guard let prompt, !spoken.isEmpty || !steps.isEmpty else { return nil }
        func clip(_ text: String, _ limit: Int) -> String { text.count > limit ? String(text.prefix(limit)) + "…" : text }
        var text = "What the user asked:\n" + clip(prompt, 1500) + "\n\n"
        if !steps.isEmpty {
            let shown = steps.count > 80 ? Array(steps.prefix(30)) + ["(\(steps.count - 70) more steps)"] + Array(steps.suffix(40)) : steps
            text += "Steps Antigravity took:\n" + shown.map { "- " + clip($0, 160) }.joined(separator: "\n") + "\n\n"
        }
        if spoken.count > 1 {
            text += "What Antigravity said along the way:\n" + spoken.dropLast().suffix(6).map { "- " + clip($0, 300) }.joined(separator: "\n") + "\n\n"
        }
        if let last = spoken.last { text += "Antigravity's final reply:\n" + clip(last, 2500) }
        return RecapTurn(text: text, usedTools: !steps.isEmpty)
    }

    /// `agy` holds queued messages in its terminal until it takes them.
    func queuedMessages(in path: String) -> [String] { [] }

    func lastActivity(in file: URL) -> Date? {
        guard let data = Self.tail(of: file.path, bytes: 512_000) else { return nil }
        return Self.messages(in: data).last { $0.role == .user || $0.role == .assistant }?.at
    }

    /// Each reply says which model wrote it and what it took in: what's
    /// new since the last reply and what was read back from the cache,
    /// which together are how full the context is.
    func read(lines: Data, into stats: inout SessionStats) {
        for step in Self.steps(in: lines) {
            guard let index = (step["step_index"] as? NSNumber)?.intValue else { continue }
            let time = (step["created_at"] as? String).flatMap(AntigravityTranscriptFormat.date) ?? Date()
            switch step["type"] as? String {
            case "PLANNER_RESPONSE":
                // A step can be written again as it finishes. Count it once.
                guard stats.seen.insert("step-\(index)").inserted else { continue }
                func tokens(_ key: String) -> Int { (step[key] as? NSNumber)?.intValue ?? 0 }
                let context = tokens("input_tokens") + tokens("cache_read_tokens")
                if context > 0 {
                    stats.usage.contextTokens = context
                    stats.usage.peakTokens = max(stats.usage.peakTokens, context)
                }
                stats.usage.outputTokens += tokens("output_tokens")
                if let model = step["model"] as? String {
                    let (name, effort) = AntigravityModels.split(model)
                    stats.usage.model = model
                    stats.usage.shownName = AntigravityModels.name(name)
                    if let effort, effort != stats.effort {
                        stats.effort = effort
                        stats.effortAt = time
                    }
                }
                if let said = (step["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !said.isEmpty {
                    stats.trail.say(said, at: time)
                }
                for (offset, call) in (step["tool_calls"] as? [[String: Any]] ?? []).enumerated() {
                    guard let name = call["name"] as? String else { continue }
                    let (tool, input) = AntigravityTranscriptFormat.claudeShaped(tool: name, arguments: AntigravityTranscriptFormat.arguments(call["args"]))
                    // Its step list goes to the checklist, not the trail.
                    if ToolKind(name: tool) == .checklist {
                        stats.checklist.replace(input["todos"] as? [[String: Any]] ?? [], at: time)
                        continue
                    }
                    if let kind = ToolKind(name: tool), kind == .edit || kind == .write, let path = input["file_path"] as? String, !path.isEmpty {
                        stats.editedFiles[(path as NSString).standardizingPath] = time
                    }
                    stats.trail.add(id: "step-\(index)/\(offset)", text: ToolWording.describe(tool: tool, input: input), at: time)
                }
            case "GENERIC":
                // A step you turned down, or stopped: the turn ends there.
                if AntigravityTranscriptFormat.wasDenied(step) { stats.interruptedAt = time }
            default:
                break
            }
        }
    }

    func makeSubagentReader() -> (any SubagentReading)? { nil }

    // MARK: Past sessions

    /// `agy` has one sign-in, so its conversations are listed once, under
    /// the main account, however many Claude accounts there are.
    func sessionFiles(forProject path: String, account: ClaudeProfile) -> [URL] {
        guard account.isMain else { return [] }
        return AntigravityHistory.shared.conversations(in: path).map(Self.file(ofConversation:))
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func sessionFile(_ id: String, forProject path: String, account: ClaudeProfile) -> URL? {
        guard account.isMain, AntigravityHistory.shared.conversations(in: path).contains(id) else { return nil }
        let file = Self.file(ofConversation: id)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func pastSession(in file: URL, modified: Date, size: Int) -> PastSession? {
        guard let handle = FileHandle(forReadingAtPath: file.path) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 256 * 1024)) ?? Data()
        var session = PastSession(id: Self.conversationID(of: file), modified: modified)
        session.agent = .antigravity
        func prompts(in data: Data) -> [String] {
            Self.messages(in: data).filter { $0.role == .user }.compactMap { message in
                let line = ToolWording.oneLine(message.text)
                guard !line.isEmpty else { return nil }
                return line.count > 300 ? String(line.prefix(299)) + "…" : line
            }
        }
        let first = prompts(in: head)
        session.firstPrompt = first.first
        session.lastPrompt = first.last
        if size > head.count, let tail = Self.tail(of: file.path, bytes: 384 * 1024), let last = prompts(in: tail).last {
            session.lastPrompt = last
        }
        if session.firstPrompt == nil { session.firstPrompt = session.lastPrompt }
        // A conversation where nothing was ever asked isn't worth listing.
        return session.firstPrompt == nil ? nil : session
    }

    func recentFolders() -> [String: Date] { AntigravityHistory.shared.folders() }

    // MARK: Spend

    func allSessionFiles(account: ClaudeProfile) -> [URL] {
        guard account.isMain,
              let folders = try? FileManager.default.contentsOfDirectory(at: Self.brain, includingPropertiesForKeys: nil) else { return [] }
        return folders.map { $0.appendingPathComponent(".system_generated/logs").appendingPathComponent(Self.fileName) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// One conversation's tokens by day and model: each reply's own
    /// counts. No cost, as with its background work.
    func ledgerEntries(in file: URL) -> [UsageLedger.Entry] {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return [] }
        let folder = AntigravityHistory.shared.folder(ofConversation: Self.conversationID(of: file)) ?? ""
        var totals: [UsageBucket: UsageTally] = [:]
        var seen = Set<Int>()
        for step in Self.steps(in: data) where step["type"] as? String == "PLANNER_RESPONSE" {
            guard let index = (step["step_index"] as? NSNumber)?.intValue, seen.insert(index).inserted else { continue }
            func tokens(_ key: String) -> Int { (step[key] as? NSNumber)?.intValue ?? 0 }
            let model = AntigravityModels.split(step["model"] as? String ?? "gemini").name
            let date = (step["created_at"] as? String).flatMap(AntigravityTranscriptFormat.date) ?? Date()
            let bucket = UsageBucket(day: UsageLedger.dayFormatter.string(from: date), model: model, folder: folder)
            totals[bucket, default: UsageTally()] += UsageTally(requests: 1, input: tokens("input_tokens"), cacheWrite: 0,
                                                                cacheRead: tokens("cache_read_tokens"), output: tokens("output_tokens"))
        }
        return totals.map { UsageLedger.Entry(bucket: $0.key, tally: $0.value) }
    }
}

/// How `agy`'s model ids read in the app. An id ends with the effort it
/// ran at: "gemini-4-neon-high" is Gemini 4 Neon, at high.
nonisolated enum AntigravityModels {
    /// The model without its effort, and the effort when the id has one.
    static func split(_ model: String) -> (name: String, effort: String?) {
        guard let dash = model.lastIndex(of: "-"), let effort = EffortLevel(rawValue: String(model[model.index(after: dash)...])) else { return (model, nil) }
        return (String(model[..<dash]), effort.rawValue)
    }

    /// "gemini-4-neon" as "Gemini 4 Neon".
    static func name(_ model: String) -> String {
        model.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}

/// Which folder each conversation ran in, from `agy`'s own history of
/// what you've typed: `{"display": …, "timestamp": …, "workspace": …,
/// "conversationId": …}` a line. Read again only when the file changes.
nonisolated final class AntigravityHistory: @unchecked Sendable {
    static let shared = AntigravityHistory(file: AntigravityTranscripts.home.appendingPathComponent("history.jsonl"))

    private let file: URL
    private let lock = NSLock()
    private var readAt: Date?
    private var folderOf: [String: String] = [:]
    private var lastUsed: [String: Date] = [:]

    init(file: URL) { self.file = file }

    private func refresh() {
        // Asked of the file itself each time: a URL that's kept around
        // remembers the date it was first given.
        let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        lock.lock()
        let current = readAt == modified && modified != nil
        lock.unlock()
        guard !current else { return }
        var folders: [String: String] = [:], used: [String: Date] = [:]
        if let data = try? Data(contentsOf: file) {
            for line in data.split(separator: UInt8(ascii: "\n")) {
                guard let entry = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let workspace = entry["workspace"] as? String, !workspace.isEmpty else { continue }
                let folder = URL(fileURLWithPath: workspace).standardizedFileURL.path
                if let id = entry["conversationId"] as? String { folders[id] = folder }
                if let milliseconds = (entry["timestamp"] as? NSNumber)?.doubleValue {
                    let at = Date(timeIntervalSince1970: milliseconds / 1000)
                    if at > (used[folder] ?? .distantPast) { used[folder] = at }
                }
            }
        }
        lock.lock()
        folderOf = folders
        lastUsed = used
        readAt = modified
        lock.unlock()
    }

    func folder(ofConversation id: String) -> String? {
        refresh()
        lock.lock()
        defer { lock.unlock() }
        return folderOf[id]
    }

    /// The conversations started in a project's folder.
    func conversations(in project: String) -> [String] {
        refresh()
        let wanted = URL(fileURLWithPath: project).standardizedFileURL.path
        lock.lock()
        defer { lock.unlock() }
        return folderOf.filter { $0.value == wanted }.map(\.key).sorted()
    }

    /// Every folder `agy` has been used in, with when it last was.
    func folders() -> [String: Date] {
        refresh()
        lock.lock()
        defer { lock.unlock() }
        return lastUsed
    }
}
