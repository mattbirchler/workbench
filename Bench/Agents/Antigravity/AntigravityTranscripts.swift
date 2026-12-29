import BenchKit
import Foundation
import SQLite3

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

    func sessionID(of path: String) -> String {
        Self.conversationID(of: URL(fileURLWithPath: path))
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
                    if let window = AntigravityModels.contextWindow(for: model) {
                        stats.usage.knownWindow = window
                    }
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
                    if let kind = ToolKind(name: tool), kind == .edit || kind == .write,
                       let path = input["file_path"] as? String, !path.isEmpty,
                       !AntigravityTranscriptFormat.isArtifactPath(path) {
                        stats.editedFiles[(path as NSString).standardizingPath] = time
                    }
                    stats.trail.add(id: "step-\(index)/\(offset)", text: ToolWording.describe(tool: tool, input: input), at: time)
                }
            case "GENERIC":
                // A step you turned down, or stopped: the turn ends there.
                if AntigravityTranscriptFormat.wasDenied(step) { stats.interruptedAt = time }
            case "CHECKPOINT":
                // A compaction. Its input is the old context; what's left is
                // the cached instructions plus the summary it wrote, which
                // the next reply will confirm.
                guard stats.seen.insert("step-\(index)").inserted else { continue }
                func tokens(_ key: String) -> Int { (step[key] as? NSNumber)?.intValue ?? 0 }
                let after = tokens("cache_read_tokens") + tokens("output_tokens")
                if after > 0 { stats.usage.contextTokens = after }
            default:
                break
            }
        }
    }

    func makeSubagentReader() -> (any SubagentReading)? { AntigravitySubagentReader() }

    // MARK: Past sessions

    /// `agy` has one sign-in, so its conversations are listed once, under
    /// the standard account, however many Claude accounts there are. Combines
    /// `conversation_summaries.db` (which includes `-i` / worktree sessions)
    /// with `history.jsonl`.
    func sessionFiles(forProject path: String, account: ClaudeProfile) -> [URL] {
        guard account.isStandard else { return [] }
        let ids = Set(AntigravitySummaryDB.shared.rootConversations(in: path))
            .union(AntigravityHistory.shared.conversations(in: path))
        return ids.sorted().map(Self.file(ofConversation:))
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func sessionFile(_ id: String, forProject path: String, account: ClaudeProfile) -> URL? {
        guard account.isStandard else { return nil }
        let known = AntigravitySummaryDB.shared.rootConversations(in: path).contains(id)
            || AntigravityHistory.shared.conversations(in: path).contains(id)
        guard known else { return nil }
        let file = Self.file(ofConversation: id)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    func pastSession(in file: URL, modified: Date, size: Int) -> PastSession? {
        guard let handle = FileHandle(forReadingAtPath: file.path) else { return nil }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 256 * 1024)) ?? Data()
        let id = Self.conversationID(of: file)
        var session = PastSession(id: id, modified: modified)
        session.agent = .antigravity
        session.title = AntigravitySummaryDB.shared.title(of: id)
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

    func recentFolders() -> [String: Date] {
        var merged = AntigravityHistory.shared.folders()
        for (folder, date) in AntigravitySummaryDB.shared.recentFolders() {
            if date > (merged[folder] ?? .distantPast) { merged[folder] = date }
        }
        return merged
    }

    // MARK: Spend

    func allSessionFiles(account: ClaudeProfile) -> [URL] {
        guard account.isStandard,
              let folders = try? FileManager.default.contentsOfDirectory(at: Self.brain, includingPropertiesForKeys: nil) else { return [] }
        return folders.map { $0.appendingPathComponent(".system_generated/logs").appendingPathComponent(Self.fileName) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// One conversation's tokens by day and model: each reply's own
    /// counts. No cost, as with its background work.
    func ledgerEntries(in file: URL) -> [UsageLedger.Entry] {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return [] }
        let id = Self.conversationID(of: file)
        let folder = AntigravitySummaryDB.shared.folder(ofConversation: id)
            ?? AntigravityHistory.shared.folder(ofConversation: id) ?? ""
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
/// ran at: "gemini-4-neon-high" is Gemini 4 Neon, at high. Display names
/// from the title hook ("Gemini 4 Neon (High)") are split the same way.
nonisolated enum AntigravityModels {
    /// The model without its effort, and the effort when the id or display
    /// name carries one.
    static func split(_ model: String) -> (name: String, effort: String?) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        // Display name format: "Gemini 4 Neon (High)" or "Claude Opus 5.5 (Medium)".
        if trimmed.hasSuffix(")"), let open = trimmed.lastIndex(of: "(") {
            let inside = trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)]
                .trimmingCharacters(in: .whitespaces).lowercased()
            if let effort = EffortLevel(rawValue: inside) {
                return (trimmed[..<open].trimmingCharacters(in: .whitespaces), effort.rawValue)
            }
        }
        guard let dash = trimmed.lastIndex(of: "-"),
              let effort = EffortLevel(rawValue: String(trimmed[trimmed.index(after: dash)...]).lowercased()) else {
            return (trimmed, nil)
        }
        return (String(trimmed[..<dash]), effort.rawValue)
    }

    /// "gemini-4-neon" as "Gemini 4 Neon", "claude-opus-5-5" as "Claude Opus 5.5",
    /// and "gemini-pro-orchestrator-neon" as "Orchestrator (Neon)".
    static func name(_ model: String) -> String {
        if model.contains(" ") { return model }
        if let listed = AntigravityModelList.current.models.first(where: { $0.alias == model }) {
            return listed.name
        }
        if model == "gemini-pro-orchestrator" { return "Orchestrator (Carbon)" }
        if model.hasPrefix("gemini-pro-orchestrator-") {
            let tier = String(model.dropFirst("gemini-pro-orchestrator-".count))
            return "Orchestrator (\(tier.prefix(1).uppercased() + tier.dropFirst()))"
        }
        let parts = model.split(separator: "-").map(String.init)
        var out: [String] = []
        var index = 0
        while index < parts.count {
            let part = parts[index]
            if part.allSatisfy(\.isNumber) {
                var version = [part]
                while index + 1 < parts.count, parts[index + 1].allSatisfy(\.isNumber) {
                    index += 1
                    version.append(parts[index])
                }
                out.append(version.joined(separator: "."))
            } else {
                out.append(part.prefix(1).uppercased() + part.dropFirst())
            }
            index += 1
        }
        return out.joined(separator: " ")
    }

    /// Context window size for models run through Antigravity. Gemini models
    /// use 1,048,576 tokens; Claude 5+ models use 1,000,000.
    static func contextWindow(for model: String) -> Int? {
        let lower = model.lowercased()
        if lower.hasPrefix("gemini") || lower.contains("orchestrator") { return 1_048_576 }
        if ContextUsage.hasMillionWindow(lower) { return 1_000_000 }
        return nil
    }
}

/// Read-only index over `~/.gemini/antigravity-cli/conversation_summaries.db`.
/// `agy` keeps every conversation's title, workspace URIs, parent link, and
/// live status here, including `-i` / worktree sessions that never appear in
/// `history.jsonl`. Re-read only when the database or its WAL changes.
nonisolated final class AntigravitySummaryDB: @unchecked Sendable {
    static let shared = AntigravitySummaryDB(file: AntigravityTranscripts.home.appendingPathComponent("conversation_summaries.db"))

    struct Row {
        var title: String?
        var folder: String?
        var parentID: String?
        var isRunning: Bool
        var isKilled: Bool
        var modified: Date?
    }

    private let file: URL
    private let lock = NSLock()
    private var stamp: (db: Date?, wal: Date?)?
    private var rows: [String: Row] = [:]

    init(file: URL) { self.file = file }

    private func currentStamp() -> (db: Date?, wal: Date?)? {
        let fm = FileManager.default
        guard let dbMod = (try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { return nil }
        let walMod = (try? fm.attributesOfItem(atPath: file.path + "-wal"))?[.modificationDate] as? Date
        return (dbMod, walMod)
    }

    private func refresh() {
        guard let now = currentStamp() else {
            lock.lock()
            rows = [:]
            stamp = nil
            lock.unlock()
            return
        }
        lock.lock()
        let unchanged = stamp?.db == now.db && stamp?.wal == now.wal
        lock.unlock()
        guard !unchanged else { return }

        var loaded: [String: Row] = [:]
        var db: OpaquePointer?
        if sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK, let db {
            defer { sqlite3_close(db) }
            sqlite3_busy_timeout(db, 100)
            let sql = "SELECT conversation_id, title, workspace_uris, parent_conversation_id, status, killed, last_modified_time FROM conversation_summaries"
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    func text(_ col: Int32) -> String {
                        sqlite3_column_text(stmt, col).map { String(cString: $0) } ?? ""
                    }
                    let id = text(0)
                    guard !id.isEmpty else { continue }
                    let rawTitle = text(1).trimmingCharacters(in: .whitespacesAndNewlines)
                    let folder = Self.firstFolder(in: text(2))
                    let parent = text(3).trimmingCharacters(in: .whitespacesAndNewlines)
                    let status = text(4)
                    let killed = sqlite3_column_int(stmt, 5) != 0
                    let modified = Self.parseDate(text(6))
                    loaded[id] = Row(
                        title: rawTitle.isEmpty ? nil : rawTitle,
                        folder: folder,
                        parentID: parent.isEmpty ? nil : parent,
                        isRunning: status == "CASCADE_RUN_STATUS_RUNNING",
                        isKilled: killed,
                        modified: modified
                    )
                }
            }
        }
        lock.lock()
        rows = loaded
        stamp = now
        lock.unlock()
    }

    private static func firstFolder(in urisJSON: String) -> String? {
        guard let data = urisJSON.data(using: .utf8),
              let uris = try? JSONSerialization.jsonObject(with: data) as? [String],
              let first = uris.first, !first.isEmpty else { return nil }
        if let url = URL(string: first), url.isFileURL {
            return url.standardizedFileURL.path
        }
        return URL(fileURLWithPath: first).standardizedFileURL.path
    }

    private static func parseDate(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        if let date = AntigravityTranscriptFormat.date(text) { return date }
        // SQLite datetime strings from Go: "2026-12-12 16:08:09.123456+00:00" or "...Z"
        let cleaned = text.replacingOccurrences(of: " ", with: "T")
        return AntigravityTranscriptFormat.date(cleaned)
    }

    func title(of id: String) -> String? {
        refresh()
        return lock.withLock { rows[id]?.title }
    }

    func folder(ofConversation id: String) -> String? {
        refresh()
        return lock.withLock { rows[id]?.folder }
    }

    func rootConversations(in project: String) -> [String] {
        refresh()
        let wanted = URL(fileURLWithPath: project).standardizedFileURL.path
        return lock.withLock {
            rows.compactMap { id, row in
                row.parentID == nil && row.folder == wanted ? id : nil
            }.sorted()
        }
    }

    func recentFolders() -> [String: Date] {
        refresh()
        return lock.withLock {
            var newest: [String: Date] = [:]
            for row in rows.values where row.parentID == nil {
                guard let folder = row.folder, let date = row.modified else { continue }
                if date > (newest[folder] ?? .distantPast) { newest[folder] = date }
            }
            return newest
        }
    }

    func subagentStatus(of id: String) -> (running: Bool, killed: Bool)? {
        refresh()
        return lock.withLock { rows[id].map { ($0.isRunning, $0.isKilled) } }
    }
}

/// Follows Antigravity subagents from the parent conversation's
/// `invoke_subagent` tool calls and each child conversation's own
/// `transcript_full.jsonl` under `~/.gemini/antigravity-cli/brain/<childID>`.
final class AntigravitySubagentReader: SubagentReading, @unchecked Sendable {
    nonisolated private struct Spawned {
        var toolUseID: String
        var description: String
        var type: String?
        var startedAt: Date?
        var childID: String?
        var reportedAt: Date?
    }

    nonisolated private struct ParentState {
        var offset: UInt64 = 0
        var partial = Data()
        /// Spawned subagents keyed by their result step index.
        var byResultStep: [Int: Spawned] = [:]
        var order: [Int] = []
    }

    nonisolated private struct ChildState {
        var offset: UInt64 = 0
        var partial = Data()
        var steps = 0
        var action: String?
        var startedAt: Date?
        var lastAt: Date?
        var endedCleanly = false
    }

    private let queue = DispatchQueue(label: "Bench.AntigravitySubagentReader", qos: .utility)
    private let brain: URL
    private let summaryDB: AntigravitySummaryDB?
    nonisolated(unsafe) private var parents: [String: ParentState] = [:]
    nonisolated(unsafe) private var children: [String: ChildState] = [:]

    nonisolated private static let quiet: TimeInterval = 10 * 60
    nonisolated private static let limit = 20

    nonisolated init(brain: URL = AntigravityTranscripts.brain, summaryDB: AntigravitySummaryDB? = .shared) {
        self.brain = brain
        self.summaryDB = summaryDB
    }

    func update(transcript: String, since: Date?, completion: @escaping @MainActor ([AgentStatus]) -> Void) {
        queue.async { [self] in
            let agents = read(parentTranscript: transcript, since: since)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(agents) } }
        }
    }

    nonisolated func read(parentTranscript: String, since: Date?) -> [AgentStatus] {
        var parent = parents[parentTranscript] ?? ParentState()
        Self.readParent(path: parentTranscript, into: &parent)
        parents[parentTranscript] = parent

        var agents: [AgentStatus] = []
        for resultStep in parent.order {
            guard let spawned = parent.byResultStep[resultStep] else { continue }
            var childState = spawned.childID.flatMap { children[$0] } ?? ChildState()
            var modified: Date?
            if let childID = spawned.childID {
                let childFile = brain.appendingPathComponent(childID)
                    .appendingPathComponent(".system_generated/logs")
                    .appendingPathComponent(AntigravityTranscripts.fileName)
                Self.readChild(path: childFile.path, into: &childState)
                children[childID] = childState
                modified = (try? FileManager.default.attributesOfItem(atPath: childFile.path)[.modificationDate] as? Date)
            }
            let dbStatus = spawned.childID.flatMap { summaryDB?.subagentStatus(of: $0) }
            let finished = spawned.reportedAt != nil || childState.endedCleanly
                || dbStatus?.killed == true
                || (dbStatus?.running == false && childState.steps > 0)
            let lastSeen = modified ?? childState.lastAt ?? spawned.startedAt
            let recent = lastSeen.map { Date().timeIntervalSince($0) < Self.quiet && $0 >= (since ?? .distantPast) } ?? false
            let running = !finished && (dbStatus?.running == true || recent)
            agents.append(AgentStatus(
                toolUseID: spawned.toolUseID,
                description: spawned.description,
                type: spawned.type,
                isFinished: finished,
                isRunning: running,
                action: finished ? nil : childState.action,
                steps: childState.steps,
                startedAt: childState.startedAt ?? spawned.startedAt,
                finishedAt: finished ? (spawned.reportedAt ?? childState.lastAt ?? modified) : nil
            ))
        }
        return Array(agents.sorted { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }.suffix(Self.limit))
    }

    nonisolated private static func readParent(path: String, into state: inout ParentState) {
        var offset = state.offset, partial = state.partial
        guard let result = readNewLines(path: path, offset: &offset, partial: &partial) else { return }
        if result.didReset { state = ParentState() }
        state.offset = offset
        state.partial = partial
        for line in result.lines {
            guard let step = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let index = (step["step_index"] as? NSNumber)?.intValue else { continue }
            let time = (step["created_at"] as? String).flatMap(AntigravityTranscriptFormat.date)
            switch step["type"] as? String {
            case "PLANNER_RESPONSE":
                for (offset, call) in (step["tool_calls"] as? [[String: Any]] ?? []).enumerated() {
                    guard call["name"] as? String == "invoke_subagent" else { continue }
                    let resultStep = index + 1 + offset
                    guard state.byResultStep[resultStep] == nil else { continue }
                    let args = AntigravityTranscriptFormat.arguments(call["args"])
                    let (_, input) = AntigravityTranscriptFormat.claudeShaped(tool: "invoke_subagent", arguments: args)
                    let desc = (input["description"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Subagent"
                    state.byResultStep[resultStep] = Spawned(
                        toolUseID: "step-\(resultStep)/call",
                        description: desc,
                        type: input["subagent_type"] as? String,
                        startedAt: time
                    )
                    state.order.append(resultStep)
                }
            case "GENERIC":
                guard var spawned = state.byResultStep[index], spawned.childID == nil,
                      let content = step["content"] as? String,
                      let match = content.firstMatch(of: #/"conversationId"\s*:\s*"([^"]+)"/#) else { continue }
                spawned.childID = String(match.1)
                state.byResultStep[index] = spawned
            case "SYSTEM_MESSAGE":
                guard let content = step["content"] as? String, content.contains("sender=") else { continue }
                for resultStep in state.order {
                    guard var spawned = state.byResultStep[resultStep], let childID = spawned.childID,
                          content.contains("sender=\(childID)") else { continue }
                    spawned.reportedAt = time ?? Date()
                    state.byResultStep[resultStep] = spawned
                }
            default:
                break
            }
        }
    }

    nonisolated private static func readChild(path: String, into state: inout ChildState) {
        var offset = state.offset, partial = state.partial
        guard let result = readNewLines(path: path, offset: &offset, partial: &partial) else { return }
        if result.didReset { state = ChildState() }
        state.offset = offset
        state.partial = partial
        for line in result.lines {
            guard let step = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            let time = (step["created_at"] as? String).flatMap(AntigravityTranscriptFormat.date)
            if state.startedAt == nil { state.startedAt = time }
            if let time { state.lastAt = time }
            guard step["type"] as? String == "PLANNER_RESPONSE" else { continue }
            let calls = step["tool_calls"] as? [[String: Any]] ?? []
            if calls.isEmpty {
                if (step["status"] as? String ?? "DONE") == "DONE" { state.endedCleanly = true }
            } else {
                state.endedCleanly = false
                for call in calls {
                    guard let name = call["name"] as? String else { continue }
                    let (tool, input) = AntigravityTranscriptFormat.claudeShaped(tool: name, arguments: AntigravityTranscriptFormat.arguments(call["args"]))
                    state.steps += 1
                    state.action = ToolWording.describe(tool: tool, input: input)
                }
            }
        }
    }

    nonisolated private static func readNewLines(path: String, offset: inout UInt64, partial: inout Data) -> (lines: [Data], didReset: Bool)? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let end = (try? handle.seekToEnd()) ?? 0
        var didReset = false
        if end < offset {
            offset = 0
            partial = Data()
            didReset = true
        }
        guard end > offset else { return nil }
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return nil }
        offset += UInt64(data.count)
        let chunk = partial + data
        guard let lastNewline = chunk.lastIndex(of: UInt8(ascii: "\n")) else {
            partial = chunk
            return nil
        }
        partial = Data(chunk[chunk.index(after: lastNewline)...])
        return (chunk[..<lastNewline].split(separator: UInt8(ascii: "\n")).map(Data.init), didReset)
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
